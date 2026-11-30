import Foundation
import AVFoundation
import AudioToolbox

final class AudioDecoder: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private var audioConverter: AudioConverterRef?
    private let outputFormat: AVAudioFormat
    private let decodeQueue = DispatchQueue(label: "easycontrol.audio.decode", qos: .userInteractive)
    private var isClosed = false

    init(useOpus: Bool, csd0: Data) throws {
        // Parse sample rate / channels from AudioSpecificConfig if available, default 48kHz stereo
        let sampleRate: Double = 48000
        let channels: AVAudioChannelCount = 2
        guard let pcmFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: channels, interleaved: false) else {
            throw SocketError.readFailed("Failed to create PCM audio format")
        }
        self.outputFormat = pcmFormat

        if !useOpus {
            var inDesc = AudioStreamBasicDescription(
                mSampleRate: sampleRate,
                mFormatID: kAudioFormatMPEG4AAC,
                mFormatFlags: 0,
                mBytesPerPacket: 0,
                mFramesPerPacket: 1024,
                mBytesPerFrame: 0,
                mChannelsPerFrame: channels,
                mBitsPerChannel: 0,
                mReserved: 0
            )
            var outDesc = pcmFormat.streamDescription.pointee
            var converter: AudioConverterRef?
            let status = AudioConverterNew(&inDesc, &outDesc, &converter)
            if status == noErr, let converter {
                self.audioConverter = converter
                if !csd0.isEmpty {
                    csd0.withUnsafeBytes { ptr in
                        if let base = ptr.baseAddress {
                            AudioConverterSetProperty(converter, kAudioConverterDecompressionMagicCookie, UInt32(csd0.count), base)
                        }
                    }
                }
            }
        }

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth, .mixWithOthers])
        try? session.setActive(true)

        engine.attach(playerNode)
        engine.connect(playerNode, to: engine.mainMixerNode, format: pcmFormat)
        engine.mainMixerNode.outputVolume = 1.0
        try engine.start()
        playerNode.play()
    }

    func decode(frame: Data) {
        guard !isClosed, !frame.isEmpty else { return }
        decodeQueue.async { [weak self] in
            guard let self, !self.isClosed, let converter = self.audioConverter else { return }
            self.decodeAAC(frame: frame, converter: converter)
        }
    }

    private func decodeAAC(frame: Data, converter: AudioConverterRef) {
        let maxFrames: AVAudioFrameCount = 1024
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: maxFrames) else { return }
        pcmBuffer.frameLength = maxFrames

        var packetDesc = AudioStreamPacketDescription(
            mStartOffset: 0,
            mVariableFramesInPacket: 0,
            mDataByteSize: UInt32(frame.count)
        )

        final class InputBox {
            var data: Data
            var packetDesc: AudioStreamPacketDescription
            var consumed = false
            init(data: Data, packetDesc: AudioStreamPacketDescription) {
                self.data = data
                self.packetDesc = packetDesc
            }
        }
        let box = InputBox(data: frame, packetDesc: packetDesc)
        var ioOutputDataPacketSize: UInt32 = maxFrames

        let status = withUnsafeMutablePointer(to: &box.packetDesc) { _ in
            AudioConverterFillComplexBuffer(
                converter,
                { _, ioNumberDataPackets, ioData, outDataPacketDescription, inUserData -> OSStatus in
                    guard let inUserData else { return -1 }
                    let box = Unmanaged<InputBox>.fromOpaque(inUserData).takeUnretainedValue()
                    if box.consumed {
                        ioNumberDataPackets.pointee = 0
                        return -1
                    }
                    box.consumed = true
                    ioNumberDataPackets.pointee = 1
                    box.data.withUnsafeBytes { rawBuf in
                        ioData.pointee.mNumberBuffers = 1
                        ioData.pointee.mBuffers.mNumberChannels = 2
                        ioData.pointee.mBuffers.mDataByteSize = UInt32(box.data.count)
                        ioData.pointee.mBuffers.mData = UnsafeMutableRawPointer(mutating: rawBuf.baseAddress)
                    }
                    outDataPacketDescription?.pointee = UnsafeMutablePointer(&box.packetDesc)
                    return noErr
                },
                Unmanaged.passUnretained(box).toOpaque(),
                &ioOutputDataPacketSize,
                pcmBuffer.mutableAudioBufferList,
                nil
            )
        }

        if status == noErr || status == -1, ioOutputDataPacketSize > 0 {
            pcmBuffer.frameLength = ioOutputDataPacketSize
            playerNode.scheduleBuffer(pcmBuffer, completionHandler: nil)
        }
    }

    func release() {
        isClosed = true
        decodeQueue.async { [weak self] in
            guard let self else { return }
            self.playerNode.stop()
            self.engine.stop()
            if let conv = self.audioConverter {
                AudioConverterDispose(conv)
                self.audioConverter = nil
            }
        }
    }
}
