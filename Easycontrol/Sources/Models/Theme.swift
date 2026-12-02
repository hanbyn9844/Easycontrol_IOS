import SwiftUI
import UIKit

enum AppTheme {
    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { trait in
            let hex = (trait.userInterfaceStyle == .dark) ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: 1.0
            )
        })
    }

    static let background = dynamic(light: 0xF3F4F6, dark: 0x000000)
    static let onBackground = dynamic(light: 0x242424, dark: 0xF5F5F7)
    static let onBackgroundSecond = dynamic(light: 0x636564, dark: 0x8E8E93)
    static let cardBackground = dynamic(light: 0xFFFFFF, dark: 0x1C1C1E)
    static let onCardBackground = dynamic(light: 0x000000, dark: 0xFFFFFF)
    static let onCardBackgroundSecond = dynamic(light: 0x696969, dark: 0x98989D)

    static let button = dynamic(light: 0x2E2E2E, dark: 0x2C2C2E)
    static let onButton = dynamic(light: 0xE0E0E0, dark: 0xFFFFFF)
    static let alert = Color(hex: 0xCA5357)
    static let onAlert = Color(hex: 0xDED8D8)

    static let badgePairs: [(bg: Color, fg: Color)] = [
        (dynamic(light: 0xEBF7FF, dark: 0x102A3D), Color(hex: 0x0D94FD)),
        (dynamic(light: 0xFDF0EF, dark: 0x3D1B1A), Color(hex: 0xEE4F4B)),
        (dynamic(light: 0xFFEFEF, dark: 0x3D1418), Color(hex: 0xDC0115)),
        (dynamic(light: 0xFFF2E9, dark: 0x3D2614), Color(hex: 0xFE871E)),
        (dynamic(light: 0xE7FFF2, dark: 0x113622), Color(hex: 0x03CE5E)),
        (dynamic(light: 0xEEEBFE, dark: 0x261D40), Color(hex: 0x8561FD)),
        (dynamic(light: 0xEAF4FE, dark: 0x132B40), Color(hex: 0x39A2FD)),
        (dynamic(light: 0xEAF0FE, dark: 0x152540), Color(hex: 0x3A70FC)),
        (dynamic(light: 0xECF9FF, dark: 0x10313D), Color(hex: 0x10BEF1))
    ]

    static func badgeColors(for uuid: String) -> (bg: Color, fg: Color) {
        var hash: UInt64 = 5381
        for byte in uuid.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        return badgePairs[Int(hash % UInt64(badgePairs.count))]
    }

    static func normalizedKnownBrand(in raw: String) -> String? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }
        if lower.contains("samsung") || lower.hasPrefix("sm-") { return "samsung" }
        if lower.contains("xiaomi") || lower.contains("redmi") || lower.contains("poco") { return "xiaomi" }
        if lower.contains("google") || lower.contains("pixel") { return "google" }
        if lower.contains("huawei") { return "huawei" }
        if lower.contains("oneplus") { return "oneplus" }
        if lower.contains("oppo") { return "oppo" }
        if lower.contains("vivo") || lower.contains("iqoo") { return "vivo" }
        if lower.contains("honor") { return "honor" }
        if lower.contains("motorola") || lower.contains("moto") { return "motorola" }
        if lower.contains("sony") { return "sony" }
        return nil
    }

    static func brandSymbol(for brand: String) -> String {
        normalizedKnownBrand(in: brand) != nil ? "smartphone" : "iphone.gen3"
    }

    static func brandAssetName(for brand: String) -> String? {
        guard let known = normalizedKnownBrand(in: brand) else { return nil }
        switch known {
        case "samsung": return "brand_samsung"
        case "xiaomi": return "brand_xiaomi"
        case "google": return "brand_google"
        case "huawei": return "brand_huawei"
        case "oneplus": return "brand_oneplus"
        case "oppo": return "brand_oppo"
        case "vivo": return "brand_vivo"
        case "honor": return "brand_honor"
        case "motorola": return "brand_motorola"
        case "sony": return "brand_sony"
        default: return nil
        }
    }

    static func brandDisplayLabel(for brand: String) -> String? {
        let b = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        return b.isEmpty ? nil : b.capitalized
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

func L(_ zh: String, _ en: String) -> String {
    AppSettings.currentLanguage == .zh ? zh : en
}
