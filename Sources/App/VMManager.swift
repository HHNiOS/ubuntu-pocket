import AVFoundation
import Foundation
import QemuBridge
import UIKit

enum GuestArch: String, CaseIterable, Identifiable {
    case arm64 = "arm64"
    case x86_64 = "x86_64"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .arm64: return "Ubuntu ARM64"
        case .x86_64: return "Ubuntu x86_64"
        }
    }

    var dylibName: String {
        switch self {
        case .arm64: return "libqemu-aarch64.dylib"
        case .x86_64: return "libqemu-x86_64.dylib"
        }
    }

    var kernelName: String { "vmlinuz-\(rawValue)" }
    var initrdName: String { "initrd-\(rawValue)" }
    var diskName: String { "ubuntu-\(rawValue).img" }
}

final class VMManager: ObservableObject {
    @Published var selectedArch: GuestArch = .arm64
    @Published var memoryMB: Int = 1024
    @Published var cpuCores: Int = 2
    @Published var isRunning: Bool = false
    @Published var jitEnabled: Bool = false
    @Published var keepAwake: Bool = false
    @Published var statusMessage: String = "Ready"
    @Published var imagesReady: Bool = false

    private var serialWriteFD: Int32 = -1
    private var serialReadSource: DispatchSourceRead?
    private var audioPlayer: AVAudioPlayer?
    private var bgTask: UIBackgroundTaskIdentifier = .invalid
    private let ioQueue = DispatchQueue(label: "com.ninh.ubuntupocket.serial", qos: .userInteractive)
    private let vmQueue = DispatchQueue(label: "com.ninh.ubuntupocket.qemu", qos: .userInitiated)

    var onSerialOutput: (([UInt8]) -> Void)?

    init() {
        refreshStatus()
    }

    var documentsDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    var imagesDir: URL {
        let dir = documentsDir.appendingPathComponent("images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var sharedDir: URL {
        let dir = documentsDir.appendingPathComponent("shared", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func refreshStatus() {
        jitEnabled = qb_is_jit_enabled()
        let kernelURL = imagesDir.appendingPathComponent(selectedArch.kernelName)
        let diskURL = imagesDir.appendingPathComponent(selectedArch.diskName)
        imagesReady = FileManager.default.fileExists(atPath: kernelURL.path) &&
                      FileManager.default.fileExists(atPath: diskURL.path)
        if !imagesReady {
            statusMessage = "Missing \(selectedArch.kernelName) / \(selectedArch.diskName) in Documents/images"
        } else if !isRunning {
            statusMessage = jitEnabled ? "Ready (JIT Active)" : "Ready (Interpreter)"
        }
    }

    func importFile(from url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let dest = imagesDir.appendingPathComponent(url.lastPathComponent)
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: url, to: dest)
            refreshStatus()
        } catch {
            statusMessage = "Import error: \(error.localizedDescription)"
        }
    }

    func toggleKeepAwake(_ enabled: Bool) {
        keepAwake = enabled
        UIApplication.shared.isIdleTimerDisabled = enabled
        if enabled {
            startSilentAudioKeepAlive()
        } else {
            stopSilentAudioKeepAlive()
        }
    }

    func startVM() {
        guard !isRunning else { return }
        refreshStatus()
        guard imagesReady else {
            emitConsole("\r\n[UbuntuPocket] Missing image files in Documents/images/.\r\n" +
                        "Expected: \(selectedArch.kernelName), \(selectedArch.initrdName) (optional), \(selectedArch.diskName)\r\n")
            return
        }

        var fds: [Int32] = [-1, -1]
        let pairRc = qb_create_serial_pair(&fds)
        guard pairRc == 0 else {
            statusMessage = "socketpair failed (\(pairRc))"
            return
        }

        let uiFD = fds[0]
        let qemuFD = fds[1]
        serialWriteFD = uiFD

        let source = DispatchSource.makeReadSource(fileDescriptor: uiFD, queue: ioQueue)
        source.setEventHandler { [weak self] in
            guard let self = self else { return }
            var buf = [UInt8](repeating: 0, count: 4096)
            let n = read(uiFD, &buf, buf.count)
            if n > 0 {
                let slice = Array(buf[0..<n])
                DispatchQueue.main.async {
                    self.onSerialOutput?(slice)
                }
            }
        }
        source.setCancelHandler {
            close(uiFD)
        }
        source.resume()
        serialReadSource = source

        let args = buildQemuArgs(arch: selectedArch, serialFD: qemuFD)
        let dylib = selectedArch.dylibName

        isRunning = true
        statusMessage = jitEnabled ? "Running \(selectedArch.displayName) (JIT)" : "Running \(selectedArch.displayName)"
        beginBgTask()

        vmQueue.async { [weak self] in
            var cArgs = args.map { strdup($0) }
            defer { cArgs.forEach { free($0) } }

            var errBuf = [CChar](repeating: 0, count: 512)
            let rc = qb_run_qemu(dylib, Int32(cArgs.count), &cArgs, &errBuf, Int32(errBuf.count))
            close(qemuFD)

            let errStr = String(cString: errBuf)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.serialReadSource?.cancel()
                self.serialReadSource = nil
                self.serialWriteFD = -1
                self.isRunning = false
                self.endBgTask()
                self.statusMessage = rc == 0 ? "Stopped" : "Exited (\(rc)): \(errStr)"
                self.emitConsole("\r\n[QEMU exited with code \(rc)] \(errStr)\r\n")
            }
        }
    }

