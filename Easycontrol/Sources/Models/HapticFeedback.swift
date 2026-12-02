import Foundation
import CoreHaptics
import AudioToolbox
import UIKit

@MainActor
final class HapticFeedback {
    static let shared = HapticFeedback()

    private var engine: CHHapticEngine?
    private var didLogCapability = false

    private init() {}

    func prepare() {
        let supports = CHHapticEngine.capabilitiesForHardware().supportsHaptics
        if !didLogCapability {
            didLogCapability = true
            AppLogger.log("Haptic", "prepare supportsCoreHaptics=\(supports)")
        }
        _ = ensureEngine()
    }

    func impact(intensity: Float = 1.0, sharpness: Float = 0.7, style: UIImpactFeedbackGenerator.FeedbackStyle = .heavy) {
        let supports = CHHapticEngine.capabilitiesForHardware().supportsHaptics
        if !didLogCapability {
            didLogCapability = true
            AppLogger.log("Haptic", "impact supportsCoreHaptics=\(supports)")
        }

        if supports, let eng = ensureEngine() {
            do {
                try eng.start()
                let event = CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
                    ],
                    relativeTime: 0
                )
                let pattern = try CHHapticPattern(events: [event], parameters: [])
                let player = try eng.makePlayer(with: pattern)
                try player.start(atTime: CHHapticTimeImmediate)
                AppLogger.log("Haptic", "CoreHaptics played intensity=\(intensity)")
                return
            } catch {
                AppLogger.log("Haptic", "CoreHaptics play failed: \(error.localizedDescription)")
            }
        }

        if let view = activeWindowView() {
            let gen = UIImpactFeedbackGenerator(style: style, view: view)
            gen.prepare()
            gen.impactOccurred(intensity: CGFloat(intensity))
            AppLogger.log("Haptic", "UIImpactFeedbackGenerator played intensity=\(intensity)")
        } else {
            AudioServicesPlaySystemSound(1520)
            AppLogger.log("Haptic", "AudioServicesPlaySystemSound(1520) played")
        }
    }

    func selection() {
        impact(intensity: 0.45, sharpness: 0.85, style: .light)
    }

    private func ensureEngine() -> CHHapticEngine? {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return nil }
        if let engine { return engine }
        do {
            let created = try CHHapticEngine()
            created.isAutoShutdownEnabled = true
            created.resetHandler = { [weak self] in
                Task { @MainActor in
                    try? self?.engine?.start()
                }
            }
            created.stoppedHandler = { [weak self] reason in
                Task { @MainActor in
                    if reason != .idleTimeout {
                        AppLogger.log("Haptic", "CoreHaptics stopped reason=\(reason.rawValue)")
                    }
                    self?.engine = nil
                }
            }
            try created.start()
            self.engine = created
            return created
        } catch {
            AppLogger.log("Haptic", "CoreHaptics init failed: \(error.localizedDescription)")
            return nil
        }
    }

    private func activeWindowView() -> UIView? {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            if let key = windowScene.windows.first(where: { $0.isKeyWindow }) {
                return key
            }
            if let first = windowScene.windows.first {
                return first
            }
        }
        return nil
    }
}
