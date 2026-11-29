import AVFoundation
import Foundation
import QemuBridge
import UIKit

enum GuestArch: String, CaseIterable, Identifiable {
    case x86_64 = "x86_64"
    case arm64 = "arm64"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .x86_64: return "Ubuntu x86_64"
        case .arm64: return "Ubuntu ARM64"
        }
    }

    var shortLabel: String {
        switch self {
        case .x86_64: return "x86_64"
        case .arm64: return "ARM64"
        }
    }

    func dylibName(useTCI: Bool) -> String {
        switch (self, useTCI) {
        case (.x86_64, false): return "libqemu-x86_64.dylib"
        case (.x86_64, true):  return "libqemu-x86_64-tci.dylib"
        case (.arm64, false):  return "libqemu-aarch64.dylib"
        case (.arm64, true):   return "libqemu-aarch64-tci.dylib"
        }
    }

    var kernelName: String { "vmlinuz-\(rawValue)" }
    var initrdName: String { "initrd-\(rawValue)" }
    var diskName: String { "ubuntu-\(rawValue).img" }
    var compressedDiskName: String { "ubuntu-\(rawValue).img.gz" }
}

enum TCGEngineMode: String, CaseIterable, Identifiable {
    case auto = "auto"
    case tci = "tci"
    case jit = "jit"

    var id: String { rawValue }
}

