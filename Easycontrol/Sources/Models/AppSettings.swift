import Foundation
import Combine

enum AppLanguage: String, CaseIterable {
    case zh = "zh"
    case en = "en"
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
        didSet { UserDefaults.standard.set(autoRotate, forKey: "autoRotate") }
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
    }

    func toggleLanguage() {
        language = (language == .zh) ? .en : .zh
    }
}
