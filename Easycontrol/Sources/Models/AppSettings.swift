import Foundation
import Combine

enum AppLanguage: String, CaseIterable {
    case zh = "zh"
    case en = "en"
}

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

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

    private init() {
        self.autoRotate = UserDefaults.standard.object(forKey: "autoRotate") as? Bool ?? true
        let savedLang = UserDefaults.standard.string(forKey: "appLanguage") ?? "zh"
        self.language = AppLanguage(rawValue: savedLang) ?? .zh
        let logEnabled = UserDefaults.standard.object(forKey: "enableLogging") as? Bool ?? false
        self.enableLogging = logEnabled
        AppLogger.isEnabled = logEnabled
    }

    func toggleLanguage() {
        language = (language == .zh) ? .en : .zh
    }
}