final class VMManager: ObservableObject {
    @Published var selectedArch: GuestArch {
        didSet {
            UserDefaults.standard.set(selectedArch.rawValue, forKey: "selectedArch")
            refreshStatus()
        }
    }
    @Published var engineMode: TCGEngineMode {
        didSet {
            UserDefaults.standard.set(engineMode.rawValue, forKey: "engineMode")
            refreshStatus()
        }
    }
    @Published var language: AppLanguage {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: "appLanguage")
            refreshStatus()
        }
    }
    @Published var memoryMB: Int {
        didSet { UserDefaults.standard.set(memoryMB, forKey: "memoryMB") }
    }
    @Published var cpuCores: Int {
        didSet { UserDefaults.standard.set(cpuCores, forKey: "cpuCores") }
    }
    @Published var terminalTheme: TerminalTheme {
        didSet { UserDefaults.standard.set(terminalTheme.rawValue, forKey: "terminalTheme") }
    }
    @Published var terminalFont: TerminalFontStyle {
        didSet { UserDefaults.standard.set(terminalFont.rawValue, forKey: "terminalFont") }
    }
    @Published var terminalFontSize: Int {
        didSet { UserDefaults.standard.set(terminalFontSize, forKey: "terminalFontSize") }
    }
    @Published var isRunning: Bool = false
    @Published var isPreparingImages: Bool = false
    @Published var jitEnabled: Bool = false
    @Published var keepAwake: Bool = false
    @Published var statusMessage: String = ""
    @Published var imagesReady: Bool = false
    @Published var bootProgress: Double = 0.0
    @Published var bootStageText: String = ""
    @Published var bootLogTail: String = ""
    @Published var showBootOverlay: Bool = false
    @Published var bootCompleted: Bool = false

    private var serialWriteFD: Int32 = -1
    private var serialReadSource: DispatchSourceRead?
    private var logReadSource: DispatchSourceRead?
    private var audioPlayer: AVAudioPlayer?
    private var bgTask: UIBackgroundTaskIdentifier = .invalid
    private var bootTimer: Timer?
    private var bootMaxCap: Double = 0.62
    private var bootElapsedSeconds: Int = 0
    private var bootBaseStageText: String = ""
    private var serialLineBuffer: String = ""
    private let ioQueue = DispatchQueue(label: "com.ninh.ubuntupocket.serial", qos: .userInteractive)
    private let vmQueue = DispatchQueue(label: "com.ninh.ubuntupocket.qemu", qos: .userInitiated)

    var onSerialOutput: (([UInt8]) -> Void)?

    var l10n: L10n { L10n(lang: language) }

    var shouldUseTCI: Bool {
        switch engineMode {
        case .auto: return !jitEnabled
        case .tci:  return true
        case .jit:  return false
        }
    }

    init() {
        let savedArch = UserDefaults.standard.string(forKey: "selectedArch")
        self.selectedArch = GuestArch(rawValue: savedArch ?? "") ?? .x86_64

        let savedEngine = UserDefaults.standard.string(forKey: "engineMode")
        self.engineMode = TCGEngineMode(rawValue: savedEngine ?? "") ?? .auto

        let savedLang = UserDefaults.standard.string(forKey: "appLanguage")
        self.language = AppLanguage(rawValue: savedLang ?? "") ?? .system

        let savedMem = UserDefaults.standard.integer(forKey: "memoryMB")
        self.memoryMB = savedMem >= 512 ? savedMem : 512

        let savedCores = UserDefaults.standard.integer(forKey: "cpuCores")
        self.cpuCores = (1...4).contains(savedCores) ? savedCores : 1

        let savedTheme = UserDefaults.standard.string(forKey: "terminalTheme")
        self.terminalTheme = TerminalTheme(rawValue: savedTheme ?? "") ?? .ubuntuAubergine

        let savedFont = UserDefaults.standard.string(forKey: "terminalFont")
        self.terminalFont = TerminalFontStyle(rawValue: savedFont ?? "") ?? .sfMono

        let savedFontSize = UserDefaults.standard.integer(forKey: "terminalFontSize")
        self.terminalFontSize = (10...20).contains(savedFontSize) ? savedFontSize : 13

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

    var bundledImagesDir: URL? {
        Bundle.main.url(forResource: "BundledImages", withExtension: nil)
    }

    var bundledBiosDir: URL? {
        Bundle.main.url(forResource: "pc-bios", withExtension: nil)
    }

    func hasBundledImages(for arch: GuestArch) -> Bool {
        guard let dir = bundledImagesDir else { return false }
        let fm = FileManager.default
        let hasKernel = fm.fileExists(atPath: dir.appendingPathComponent(arch.kernelName).path)
        let hasDisk = fm.fileExists(atPath: dir.appendingPathComponent(arch.compressedDiskName).path) ||
                      fm.fileExists(atPath: dir.appendingPathComponent(arch.diskName).path)
        return hasKernel && hasDisk
    }

    func refreshStatus() {
        jitEnabled = qb_is_jit_enabled()
        let fm = FileManager.default
        let kernelURL = imagesDir.appendingPathComponent(selectedArch.kernelName)
        let diskURL = imagesDir.appendingPathComponent(selectedArch.diskName)
        let docsReady = fm.fileExists(atPath: kernelURL.path) && fm.fileExists(atPath: diskURL.path)
        let bundledReady = hasBundledImages(for: selectedArch)
        imagesReady = docsReady || bundledReady

        if isPreparingImages { return }
        if !imagesReady {
            statusMessage = l10n.missing(selectedArch.kernelName, selectedArch.diskName)
        } else if !isRunning {
            statusMessage = l10n.ready(jit: jitEnabled, tci: shouldUseTCI, bundled: !docsReady)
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

    func resetBundledImages() {
        guard !isRunning, !isPreparingImages else { return }
        let arch = selectedArch
        let fm = FileManager.default
        for name in [arch.kernelName, arch.initrdName, arch.diskName] {
            try? fm.removeItem(at: imagesDir.appendingPathComponent(name))
        }
        ensureImagesReady(for: arch) { _ in }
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

    private func ensureImagesReady(for arch: GuestArch, completion: @escaping (Bool) -> Void) {
        let fm = FileManager.default
        let dstKernel = imagesDir.appendingPathComponent(arch.kernelName)
        let dstInitrd = imagesDir.appendingPathComponent(arch.initrdName)
        let dstDisk = imagesDir.appendingPathComponent(arch.diskName)

        if fm.fileExists(atPath: dstKernel.path) && fm.fileExists(atPath: dstDisk.path) {
            completion(true)
            return
        }

        guard let bundleDir = bundledImagesDir, hasBundledImages(for: arch) else {
            completion(false)
            return
        }

        isPreparingImages = true
        statusMessage = l10n.preparing(arch.shortLabel)
        bootStageText = l10n.stageExtracting
        bootProgress = 0.02
        showBootOverlay = true
        emitConsole(l10n.extractingBanner(arch.shortLabel))

        vmQueue.async { [weak self] in
            guard let self = self else { return }
            var extractErr: String?
            do {
                let srcKernel = bundleDir.appendingPathComponent(arch.kernelName)
                if !fm.fileExists(atPath: dstKernel.path) && fm.fileExists(atPath: srcKernel.path) {
                    try fm.copyItem(at: srcKernel, to: dstKernel)
                }

                let srcInitrd = bundleDir.appendingPathComponent(arch.initrdName)
                if !fm.fileExists(atPath: dstInitrd.path) && fm.fileExists(atPath: srcInitrd.path) {
                    try fm.copyItem(at: srcInitrd, to: dstInitrd)
                }

                if !fm.fileExists(atPath: dstDisk.path) {
                    let srcGz = bundleDir.appendingPathComponent(arch.compressedDiskName)
                    let srcRaw = bundleDir.appendingPathComponent(arch.diskName)
                    if fm.fileExists(atPath: srcGz.path) {
                        let tmpDisk = self.imagesDir.appendingPathComponent(arch.diskName + ".tmp")
                        try? fm.removeItem(at: tmpDisk)
                        let ctx = Unmanaged.passRetained(self).toOpaque()
                        let rc = qb_gunzip_file(srcGz.path, tmpDisk.path, { progress, rawCtx in
                            guard let rawCtx = rawCtx else { return }
                            let mgr = Unmanaged<VMManager>.fromOpaque(rawCtx).takeUnretainedValue()
                            DispatchQueue.main.async {
                                mgr.updateExtractProgress(progress)
                            }
                        }, ctx)
                        Unmanaged<VMManager>.fromOpaque(ctx).release()
                        if rc != 0 {
                            extractErr = "Decompress failed (errno \(rc))"
                        } else {
                            try fm.moveItem(at: tmpDisk, to: dstDisk)
                        }
                    } else if fm.fileExists(atPath: srcRaw.path) {
                        try fm.copyItem(at: srcRaw, to: dstDisk)
                    }
                }
            } catch {
                extractErr = error.localizedDescription
            }

            DispatchQueue.main.async {
                self.isPreparingImages = false
                self.refreshStatus()
                if let err = extractErr {
                    self.statusMessage = err
                    self.showBootOverlay = false
                    self.emitConsole("\r\n[UbuntuPocket] \(err)\r\n")
                    completion(false)
                } else {
                    self.bootProgress = max(self.bootProgress, 0.35)
                    completion(true)
                }
            }
        }
    }

    func updateExtractProgress(_ fraction: Double) {
        let clamped = min(max(fraction, 0.0), 1.0)
        bootProgress = max(bootProgress, clamped * 0.35)
        bootStageText = l10n.stageExtracting
    }

    func dismissBootOverlay() {
        showBootOverlay = false
        stopBootTimer()
    }

    private func setBootStage(_ text: String) {
        bootBaseStageText = text
        bootStageText = bootElapsedSeconds >= 5 ? "\(text) (\(bootElapsedSeconds)s)" : text
    }

    private func startBootTimer() {
        stopBootTimer()
        bootElapsedSeconds = 0
        bootTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self, self.isRunning, !self.bootCompleted else { return }
            self.bootElapsedSeconds += 1
            if self.bootProgress < self.bootMaxCap {
                let step = (self.bootMaxCap - self.bootProgress) * 0.08
                self.bootProgress = min(self.bootMaxCap, self.bootProgress + max(step, 0.005))
            }
            if self.bootElapsedSeconds >= 5 && !self.bootBaseStageText.isEmpty {
                self.bootStageText = "\(self.bootBaseStageText) (\(self.bootElapsedSeconds)s)"
            }
        }
    }

    private func stopBootTimer() {
        bootTimer?.invalidate()
        bootTimer = nil
    }

    private func observeBootOutput(_ bytes: [UInt8]) {
        guard !bootCompleted else { return }
        let chunk = String(decoding: bytes, as: UTF8.self)
        serialLineBuffer += chunk
        if serialLineBuffer.count > 4096 {
            serialLineBuffer = String(serialLineBuffer.suffix(2048))
        }
        let lines = serialLineBuffer.components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let last = lines.last {
            bootLogTail = String(last.suffix(90))
        }

        let lower = serialLineBuffer.lowercased()
        if lower.contains("ubuntu 24.04") || lower.contains("shared ios folder") || lower.contains("root@ubuntu-pocket") {
            bootCompleted = true
            bootProgress = 1.0
            setBootStage(l10n.stageReady)
            stopBootTimer()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                self?.showBootOverlay = false
            }
        } else if lower.contains("pocket-init") || lower.contains("run /sbin/init") || lower.contains("switch_root") {
            bootMaxCap = 0.96
            if bootProgress < 0.85 { bootProgress = 0.85 }
            setBootStage(l10n.stageShell)
        } else if lower.contains("vfs: mounted root") || lower.contains("ext4-fs") || lower.contains("virtio_blk") {
            bootMaxCap = 0.84
            if bootProgress < 0.70 { bootProgress = 0.70 }
            setBootStage(l10n.stageRootfs)
        } else if lower.contains("linux version") || lower.contains("booting linux") || lower.contains("earlycon") {
            bootMaxCap = 0.72
            if bootProgress < 0.55 { bootProgress = 0.55 }
            setBootStage(l10n.stageKernel)
        } else if lower.contains("decompressing linux") || lower.contains("booting the kernel") {
            bootMaxCap = 0.66
            if bootProgress < 0.45 { bootProgress = 0.45 }
            setBootStage(l10n.stageKernel)
        }
    }

    func startVM() {
        guard !isRunning, !isPreparingImages else { return }
        jitEnabled = qb_is_jit_enabled()
        let arch = selectedArch
        let useTCI = shouldUseTCI
        bootCompleted = false
        bootLogTail = ""
        serialLineBuffer = ""
        bootElapsedSeconds = 0
        bootProgress = 0.05
        bootMaxCap = 0.62
        setBootStage(l10n.stageStartingVM)
        showBootOverlay = true

        ensureImagesReady(for: arch) { [weak self] ok in
            guard let self = self else { return }
            guard ok else {
                self.showBootOverlay = false
                self.stopBootTimer()
                self.emitConsole("\r\n[UbuntuPocket] \(self.l10n.missing(arch.kernelName, arch.diskName))\r\n")
                return
            }
            self.launchQemu(arch: arch, useTCI: useTCI)
        }
    }

    private func makeReadSource(fd: Int32) -> DispatchSourceRead {
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
        src.setEventHandler { [weak self] in
            var buf = [UInt8](repeating: 0, count: 4096)
            var collected: [UInt8] = []
            var hitEOF = false
            while true {
                let n = read(fd, &buf, buf.count)
                if n > 0 {
                    collected.append(contentsOf: buf[0..<n])
                    if collected.count >= 16384 { break }
                } else if n == 0 {
                    hitEOF = true
                    break
                } else {
                    if errno == EINTR { continue }
                    if errno != EAGAIN && errno != EWOULDBLOCK { hitEOF = true }
                    break
                }
            }
            if !collected.isEmpty, let self = self {
                DispatchQueue.main.async {
                    self.observeBootOutput(collected)
                    self.onSerialOutput?(collected)
                }
            }
            if hitEOF {
                src.cancel()
            }
        }
        src.setCancelHandler {
            close(fd)
            src.setEventHandler(handler: nil)
            src.setCancelHandler(handler: nil)
        }
        src.resume()
        return src
    }

    private func launchQemu(arch: GuestArch, useTCI: Bool) {
        var fds: [Int32] = [-1, -1]
        let pairRc = qb_create_serial_pair(&fds)
        guard pairRc == 0 else {
            statusMessage = "socketpair failed (\(pairRc))"
            return
        }

        let uiFD = fds[0]
        let qemuFD = fds[1]
        serialWriteFD = uiFD
        serialReadSource = makeReadSource(fd: uiFD)

        var logPipe: [Int32] = [-1, -1]
        var logWriteFD: Int32 = -1
        if pipe(&logPipe) == 0 {
            let flags = fcntl(logPipe[0], F_GETFL, 0)
            if flags >= 0 { _ = fcntl(logPipe[0], F_SETFL, flags | O_NONBLOCK) }
            logReadSource = makeReadSource(fd: logPipe[0])
            logWriteFD = logPipe[1]
        }

        let args = buildQemuArgs(arch: arch, useTCI: useTCI, serialFD: qemuFD)
        let dylib = arch.dylibName(useTCI: useTCI)

        isRunning = true
        statusMessage = l10n.running(arch.shortLabel, tci: useTCI)
        setBootStage(l10n.stageKernel)
        if bootProgress < 0.38 { bootProgress = 0.38 }
        startBootTimer()
        emitConsole(l10n.bootingBanner(arch.shortLabel, tci: useTCI))
        beginBgTask()

        vmQueue.async { [weak self] in
            var cArgs: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
            cArgs.append(nil)
            defer { cArgs.forEach { if let p = $0 { free(p) } } }

            var errBuf = [CChar](repeating: 0, count: 512)
            let rc = qb_run_qemu(dylib, Int32(args.count), &cArgs, logWriteFD, &errBuf, Int32(errBuf.count))
            close(qemuFD)
            if logWriteFD >= 0 { close(logWriteFD) }

            let errStr = String(cString: errBuf)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.serialReadSource?.cancel()
                self.serialReadSource = nil
                self.logReadSource?.cancel()
                self.logReadSource = nil
                self.serialWriteFD = -1
                self.isRunning = false
                self.showBootOverlay = false
                self.stopBootTimer()
                self.endBgTask()
                self.statusMessage = rc == 0 ? self.l10n.stopped : self.l10n.exited(rc, errStr)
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

    private func buildQemuArgs(arch: GuestArch, useTCI: Bool, serialFD: Int32) -> [String] {
        let kernel = imagesDir.appendingPathComponent(arch.kernelName).path
        let initrd = imagesDir.appendingPathComponent(arch.initrdName).path
        let disk = imagesDir.appendingPathComponent(arch.diskName).path
        let hasInitrd = FileManager.default.fileExists(atPath: initrd)

        var args: [String] = ["qemu"]

        if let biosDir = bundledBiosDir {
            args += ["-L", biosDir.path]
        }

        switch arch {
        case .arm64:
            args += ["-M", "virt", "-cpu", "cortex-a72"]
            args += ["-append", "console=ttyAMA0 root=/dev/vda rw earlycon=pl011,0x09000000"]
        case .x86_64:
            args += ["-M", "pc", "-cpu", "qemu64"]
            if let biosDir = bundledBiosDir {
                let qboot = biosDir.appendingPathComponent("qboot.rom")
                if FileManager.default.fileExists(atPath: qboot.path) {
                    args += ["-bios", qboot.path]
                }
            }
            args += ["-append", "earlyprintk=serial,ttyS0,115200 console=ttyS0 root=/dev/vda rw nokaslr"]
        }

        let singleThreadTCG = useTCI || !jitEnabled
        let tcg = singleThreadTCG ? "tcg,thread=single" : "tcg,thread=multi"
        let effectiveCores = singleThreadTCG ? 1 : cpuCores
        args += ["-accel", tcg]
        args += ["-smp", "\(effectiveCores)", "-m", "\(memoryMB)"]
        args += ["-nographic", "-nodefaults"]
        args += ["-kernel", kernel]
        if hasInitrd {
            args += ["-initrd", initrd]
        }
        args += ["-drive", "if=virtio,file=\(disk),format=raw,cache=writeback"]
        args += ["-netdev", "user,id=net0,hostfwd=tcp:127.0.0.1:2222-:22", "-device", "virtio-net-pci,netdev=net0"]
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
