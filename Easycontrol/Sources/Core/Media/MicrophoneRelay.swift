import Foundation
import AVFoundation

final class MicrophoneRelay: @unchecked Sendable {
    private static let targetSampleRate: Double = 48_000
    private static let frameSamples = 960 // 20ms at 48kHz mono
    private static let frameBytes = frameSamples * 2

    private let stream: ClientStream
    private let gain: Float
    private let engine = AVAudioEngine()
    private let sendQueue = DispatchQueue(label: "easycontrol.mic.send", qos: .userInteractive)
    private var pcmAccumulator = Data()
    private var isStopped = false
    private var framesSentCount = 0

    init(stream: ClientStream, gainDb: Int) {
        self.stream = stream
        let clamped = max(-12, min(12, gainDb))
        self.gain = powf(10.0, Float(clamped) / 20.0)
    }

    func start() {
        let perm = AVAudioApplication.shared.recordPermission
        AppLogger.log("Mic", "start() permission=\(perm.rawValue)")
        switch perm {
        case .granted:
            configureAndStart()
        case .undetermined:
            AVAudioApplication.requestRecordPermission { [weak self] granted in
                AppLogger.log("Mic", "requestRecordPermission granted=\(granted)")
                if granted { self?.configureAndStart() }
            }
        default:
            AppLogger.log("Mic", "Microphone permission denied")
        }
    }

    private func configureAndStart() {
        guard !isStopped else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP, .mixWithOthers])
            try session.setPreferredSampleRate(Self.targetSampleRate)
            try session.setPreferredIOBufferDuration(0.02)
            try session.setActive(true)
        } catch {
            AppLogger.log("Mic", "AVAudioSession setup error: \(error.localizedDescription)")
        }

        let inputNode = engine.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
        let hwRate = hwFormat.sampleRate
        let hwChannels = Int(hwFormat.channelCount)
        AppLogger.log("Mic", "Hardware format rate=\(hwRate) ch=\(hwChannels)")

        guard hwRate > 0, hwChannels > 0 else {
            AppLogger.log("Mic", "Invalid hardware input format")
            return
        }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let self, !self.isStopped else { return }
            let inCount = Int(buffer.frameLength)
            guard inCount > 0, let floatData = buffer.floatChannelData else { return }
            let srcSamples = floatData[0]
            let srcRate = buffer.format.sampleRate

            let outCount: Int
            var pcmBytes: Data
            if abs(srcRate - Self.targetSampleRate) < 1.0 {
                outCount = inCount
                pcmBytes = Data(count: outCount * 2)
                pcmBytes.withUnsafeMutableBytes { rawOut in
                    guard let outPtr = rawOut.bindMemory(to: Int16.self).baseAddress else { return }
                    for i in 0..<outCount {
                        let s = srcSamples[i] * self.gain * 32767.0
                        outPtr[i] = Int16(max(-32768.0, min(32767.0, s)))
                    }
                }
            } else {
                let ratio = Self.targetSampleRate / srcRate
                outCount = max(1, Int(Double(inCount) * ratio))
                pcmBytes = Data(count: outCount * 2)
                pcmBytes.withUnsafeMutableBytes { rawOut in
                    guard let outPtr = rawOut.bindMemory(to: Int16.self).baseAddress else { return }
                    for i in 0..<outCount {
                        let pos = Double(i) / ratio
                        let idx0 = min(inCount - 1, Int(pos))
                        let idx1 = min(inCount - 1, idx0 + 1)
                        let frac = Float(pos - Double(idx0))
                        let sample = srcSamples[idx0] * (1.0 - frac) + srcSamples[idx1] * frac
                        let s = sample * self.gain * 32767.0
                        outPtr[i] = Int16(max(-32768.0, min(32767.0, s)))
                    }
                }
            }

            self.sendQueue.async { [weak self] in
                guard let self, !self.isStopped else { return }
                self.pcmAccumulator.append(pcmBytes)
                while self.pcmAccumulator.count >= Self.frameBytes {
                    let frame = self.pcmAccumulator.prefix(Self.frameBytes)
                    self.pcmAccumulator.removeFirst(Self.frameBytes)
                    do {
                        try self.stream.writeMicrophoneFrame(Data(frame))
                        self.framesSentCount += 1
                        if self.framesSentCount == 1 || self.framesSentCount == 50 {
                            AppLogger.log("Mic", "Sent \(self.framesSentCount) PCM frames")
                        }
                    } catch {
                        AppLogger.log("Mic", "writeMicrophoneFrame error: \(error.localizedDescription)")
                        break
                    }
                }
            }
        }

        do {
            engine.prepare()
            try engine.start()
            AppLogger.log("Mic", "AVAudioEngine started successfully")
        } catch {
            AppLogger.log("Mic", "AVAudioEngine start error: \(error.localizedDescription)")
        }
    }

    func stop() {
        isStopped = true
        sendQueue.async { [weak self] in
            guard let self else { return }
            self.engine.inputNode.removeTap(onBus: 0)
            self.engine.stop()
            try? self.stream.writeMicrophoneFrame(Data())
        }
    }
}
