import Foundation
import AVFoundation
import CoreMedia
import VideoToolbox

final class VideoDecoder: @unchecked Sendable {
    private(set) var displayLayer: AVSampleBufferDisplayLayer
    private let useH265: Bool
    private var formatDescription: CMVideoFormatDescription?
    private let decodeQueue = DispatchQueue(label: "easycontrol.video.decode", qos: .userInteractive)

    private var sps: Data?
    private var pps: Data?
    private var vps: Data?
    private var lastKeyFrameNALUs: [Data]?
    private var gopBuffer: [(nalus: [Data], formatDescription: CMVideoFormatDescription, isKeyFrame: Bool)] = []
    private var hasDisplayedAnyFrame = false
    private var onFirstFrame: (@Sendable () -> Void)?
    private let queueLock = NSLock()
    private var pendingFrames = 0
    private var decodedCount = 0

    init(useH265: Bool, displayLayer: AVSampleBufferDisplayLayer, csd0: Data, csd1: Data?, onFirstFrame: (@Sendable () -> Void)? = nil) {
        self.useH265 = useH265
        self.displayLayer = displayLayer
        self.onFirstFrame = onFirstFrame

        if csd0.count > 8 {
            parseParameterSets(from: csd0.subdata(in: 8..<csd0.count))
        }
        if let csd1, csd1.count > 8 {
            parseParameterSets(from: csd1.subdata(in: 8..<csd1.count))
        }
        rebuildFormatDescription()
        // If csd0 also carried a video NALU (e.g. inline IDR), decode it immediately
        if csd0.count > 8 {
            let nalus = Self.splitAnnexBNALUs(csd0.subdata(in: 8..<csd0.count))
            let hasSlice = nalus.contains { nalu in
                guard let f = nalu.first else { return false }
                if useH265 { let t = (f >> 1) & 0x3F; return t < 32 }
                else { let t = f & 0x1F; return t != 7 && t != 8 }
            }
            if hasSlice {
                decode(frame: csd0)
            }
        }
    }

    func decode(frame: Data) {
        guard frame.count > 8 else { return }
        let payload = frame.subdata(in: 8..<frame.count)

        queueLock.lock()
        pendingFrames += 1
        let backlog = pendingFrames
        queueLock.unlock()

        decodeQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.queueLock.lock()
                self.pendingFrames -= 1
                self.queueLock.unlock()
            }
            let nalus = Self.splitAnnexBNALUs(payload)
            guard !nalus.isEmpty else { return }

            var videoNALUs: [Data] = []
            var paramsUpdated = false
            var isKeyFrame = false

            for nalu in nalus {
                guard let first = nalu.first else { continue }
                if self.useH265 {
                    let naluType = (first >> 1) & 0x3F
                    switch naluType {
                    case 32: self.vps = nalu; paramsUpdated = true
                    case 33: self.sps = nalu; paramsUpdated = true
                    case 34: self.pps = nalu; paramsUpdated = true
                    default:
                        if naluType >= 16 && naluType <= 21 { isKeyFrame = true }
                        videoNALUs.append(nalu)
                    }
                } else {
                    let naluType = first & 0x1F
                    switch naluType {
                    case 7: self.sps = nalu; paramsUpdated = true
                    case 8: self.pps = nalu; paramsUpdated = true
                    default:
                        if naluType == 5 { isKeyFrame = true }
                        videoNALUs.append(nalu)
                    }
                }
            }

