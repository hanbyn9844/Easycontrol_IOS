import Foundation
import AVFoundation
import CoreMedia
import VideoToolbox

final class VideoDecoder: @unchecked Sendable {
    private let displayLayer: AVSampleBufferDisplayLayer
    private let useH265: Bool
    private var formatDescription: CMVideoFormatDescription?
    private let decodeQueue = DispatchQueue(label: "easycontrol.video.decode", qos: .userInteractive)

    private var sps: Data?
    private var pps: Data?
    private var vps: Data?

    init(useH265: Bool, displayLayer: AVSampleBufferDisplayLayer, csd0: Data, csd1: Data?) {
        self.useH265 = useH265
        self.displayLayer = displayLayer

        if csd0.count > 8 {
            parseParameterSets(from: csd0.subdata(in: 8..<csd0.count))
        }
        if let csd1, csd1.count > 8 {
            parseParameterSets(from: csd1.subdata(in: 8..<csd1.count))
        }
        rebuildFormatDescription()
    }

    func decode(frame: Data) {
        guard frame.count > 8 else { return }
        let payload = frame.subdata(in: 8..<frame.count)

        decodeQueue.async { [weak self] in
            guard let self else { return }
            let nalus = Self.splitAnnexBNALUs(payload)
            guard !nalus.isEmpty else { return }

            var videoNALUs: [Data] = []
            var paramsUpdated = false

            for nalu in nalus {
                guard let first = nalu.first else { continue }
                if self.useH265 {
                    let naluType = (first >> 1) & 0x3F
                    switch naluType {
                    case 32: self.vps = nalu; paramsUpdated = true
                    case 33: self.sps = nalu; paramsUpdated = true
                    case 34: self.pps = nalu; paramsUpdated = true
                    default: videoNALUs.append(nalu)
                    }
                } else {
                    let naluType = first & 0x1F
                    switch naluType {
                    case 7: self.sps = nalu; paramsUpdated = true
                    case 8: self.pps = nalu; paramsUpdated = true
                    default: videoNALUs.append(nalu)
                    }
                }
            }

            if paramsUpdated {
                self.rebuildFormatDescription()
            }
            guard !videoNALUs.isEmpty, let fmt = self.formatDescription else { return }
            self.enqueueNALUs(videoNALUs, formatDescription: fmt)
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
            }
        }
    }

    private func enqueueNALUs(_ nalus: [Data], formatDescription: CMVideoFormatDescription) {
        let totalLength = nalus.reduce(0) { $0 + 4 + $1.count }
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

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true) {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(
                dict,
                Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
            )
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.displayLayer.status == .failed {
                self.displayLayer.flush()
            }
            if self.displayLayer.isReadyForMoreMediaData {
                self.displayLayer.enqueue(sampleBuffer)
            } else {
                // Keep latency minimal: flush stale queued frames if backed up
                self.displayLayer.flush()
                self.displayLayer.enqueue(sampleBuffer)
            }
        }
    }

    func release() {
        decodeQueue.async { [weak self] in
            DispatchQueue.main.async {
                self?.displayLayer.flushAndRemoveImage()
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
