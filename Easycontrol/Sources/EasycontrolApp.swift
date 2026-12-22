import SwiftUI
import UIKit

@MainActor
final class OrientationManager {
    static let shared = OrientationManager()
    var mask: UIInterfaceOrientationMask = (UserDefaults.standard.object(forKey: "autoRotate") as? Bool ?? true) ? .allButUpsideDown : .portrait

    func apply(mask: UIInterfaceOrientationMask, requestOrientation: UIInterfaceOrientationMask? = nil) {
        self.mask = mask
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                var vc = window.rootViewController
                while let presented = vc?.presentedViewController {
                    presented.setNeedsUpdateOfSupportedInterfaceOrientations()
                    vc = presented
                }
            }
            if let requestOrientation {
                windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: requestOrientation)) { _ in }
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationManager.shared.mask
    }
}

@main
struct EasycontrolApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var settings = AppSettings.shared

    init() {
        AppLogger.installCrashHandler()
    }

    var body: some Scene {
        WindowGroup {
            MainView()
                .preferredColorScheme(settings.themeMode.colorScheme)
                .onAppear {
                    settings.applyThemeToWindows()
                    OrientationManager.shared.apply(
                        mask: settings.autoRotate ? .allButUpsideDown : .portrait,
                        requestOrientation: settings.autoRotate ? nil : .portrait
                    )
                    BackgroundKeepAlive.shared.startMonitoring()
                }
        }
    }
}
