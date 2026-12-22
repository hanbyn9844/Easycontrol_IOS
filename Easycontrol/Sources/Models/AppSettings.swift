import Foundation
import Combine
import SwiftUI
import UIKit

enum AppLanguage: String, CaseIterable {
    case zh = "zh"
    case en = "en"
}

enum AppThemeMode: String, CaseIterable, Codable, Sendable {
    case system = "system"
    case dark = "dark"
    case light = "light"

    var displayTitle: String {
        switch self {
        case .system: return L("跟随手机", "Follow System")
        case .dark: return L("黑夜模式", "Dark Mode")
        case .light: return L("白天模式", "Light Mode")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }

    var uiStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .dark: return .dark
        case .light: return .light
        }
    }
}

enum BackgroundKeepAliveOption: Int, CaseIterable, Codable, Sendable {
    case off = 0
    case min3 = 180
    case min5 = 300
    case min10 = 600

    var seconds: Int { rawValue }

    var displayTitle: String {
        switch self {
        case .off: return L("关闭（切后台即断开）", "Off")
        case .min3: return L("3 分钟", "3 Minutes")
        case .min5: return L("5 分钟", "5 Minutes")
        case .min10: return L("10 分钟", "10 Minutes")
        }
    }
}

enum GlobalNetworkRoute: String, CaseIterable, Codable, Sendable {
    case auto = "auto"
    case lan = "lan"
    case wan = "wan"

    var shortTitle: String {
        switch self {
        case .auto: return L("自动", "Auto")
        case .lan: return L("内网", "LAN")
        case .wan: return L("外网", "WAN")
        }
    }

    var displayTitle: String {
        switch self {
        case .auto: return L("自动（内网优先）", "Auto (LAN First)")
        case .lan: return L("仅内网", "LAN Only")
        case .wan: return L("仅外网", "WAN Only")
        }
    }

    var systemImage: String {
        switch self {
        case .auto: return "arrow.triangle.branch"
        case .lan: return "house.fill"
        case .wan: return "globe"
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private static let networkRouteKey = "networkRoute"

    @Published var autoRotate: Bool {
        didSet {
            UserDefaults.standard.set(autoRotate, forKey: "autoRotate")
            OrientationManager.shared.apply(
                mask: autoRotate ? .allButUpsideDown : .portrait,
                requestOrientation: autoRotate ? nil : .portrait
            )
        }
    }

    @Published var language: AppLanguage {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "appLanguage") }
    }

    @Published var enableLogging: Bool {
        didSet {
            UserDefaults.standard.set(enableLogging, forKey: "enableLogging")
            AppLogger.isEnabled = enableLogging
        }
    }

    @Published var networkRoute: GlobalNetworkRoute {
        didSet { UserDefaults.standard.set(networkRoute.rawValue, forKey: Self.networkRouteKey) }
    }

    @Published var themeMode: AppThemeMode {
        didSet {
            UserDefaults.standard.set(themeMode.rawValue, forKey: "appThemeMode")
            applyThemeToWindows()
        }
    }

    @Published var backgroundKeepAlive: BackgroundKeepAliveOption {
        didSet { UserDefaults.standard.set(backgroundKeepAlive.rawValue, forKey: "backgroundKeepAliveSeconds") }
    }

    nonisolated static var currentNetworkRoute: GlobalNetworkRoute {
        let raw = UserDefaults.standard.string(forKey: networkRouteKey) ?? GlobalNetworkRoute.auto.rawValue
        return GlobalNetworkRoute(rawValue: raw) ?? .auto
    }

    nonisolated static var currentLanguage: AppLanguage {
        let raw = UserDefaults.standard.string(forKey: "appLanguage") ?? AppLanguage.zh.rawValue
        return AppLanguage(rawValue: raw) ?? .zh
    }

    private init() {
        self.autoRotate = UserDefaults.standard.object(forKey: "autoRotate") as? Bool ?? true
        let savedLang = UserDefaults.standard.string(forKey: "appLanguage") ?? "zh"
        self.language = AppLanguage(rawValue: savedLang) ?? .zh
        let logEnabled = UserDefaults.standard.object(forKey: "enableLogging") as? Bool ?? false
        self.enableLogging = logEnabled
        AppLogger.isEnabled = logEnabled
        let savedRoute = UserDefaults.standard.string(forKey: Self.networkRouteKey) ?? GlobalNetworkRoute.auto.rawValue
        self.networkRoute = GlobalNetworkRoute(rawValue: savedRoute) ?? .auto
        let savedTheme = UserDefaults.standard.string(forKey: "appThemeMode") ?? AppThemeMode.system.rawValue
        self.themeMode = AppThemeMode(rawValue: savedTheme) ?? .system
        let savedKeepAlive = UserDefaults.standard.object(forKey: "backgroundKeepAliveSeconds") as? Int ?? BackgroundKeepAliveOption.min5.rawValue
        self.backgroundKeepAlive = BackgroundKeepAliveOption(rawValue: savedKeepAlive) ?? .min5
    }

    func applyThemeToWindows() {
        let style = themeMode.uiStyle
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = style
                var vc = window.rootViewController
                while let current = vc {
                    current.overrideUserInterfaceStyle = style
                    vc = current.presentedViewController
                }
            }
        }
    }

    func toggleLanguage() {
        language = (language == .zh) ? .en : .zh
    }
}