            if paramsUpdated {
                self.rebuildFormatDescription()
            }
            // Drop excess non-keyframe backlog only if heavily congested, keeping latency near zero
            if backlog > 6 && !isKeyFrame && !paramsUpdated {
                return
            }
            guard !videoNALUs.isEmpty, let fmt = self.formatDescription else { return }
            if isKeyFrame || self.lastKeyFrameNALUs == nil {
                self.lastKeyFrameNALUs = videoNALUs
                self.gopBuffer = [(videoNALUs, fmt, isKeyFrame)]
            } else if self.gopBuffer.isEmpty {
                self.gopBuffer = [(videoNALUs, fmt, false)]
            } else if self.gopBuffer.count < 900 {
                self.gopBuffer.append((videoNALUs, fmt, false))
            }
            if self.decodedCount < 10 || isKeyFrame {
                AppLogger.log("VideoDec", "Will enqueue #\(self.decodedCount + 1) nalus=\(videoNALUs.count) key=\(isKeyFrame)")
            }
            self.enqueueNALUs(videoNALUs, formatDescription: fmt, isKeyFrame: isKeyFrame)
        }
    }

    func attachDisplayLayer(_ newLayer: AVSampleBufferDisplayLayer) {
        decodeQueue.async { [weak self] in
            guard let self else { return }
            let snapshot = self.gopBuffer
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.displayLayer = newLayer
                newLayer.sampleBufferRenderer.flush(removingDisplayedImage: false)
                AppLogger.log("VideoDec", "Switched displayLayer gopFrames=\(snapshot.count)")
            }
            guard !snapshot.isEmpty else { return }
            for (idx, item) in snapshot.enumerated() {
                self.enqueueNALUs(item.nalus, formatDescription: item.formatDescription, isKeyFrame: item.isKeyFrame, forceFlushFirst: idx == 0)
            }
        }
    }

    func replayLastKeyFrame() {
        decodeQueue.async { [weak self] in
            guard let self else { return }
            let snapshot = self.gopBuffer
            if !snapshot.isEmpty {
                for (idx, item) in snapshot.enumerated() {
                    self.enqueueNALUs(item.nalus, formatDescription: item.formatDescription, isKeyFrame: item.isKeyFrame, forceFlushFirst: idx == 0)
                }
            } else if let fmt = self.formatDescription, let nalus = self.lastKeyFrameNALUs {
                self.enqueueNALUs(nalus, formatDescription: fmt, isKeyFrame: true, forceFlushFirst: true)
            }
        }
    }

    private func parseParameterSets(from data: Data) {
        for nalu in Self.splitAnnexBNALUs(data) {
            guard let first = nalu.first else { continue }
            if useH265 {
                let type = (first >> 1) & 0x3F
                if type == 32 { vps = nalu }
                else if type == 33 { sps = nalu }
                else if type == 34 { pps = nalu }
            } else {
                let type = first & 0x1F
                if type == 7 { sps = nalu }
                else if type == 8 { pps = nalu }
            }
        }
    }

    private func rebuildFormatDescription() {
        var newDesc: CMVideoFormatDescription?
        if useH265 {
            guard let vps, let sps, let pps else { return }
            let paramSets = [vps, sps, pps]
            let status: OSStatus = vps.withUnsafeBytes { vBuf in
                sps.withUnsafeBytes { sBuf in
                    pps.withUnsafeBytes { pBuf in
                        guard let vPtr = vBuf.baseAddress?.assumingMemoryBound(to: UInt8.self),
                              let sPtr = sBuf.baseAddress?.assumingMemoryBound(to: UInt8.self),
                              let pPtr = pBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                            return -1
                        }
                        var ptrs: [UnsafePointer<UInt8>] = [vPtr, sPtr, pPtr]
                        var sizes: [Int] = [paramSets[0].count, paramSets[1].count, paramSets[2].count]
                        return CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                            allocator: kCFAllocatorDefault,
                            parameterSetCount: 3,
                            parameterSetPointers: &ptrs,
                            parameterSetSizes: &sizes,
                            nalUnitHeaderLength: 4,
                            extensions: nil,
                            formatDescriptionOut: &newDesc
                        )
                    }
                }
            }
            if status == noErr, let newDesc {
                self.formatDescription = newDesc
                AppLogger.log("VideoDec", "HEVC FormatDescription OK")
            } else {
                AppLogger.log("VideoDec", "HEVC FormatDescription failed status=\(status)")
            }
        } else {
            guard let sps, let pps else { return }
            let status: OSStatus = sps.withUnsafeBytes { sBuf in
                pps.withUnsafeBytes { pBuf in
                    guard let sPtr = sBuf.baseAddress?.assumingMemoryBound(to: UInt8.self),
                          let pPtr = pBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                        return -1
                    }
                    var ptrs: [UnsafePointer<UInt8>] = [sPtr, pPtr]
                    var sizes: [Int] = [sps.count, pps.count]
                    return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                        allocator: kCFAllocatorDefault,
                        parameterSetCount: 2,
                        parameterSetPointers: &ptrs,
                        parameterSetSizes: &sizes,
                        nalUnitHeaderLength: 4,
                        formatDescriptionOut: &newDesc
                    )
                }
            }
            if status == noErr, let newDesc {
                self.formatDescription = newDesc
                AppLogger.log("VideoDec", "H264 FormatDescription OK")
            } else {
                AppLogger.log("VideoDec", "H264 FormatDescription failed status=\(status)")
            }
        }
    }

    private func enqueueNALUs(_ nalus: [Data], formatDescription: CMVideoFormatDescription, isKeyFrame: Bool, forceFlushFirst: Bool = false) {
        let totalLength = nalus.reduce(0) { $0 + 4 + $1.count }
        guard totalLength > 4 else { return }
        var avccData = Data(capacity: totalLength)
        for nalu in nalus {
            var lenBE = UInt32(nalu.count).bigEndian
            withUnsafeBytes(of: &lenBE) { avccData.append(contentsOf: $0) }
            avccData.append(nalu)
        }

        var blockBuffer: CMBlockBuffer?
        let blockStatus = avccData.withUnsafeMutableBytes { rawBuf -> OSStatus in
            guard let base = rawBuf.baseAddress else { return -1 }
            return CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: nil,
                blockLength: totalLength,
                blockAllocator: kCFAllocatorDefault,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: totalLength,
                flags: 0,
                blockBufferOut: &blockBuffer
            ).also { status in
                if status == noErr, let blockBuffer {
                    CMBlockBufferReplaceDataBytes(with: base, blockBuffer: blockBuffer, offsetIntoDestination: 0, dataLength: totalLength)
                }
            }
        }
        guard blockStatus == noErr, let blockBuffer else { return }

        var sampleBuffer: CMSampleBuffer?
        var sampleSize = totalLength
        let sampleStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 0,
            sampleTimingArray: nil,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard sampleStatus == noErr, let sampleBuffer else { return }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0,
           let rawPtr = CFArrayGetValueAtIndex(attachments, 0) {
            let dict = unsafeBitCast(rawPtr, to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
            if !isKeyFrame {
                CFDictionarySetValue(
                    dict,
                    Unmanaged.passUnretained(kCMSampleAttachmentKey_DependsOnOthers).toOpaque(),
                    Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
                )
            }
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let renderer = self.displayLayer.sampleBufferRenderer
            if forceFlushFirst || renderer.status == .failed {
                renderer.flush()
            }
            renderer.enqueue(sampleBuffer)
            self.decodedCount += 1
            if renderer.status == .failed {
                AppLogger.log("VideoDec", "Renderer failed status=\(renderer.status.rawValue) err=\(renderer.error?.localizedDescription ?? "none")")
                renderer.flush()
                if isKeyFrame {
                    renderer.enqueue(sampleBuffer)
                }
            } else {
                if self.decodedCount <= 10 {
                    AppLogger.log("VideoDec", "Enqueued frame #\(self.decodedCount) key=\(isKeyFrame) len=\(totalLength)")
                }
                if !self.hasDisplayedAnyFrame {
                    self.hasDisplayedAnyFrame = true
                    self.onFirstFrame?()
                    self.onFirstFrame = nil
                }
            }
        }
    }

    func release() {
        decodeQueue.async { [weak self] in
            self?.gopBuffer.removeAll()
            self?.lastKeyFrameNALUs = nil
            DispatchQueue.main.async {
                self?.displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true)
            }
        }
    }

    static func splitAnnexBNALUs(_ data: Data) -> [Data] {
        var nalus: [Data] = []
        let bytes = [UInt8](data)
        let count = bytes.count
        var i = 0
        var naluStart = -1

        while i < count {
            if i + 3 < count && bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 0 && bytes[i + 3] == 1 {
                if naluStart >= 0 && i > naluStart {
                    nalus.append(Data(bytes[naluStart..<i]))
                }
                i += 4
                naluStart = i
                continue
            } else if i + 2 < count && bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 1 {
                if naluStart >= 0 && i > naluStart {
                    nalus.append(Data(bytes[naluStart..<i]))
                }
                i += 3
                naluStart = i
                continue
            }
            i += 1
        }
        if naluStart >= 0 && naluStart < count {
            nalus.append(Data(bytes[naluStart..<count]))
        }
        return nalus
    }
}

private extension OSStatus {
    func also(_ body: (OSStatus) -> Void) -> OSStatus {
        body(self)
        return self
    }
}