    func sendSerial(_ data: ArraySlice<UInt8>) {
        guard isRunning, serialWriteFD >= 0 else { return }
        let bytes = Array(data)
        ioQueue.async { [fd = serialWriteFD] in
            bytes.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                _ = write(fd, base, bytes.count)
            }
        }
    }

    func sendRawCommand(_ cmd: String) {
        let bytes = Array((cmd + "\n").utf8)
        sendSerial(bytes[...])
    }

    private func emitConsole(_ text: String) {
        DispatchQueue.main.async {
            self.onSerialOutput?(Array(text.utf8))
        }
    }

    private func buildQemuArgs(arch: GuestArch, serialFD: Int32) -> [String] {
        let kernel = imagesDir.appendingPathComponent(arch.kernelName).path
        let initrd = imagesDir.appendingPathComponent(arch.initrdName).path
        let disk = imagesDir.appendingPathComponent(arch.diskName).path
        let hasInitrd = FileManager.default.fileExists(atPath: initrd)

        var args: [String] = ["qemu"]

        switch arch {
        case .arm64:
            args += ["-M", "virt", "-cpu", "cortex-a72"]
            args += ["-append", "console=ttyAMA0 root=/dev/vda rw earlycon=pl011,0x09000000"]
        case .x86_64:
            args += ["-M", "q35", "-cpu", "qemu64"]
            args += ["-append", "console=ttyS0 root=/dev/vda rw"]
        }

        let tcg = jitEnabled ? "tcg,thread=multi" : "tcg,thread=single"
        args += ["-accel", tcg]
        args += ["-smp", "\(cpuCores)", "-m", "\(memoryMB)"]
        args += ["-nographic", "-nodefaults"]
        args += ["-kernel", kernel]
        if hasInitrd {
            args += ["-initrd", initrd]
        }
        args += ["-drive", "if=virtio,file=\(disk),format=raw,cache=writeback"]
        args += ["-netdev", "user,id=net0,hostfwd=tcp::2222-:22", "-device", "virtio-net-pci,netdev=net0"]
        args += ["-fsdev", "local,id=fs0,path=\(sharedDir.path),security_model=none",
                 "-device", "virtio-9p-pci,fsdev=fs0,mount_tag=ios_shared"]
        args += ["-chardev", "socket,id=term0,fd=\(serialFD)", "-serial", "chardev:term0"]
        return args
    }

    private func startSilentAudioKeepAlive() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: [.mixWithOthers])
        try? session.setActive(true)
    }

    private func stopSilentAudioKeepAlive() {
        audioPlayer?.stop()
        try? AVAudioSession.sharedInstance().setActive(false)
    }

    private func beginBgTask() {
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "UbuntuVM") { [weak self] in
            self?.endBgTask()
        }
    }

    private func endBgTask() {
        if bgTask != .invalid {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
    }
}
