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
    private var decodedCount = 0

    private static let sampleRateTable: [Double] = [
        96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050,
        16000, 12000, 11025, 8000, 7350
    ]

    init(useOpus: Bool, csd0: Data) throws {
        var sampleRate: Double = 48000
        var channels: AVAudioChannelCount = 2

        if !useOpus && csd0.count >= 2 {
            let b0 = UInt16(csd0[0])
            let b1 = UInt16(csd0[1])
            let val = (b0 << 8) | b1
            let freqIdx = Int((val >> 7) & 0x0F)
            let chCfg = Int((val >> 3) & 0x0F)
            if freqIdx < Self.sampleRateTable.count {
                sampleRate = Self.sampleRateTable[freqIdx]
            }
            if chCfg >= 1 && chCfg <= 2 {
                channels = AVAudioChannelCount(chCfg)
            }
        }

        guard let pcmFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: channels, interleaved: false) else {
            throw SocketError.readFailed("Failed to create PCM audio format")
        }
        self.outputFormat = pcmFormat

        if !useOpus {
            var inDesc = AudioStreamBasicDescription(
                mSampleRate: sampleRate,
                mFormatID: kAudioFormatMPEG4AAC,
                mFormatFlags: UInt32(MPEG4ObjectID.AAC_LC.rawValue),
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
                    let esds = Self.buildESDS(audioSpecificConfig: csd0)
                    let cookieStatus = esds.withUnsafeBytes { ptr -> OSStatus in
                        guard let base = ptr.baseAddress else { return -1 }
                        return AudioConverterSetProperty(converter, kAudioConverterDecompressionMagicCookie, UInt32(esds.count), base)
                    }
                    AppLogger.log("AudioDec", "Init AAC rate=\(Int(sampleRate)) ch=\(channels) cookieStatus=\(cookieStatus)")
                }
            } else {
                AppLogger.log("AudioDec", "AudioConverterNew failed status=\(status)")
            }
        }

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP, .mixWithOthers])
        try? session.setPreferredSampleRate(sampleRate)
        try? session.setActive(true)

        engine.attach(playerNode)
        engine.connect(playerNode, to: engine.mainMixerNode, format: pcmFormat)
        engine.mainMixerNode.outputVolume = 1.0
        try engine.start()
        playerNode.play()
    }

    private static func buildESDS(audioSpecificConfig asc: Data) -> Data {
        // Standard MPEG-4 ESDS descriptor wrapping AudioSpecificConfig for CoreAudio AudioConverter
        let ascLen = UInt8(min(asc.count, 127))
        let decCfgLen = UInt8(13 + 2 + Int(ascLen))
        let esDescrLen = UInt8(3 + 2 + Int(decCfgLen) + 3)

        var out = Data()
        // ES_Descriptor tag=0x03
        out.append(contentsOf: [0x03, esDescrLen, 0x00, 0x01, 0x00])
        // DecoderConfigDescriptor tag=0x04, objectType=0x40 (AAC), streamType=0x15 (Audio)
        out.append(contentsOf: [0x04, decCfgLen, 0x40, 0x15, 0x00, 0x00, 0x00])
        // maxBitrate (0), avgBitrate (128000)
        out.append(contentsOf: [0x00, 0x01, 0xF4, 0x00, 0x00, 0x01, 0xF4, 0x00])
        // DecoderSpecificInfo tag=0x05
        out.append(contentsOf: [0x05, ascLen])
        out.append(asc.prefix(Int(ascLen)))
        // SLConfigDescriptor tag=0x06
        out.append(contentsOf: [0x06, 0x01, 0x02])
        return out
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

        let packetDesc = AudioStreamPacketDescription(
            mStartOffset: 0,
            mVariableFramesInPacket: 0,
            mDataByteSize: UInt32(frame.count)
        )

        final class InputBox {
            let rawPtr: UnsafeMutableRawPointer
            let byteCount: UInt32
            let channels: UInt32
            let packetDescPtr: UnsafeMutablePointer<AudioStreamPacketDescription>
            var consumed = false

            init(data: Data, channels: UInt32, packetDesc: AudioStreamPacketDescription) {
                self.rawPtr = UnsafeMutableRawPointer.allocate(byteCount: max(1, data.count), alignment: 1)
                data.copyBytes(to: rawPtr.assumingMemoryBound(to: UInt8.self), count: data.count)
                self.byteCount = UInt32(data.count)
                self.channels = channels
                self.packetDescPtr = .allocate(capacity: 1)
                self.packetDescPtr.initialize(to: packetDesc)
            }

            deinit {
                rawPtr.deallocate()
                packetDescPtr.deallocate()
            }
        }

        let box = InputBox(data: frame, channels: outputFormat.channelCount, packetDesc: packetDesc)
        let retainedBox = Unmanaged.passRetained(box)
        defer { retainedBox.release() }
        var ioOutputDataPacketSize: UInt32 = maxFrames

        let status = AudioConverterFillComplexBuffer(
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
                ioData.pointee.mNumberBuffers = 1
                ioData.pointee.mBuffers.mNumberChannels = box.channels
                ioData.pointee.mBuffers.mDataByteSize = box.byteCount
                ioData.pointee.mBuffers.mData = box.rawPtr
                outDataPacketDescription?.pointee = box.packetDescPtr
                return noErr
            },
            retainedBox.toOpaque(),
            &ioOutputDataPacketSize,
            pcmBuffer.mutableAudioBufferList,
            nil
        )

        decodedCount += 1
        if decodedCount <= 3 {
            AppLogger.log("AudioDec", "Decoded #\(decodedCount) inBytes=\(frame.count) outFrames=\(ioOutputDataPacketSize) status=\(status)")
        }

        if (status == noErr || status == -1), ioOutputDataPacketSize > 0, !isClosed, engine.isRunning {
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
