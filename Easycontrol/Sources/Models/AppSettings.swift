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

    private init() {
        self.autoRotate = UserDefaults.standard.object(forKey: "autoRotate") as? Bool ?? true
        let savedLang = UserDefaults.standard.string(forKey: "appLanguage") ?? "zh"
        self.language = AppLanguage(rawValue: savedLang) ?? .zh
    }

    func toggleLanguage() {
        language = (language == .zh) ? .en : .zh
    }
}
