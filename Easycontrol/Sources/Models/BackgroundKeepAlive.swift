import Foundation
import AVFoundation
import UIKit

@MainActor
final class BackgroundKeepAlive {
    static let shared = BackgroundKeepAlive()

    private var player: AVAudioPlayer?
    private var bgTaskId: UIBackgroundTaskIdentifier = .invalid
    private var stopWorkItem: DispatchWorkItem?
    private var didStartObservers = false

    private init() {}

    func startMonitoring() {
        guard !didStartObservers else { return }
        didStartObservers = true

        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleEnterBackground()
            }
        }

        NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleEnterForeground()
            }
        }
    }

    func stopIfIdle() {
        if SessionManager.shared.sessions.isEmpty {
            stop()
        }
    }

    private func handleEnterBackground() {
        let durationSec = AppSettings.shared.backgroundKeepAlive.seconds
        let activeSessions = SessionManager.shared.sessions
        guard durationSec > 0, !activeSessions.isEmpty else { return }

        stop()

        bgTaskId = UIApplication.shared.beginBackgroundTask(withName: "EasycontrolKeepAlive") { [weak self] in
            Task { @MainActor in
                self?.endBackgroundTaskOnly()
            }
        }

        startSilentAudio()

        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                AppLogger.log("KeepAlive", "Background grace period (\(durationSec)s) expired; suspending")
                self?.stop()
            }
        }
        stopWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(durationSec), execute: work)
        AppLogger.log("KeepAlive", "Background keep-alive started (\(durationSec)s, sessions=\(activeSessions.count))")
    }

    private func handleEnterForeground() {
        stop()
        for session in SessionManager.shared.sessions where session.isConnected {
            session.refreshRendererAfterForeground()
        }
    }

    func stop() {
        stopWorkItem?.cancel()
        stopWorkItem = nil

        if let player {
            player.stop()
            self.player = nil
        }

        endBackgroundTaskOnly()
    }

    private func endBackgroundTaskOnly() {
        if bgTaskId != .invalid {
            let id = bgTaskId
            bgTaskId = .invalid
            UIApplication.shared.endBackgroundTask(id)
        }
    }

    private func startSilentAudio() {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord {
            try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        }
        try? session.setActive(true)

        do {
            let audioPlayer = try AVAudioPlayer(data: Self.silentWavData)
            audioPlayer.numberOfLoops = -1
            audioPlayer.volume = 0.0
            audioPlayer.prepareToPlay()
            audioPlayer.play()
            self.player = audioPlayer
        } catch {
            AppLogger.log("KeepAlive", "Silent audio keep-alive failed: \(error.localizedDescription)")
        }
    }

    private static let silentWavData: Data = {
        let sampleRate: UInt32 = 8000
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let dataSize: UInt32 = sampleRate * UInt32(numChannels) * UInt32(bitsPerSample / 8) // 1s silence
        let chunkSize: UInt32 = 36 + dataSize
        let byteRate: UInt32 = sampleRate * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign: UInt16 = numChannels * (bitsPerSample / 8)

        var wav = Data(capacity: Int(44 + dataSize))
        func appendLE32(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { wav.append(contentsOf: $0) }
        }
        func appendLE16(_ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { wav.append(contentsOf: $0) }
        }
        wav.append(contentsOf: "RIFF".utf8)
        appendLE32(chunkSize)
        wav.append(contentsOf: "WAVE".utf8)
        wav.append(contentsOf: "fmt ".utf8)
        appendLE32(16)
        appendLE16(1)
        appendLE16(numChannels)
        appendLE32(sampleRate)
        appendLE32(byteRate)
        appendLE16(blockAlign)
        appendLE16(bitsPerSample)
        wav.append(contentsOf: "data".utf8)
        appendLE32(dataSize)
        wav.append(Data(count: Int(dataSize)))
        return wav
    }()
}
