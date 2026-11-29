import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "system"
    case vi = "vi"
    case en = "en"

    var id: String { rawValue }

    var resolved: AppLanguage {
        if self != .system { return self }
        let code = Locale.preferredLanguages.first ?? "en"
        return code.hasPrefix("vi") ? .vi : .en
    }

    func optionTitle(in uiLang: AppLanguage) -> String {
        switch (self, uiLang.resolved) {
        case (.system, .vi): return "Theo máy"
        case (.system, _): return "System"
        case (.vi, _): return "Tiếng Việt"
        case (.en, _): return "English"
        }
    }
}

struct L10n {
    let lang: AppLanguage

    private var vi: Bool { lang.resolved == .vi }

    var settingsTitle: String { vi ? "Cài đặt" : "Settings" }
    var done: String { vi ? "Xong" : "Done" }
    var boot: String { vi ? "Khởi động" : "Boot" }
    var poweroff: String { vi ? "Tắt máy" : "Poweroff" }

    var archSection: String { vi ? "Kiến trúc" : "Architecture" }
    var guestCPU: String { vi ? "CPU ảo" : "Guest CPU" }

    var engineSection: String { vi ? "Chế độ thực thi (JIT / TCI)" : "Execution Engine (JIT / TCI)" }
    var enginePicker: String { vi ? "Chế độ" : "Mode" }
    var engineAuto: String { vi ? "Tự động" : "Auto" }
    var engineTCI: String { vi ? "Không JIT (TCI)" : "No JIT (TCI)" }
    var engineJIT: String { "JIT" }
    var engineHintAuto: String {
        vi ? "Tự dùng JIT nếu thiết bị đã kích JIT; nếu chưa sẽ chạy bằng trình thông dịch TCI (không cần JIT)."
           : "Uses JIT automatically when enabled; otherwise falls back to TCI interpreter (no JIT needed)."
    }
    var engineWarnNoJit: String {
        vi ? "Cảnh báo: Chế độ JIT yêu cầu kích JIT (StikDebug/SideStore). Hiện thiết bị đang NO-JIT."
           : "Warning: JIT mode requires JIT enabled (StikDebug/SideStore). Device is currently NO-JIT."
    }

    var resourcesSection: String { vi ? "Tài nguyên" : "Resources" }
    var cpuCores: String { vi ? "Số nhân CPU" : "CPU Cores" }
    var keepAwake: String { vi ? "Giữ màn hình & chạy nền" : "Keep Screen & Background Awake" }

    var languageSection: String { vi ? "Ngôn ngữ" : "Language" }
    var languagePicker: String { vi ? "Giao diện" : "Interface" }

    var imagesSection: String { vi ? "Image hệ điều hành" : "System Images" }
    var statusLabel: String { vi ? "Trạng thái" : "Status" }
    var importCustom: String { vi ? "Nhập file image thủ công..." : "Import Custom Image Files..." }
    func resetBundled(_ arch: String) -> String {
        vi ? "Khôi phục image \(arch) mặc định" : "Reset Bundled \(arch) Image"
    }

    var pathsSection: String { vi ? "Thư mục" : "Paths" }
    var pathsNote: String {
        vi ? "Thư mục chia sẻ (iOS): Documents/shared\nTrong Ubuntu: /mnt/ios"
           : "Shared folder (iOS): Documents/shared\nInside Ubuntu: /mnt/ios"
    }

    func ready(jit: Bool, tci: Bool, bundled: Bool) -> String {
        let mode = tci ? "TCI" : "JIT"
        if vi {
            let src = bundled ? " (Có sẵn)" : ""
            return "Sẵn sàng (\(mode))\(src)"
        } else {
            let src = bundled ? " (Bundled)" : ""
            return "Ready (\(mode))\(src)"
        }
    }

    func missing(_ k: String, _ d: String) -> String {
        vi ? "Thiếu \(k) / \(d)" : "Missing \(k) / \(d)"
    }

    func preparing(_ arch: String) -> String {
        vi ? "Đang giải nén image \(arch)..." : "Preparing \(arch) image..."
    }

    func running(_ arch: String, tci: Bool) -> String {
        let mode = tci ? "TCI" : "JIT"
        return vi ? "Đang chạy \(arch) (\(mode))" : "Running \(arch) (\(mode))"
    }

    var stopped: String { vi ? "Đã tắt" : "Stopped" }
    func exited(_ code: Int32, _ err: String) -> String {
        vi ? "Thoát (\(code)): \(err)" : "Exited (\(code)): \(err)"
    }

    func extractingBanner(_ arch: String) -> String {
        vi ? "\r\n[UbuntuPocket] Đang giải nén image \(arch) lần đầu (vui lòng chờ)...\r\n"
           : "\r\n[UbuntuPocket] Extracting bundled \(arch) image (first run)...\r\n"
    }

    func bootingBanner(_ arch: String, tci: Bool) -> String {
        let mode = tci ? (vi ? "Không JIT / TCI" : "No-JIT / TCI") : "JIT"
        return vi ? "\r\n[UbuntuPocket] Đang khởi động \(arch) (\(mode))...\r\n"
                  : "\r\n[UbuntuPocket] Booting \(arch) (\(mode))...\r\n"
    }

    var stageExtracting: String { vi ? "Đang giải nén image..." : "Extracting system image..." }
    var stageStartingVM: String { vi ? "Đang khởi tạo máy ảo QEMU..." : "Initializing QEMU..." }
    var stageKernel: String { vi ? "Đang nạp nhân Linux..." : "Booting Linux kernel..." }
    var stageRootfs: String { vi ? "Đang gắn hệ thống tệp..." : "Mounting root filesystem..." }
    var stageShell: String { vi ? "Đang mở Ubuntu shell..." : "Starting Ubuntu shell..." }
    var stageReady: String { vi ? "Ubuntu đã sẵn sàng!" : "Ubuntu ready!" }
    var showTerminalBtn: String { vi ? "Xem Terminal" : "Show Terminal" }
    var bootWaitHint: String {
        vi ? "Chế độ Không JIT (TCI) lần đầu boot có thể mất 30–120 giây."
           : "No-JIT (TCI) mode may take 30–120s on boot."
    }

    var terminalSection: String { vi ? "Giao diện Terminal" : "Terminal Appearance" }
    var terminalTheme: String { vi ? "Bảng màu" : "Color Theme" }
    var terminalFont: String { vi ? "Phông chữ" : "Font Family" }
    func terminalFontSize(_ size: Int) -> String {
        vi ? "Cỡ chữ: \(size) pt" : "Font Size: \(size) pt"
    }
    var previewTitle: String { vi ? "Xem trước Terminal" : "Terminal Preview" }
    var settingsA11y: String { vi ? "Mở cài đặt" : "Open settings" }
}
