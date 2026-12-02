import Foundation
import CoreHaptics
import AudioToolbox
import UIKit

@MainActor
final class HapticFeedback {
    static let shared = HapticFeedback()

    private var engine: CHHapticEngine?
    private var continuousPlayer: CHHapticAdvancedPatternPlayer?
    private var lastContinuousProgress: Float = -1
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

    func updateContinuous(progress: Float) {
        let clamped = min(1.0, max(0.0, progress))
        let intensity = 0.28 + 0.72 * clamped
        let sharpnessOffset = -0.22 + 0.67 * clamped

        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics,
              let eng = ensureEngine() else { return }

        if continuousPlayer == nil {
            do {
                try eng.start()
                let event = CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)
                    ],
                    relativeTime: 0,
                    duration: 12.0
                )
                let pattern = try CHHapticPattern(events: [event], parameters: [
                    CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: intensity, relativeTime: 0),
                    CHHapticDynamicParameter(parameterID: .hapticSharpnessControl, value: sharpnessOffset, relativeTime: 0)
                ])
                let player = try eng.makeAdvancedPlayer(with: pattern)
                player.completionHandler = { [weak self] _ in
                    Task { @MainActor in
                        if self?.continuousPlayer === player {
                            self?.continuousPlayer = nil
                            self?.lastContinuousProgress = -1
                        }
                    }
                }
                try player.start(atTime: CHHapticTimeImmediate)
                continuousPlayer = player
                lastContinuousProgress = clamped
                return
            } catch {
                AppLogger.log("Haptic", "CoreHaptics continuous start failed: \(error.localizedDescription)")
                return
            }
        }

        guard let player = continuousPlayer else { return }
        if lastContinuousProgress >= 0,
           abs(clamped - lastContinuousProgress) < 0.02,
           clamped > 0.01,
           clamped < 0.99 {
            return
        }
        lastContinuousProgress = clamped
        do {
            try player.sendParameters([
                CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: intensity, relativeTime: 0),
                CHHapticDynamicParameter(parameterID: .hapticSharpnessControl, value: sharpnessOffset, relativeTime: 0)
            ], atTime: CHHapticTimeImmediate)
        } catch {
            AppLogger.log("Haptic", "CoreHaptics continuous update failed: \(error.localizedDescription)")
            stopContinuous()
        }
    }

    func stopContinuous() {
        lastContinuousProgress = -1
        guard let player = continuousPlayer else { return }
        continuousPlayer = nil
        try? player.stop(atTime: CHHapticTimeImmediate)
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
                    self?.continuousPlayer = nil
                    self?.lastContinuousProgress = -1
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
