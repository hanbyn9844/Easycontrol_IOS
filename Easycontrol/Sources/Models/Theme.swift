import SwiftUI

enum AppTheme {
    static let background = Color(hex: 0xF3F4F6)
    static let onBackground = Color(hex: 0x242424)
    static let onBackgroundSecond = Color(hex: 0x636564)
    static let cardBackground = Color(hex: 0xFFFFFF)
    static let onCardBackground = Color(hex: 0x000000)
    static let onCardBackgroundSecond = Color(hex: 0x696969)

    static let button = Color(hex: 0x2E2E2E)
    static let onButton = Color(hex: 0xE0E0E0)
    static let alert = Color(hex: 0xCA5357)
    static let onAlert = Color(hex: 0xDED8D8)

    static let badgePairs: [(bg: Color, fg: Color)] = [
        (Color(hex: 0xEBF7FF), Color(hex: 0x0D94FD)),
        (Color(hex: 0xFDF0EF), Color(hex: 0xEE4F4B)),
        (Color(hex: 0xFFEFEF), Color(hex: 0xDC0115)),
        (Color(hex: 0xFFF2E9), Color(hex: 0xFE871E)),
        (Color(hex: 0xE7FFF2), Color(hex: 0x03CE5E)),
        (Color(hex: 0xEEEBFE), Color(hex: 0x8561FD)),
        (Color(hex: 0xEAF4FE), Color(hex: 0x39A2FD)),
        (Color(hex: 0xEAF0FE), Color(hex: 0x3A70FC)),
        (Color(hex: 0xECF9FF), Color(hex: 0x10BEF1))
    ]

    static func badgeColors(for uuid: String) -> (bg: Color, fg: Color) {
        var hash: UInt64 = 5381
        for byte in uuid.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        return badgePairs[Int(hash % UInt64(badgePairs.count))]
    }

    static func brandSymbol(for brand: String) -> String {
        switch brand.lowercased() {
        case "samsung", "xiaomi", "redmi", "poco", "google", "huawei", "oneplus", "oppo", "vivo", "honor", "motorola", "moto", "sony":
            return "smartphone"
        default:
            return "iphone.gen3"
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

@MainActor
func L(_ zh: String, _ en: String) -> String {
    AppSettings.shared.language == .zh ? zh : en
}
