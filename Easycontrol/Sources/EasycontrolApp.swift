import SwiftUI

@main
struct EasycontrolApp: App {
    init() {
        AppLogger.installCrashHandler()
    }

    var body: some Scene {
        WindowGroup {
            MainView()
        }
    }
}
