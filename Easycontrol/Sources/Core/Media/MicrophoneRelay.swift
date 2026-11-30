import Foundation
import AVFoundation

final class MicrophoneRelay: @unchecked Sendable {
    private static let sampleRate: Double = 48_000
    private static let frameSamples = 960 // 20ms at 48kHz
    private static let frameBytes = frameSamples * 2

    private let stream: ClientStream
    private let gain: Float
    private let engine = AVAudioEngine()
    private let sendQueue = DispatchQueue(label: "easycontrol.mic.send", qos: .userInteractive)
    private var pcmAccumulator = Data()
    private var isStopped = false

    init(stream: ClientStream, gainDb: Int) {
        self.stream = stream
        let clamped = max(-12, min(12, gainDb))
        self.gain = powf(10.0, Float(clamped) / 20.0)
    }

    func start() {
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted:
            configureAndStart()
        case .undetermined:
            session.requestRecordPermission { [weak self] granted in
                if granted { self?.configureAndStart() }
            }
        default:
            break
        }
    }

    private func configureAndStart() {
        guard !isStopped else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP, .mixWithOthers])
        try? session.setActive(true)

        let inputNode = engine.inputNode
        let hwFormat = inputNode.inputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0,
              let targetFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Self.sampleRate, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: hwFormat, to: targetFormat) else { return }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: hwFormat) { [weak self] buffer, _ in
            guard let self, !self.isStopped else { return }
            let ratio = Self.sampleRate / hwFormat.sampleRate
            let outCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
            guard let outBuf = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else { return }

            var consumed = false
            var error: NSError?
            converter.convert(to: outBuf, error: &error) { _, outStatus in
                if consumed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                consumed = true
                outStatus.pointee = .haveData
                return buffer
            }

            guard error == nil, outBuf.frameLength > 0,
                  let int16Ptr = outBuf.int16ChannelData?[0] else { return }

            let sampleCount = Int(outBuf.frameLength)
            if self.gain != 1.0 {
                for i in 0..<sampleCount {
                    let scaled = Float(int16Ptr[i]) * self.gain
                    int16Ptr[i] = Int16(max(Float(Int16.min), min(Float(Int16.max), scaled)))
                }
            }

            let chunk = Data(bytes: int16Ptr, count: sampleCount * 2)
            self.sendQueue.async { [weak self] in
                guard let self, !self.isStopped else { return }
                self.pcmAccumulator.append(chunk)
                while self.pcmAccumulator.count >= Self.frameBytes {
                    let frame = self.pcmAccumulator.prefix(Self.frameBytes)
                    self.pcmAccumulator.removeFirst(Self.frameBytes)
                    try? self.stream.writeMicrophoneFrame(Data(frame))
                }
            }
        }

        try? engine.start()
    }

    func stop() {
        isStopped = true
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        sendQueue.async { [weak self] in
            try? self?.stream.writeMicrophoneFrame(Data())
        }
    }
}
