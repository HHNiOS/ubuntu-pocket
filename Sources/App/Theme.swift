import SwiftUI
import UIKit

enum UbuntuPalette {
    static let orange = Color(red: 0xE9 / 255.0, green: 0x54 / 255.0, blue: 0x20 / 255.0)
    static let aubergine = Color(red: 0x30 / 255.0, green: 0x0A / 255.0, blue: 0x24 / 255.0)
    static let aubergineDeep = Color(red: 0x1E / 255.0, green: 0x07 / 255.0, blue: 0x17 / 255.0)
    static let yaruBar = Color(red: 0x24 / 255.0, green: 0x1F / 255.0, blue: 0x24 / 255.0)
    static let yaruSurface = Color(red: 0x1D / 255.0, green: 0x1A / 255.0, blue: 0x1D / 255.0)
    static let yaruCard = Color(red: 0x2B / 255.0, green: 0x25 / 255.0, blue: 0x2A / 255.0)
    static let success = Color(red: 0x26 / 255.0, green: 0xA2 / 255.0, blue: 0x69 / 255.0)
    static let info = Color(red: 0x35 / 255.0, green: 0x84 / 255.0, blue: 0xE4 / 255.0)
    static let warning = Color(red: 0xE5 / 255.0, green: 0xA5 / 255.0, blue: 0x0A / 255.0)
    static let danger = Color(red: 0xE0 / 255.0, green: 0x1B / 255.0, blue: 0x24 / 255.0)
    static let textPrimary = Color(red: 0xF6 / 255.0, green: 0xF5 / 255.0, blue: 0xF4 / 255.0)
    static let textSecondary = Color(red: 0xC0 / 255.0, green: 0xBF / 255.0, blue: 0xBC / 255.0)

    static let uiOrange = UIColor(red: 0xE9 / 255.0, green: 0x54 / 255.0, blue: 0x20 / 255.0, alpha: 1.0)
    static let uiYaruBar = UIColor(red: 0x24 / 255.0, green: 0x1F / 255.0, blue: 0x24 / 255.0, alpha: 1.0)
    static let uiTextPrimary = UIColor(red: 0xF6 / 255.0, green: 0xF5 / 255.0, blue: 0xF4 / 255.0, alpha: 1.0)
}

enum TerminalTheme: String, CaseIterable, Identifiable {
    case ubuntuAubergine = "ubuntu"
    case yaruDark = "yaru"
    case oledDark = "oled"
    case nordicSlate = "nord"

    var id: String { rawValue }

    var backgroundColor: UIColor {
        switch self {
        case .ubuntuAubergine: return UIColor(red: 0x30 / 255.0, green: 0x0A / 255.0, blue: 0x24 / 255.0, alpha: 1.0)
        case .yaruDark:        return UIColor(red: 0x1D / 255.0, green: 0x1B / 255.0, blue: 0x1E / 255.0, alpha: 1.0)
        case .oledDark:        return UIColor(red: 0x09 / 255.0, green: 0x0B / 255.0, blue: 0x10 / 255.0, alpha: 1.0)
        case .nordicSlate:     return UIColor(red: 0x1E / 255.0, green: 0x24 / 255.0, blue: 0x30 / 255.0, alpha: 1.0)
        }
    }

    var foregroundColor: UIColor {
        switch self {
        case .ubuntuAubergine: return UIColor(red: 0xF5 / 255.0, green: 0xF2 / 255.0, blue: 0xF5 / 255.0, alpha: 1.0)
        case .yaruDark:        return UIColor(red: 0xEE / 255.0, green: 0xEE / 255.0, blue: 0xEC / 255.0, alpha: 1.0)
        case .oledDark:        return UIColor(red: 0xF1 / 255.0, green: 0xF5 / 255.0, blue: 0xF9 / 255.0, alpha: 1.0)
        case .nordicSlate:     return UIColor(red: 0xEC / 255.0, green: 0xEF / 255.0, blue: 0xF4 / 255.0, alpha: 1.0)
        }
    }

    func title(in lang: AppLanguage) -> String {
        let vi = lang.resolved == .vi
        switch self {
        case .ubuntuAubergine: return vi ? "Ubuntu Tím than" : "Ubuntu Aubergine"
        case .yaruDark:        return "Yaru Dark"
        case .oledDark:        return "OLED Black"
        case .nordicSlate:     return "Nordic Slate"
        }
    }
}

enum TerminalFontStyle: String, CaseIterable, Identifiable {
    case sfMono = "sf_mono"
    case sfMonoMedium = "sf_mono_med"
    case menlo = "menlo"
    case courierNew = "courier"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .sfMono:       return "SF Mono"
        case .sfMonoMedium: return "SF Mono Bold"
        case .menlo:        return "Menlo"
        case .courierNew:   return "Courier New"
        }
    }

    func uiFont(size: CGFloat) -> UIFont {
        switch self {
        case .sfMono:
            return UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
        case .sfMonoMedium:
            return UIFont.monospacedSystemFont(ofSize: size, weight: .medium)
        case .menlo:
            return UIFont(name: "Menlo-Regular", size: size) ?? UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
        case .courierNew:
            return UIFont(name: "CourierNewPSMT", size: size) ?? UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }

    func swiftUIFont(size: CGFloat) -> Font {
        Font(uiFont(size: size))
    }
}
