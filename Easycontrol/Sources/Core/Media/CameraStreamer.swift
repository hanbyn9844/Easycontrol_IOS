import Foundation
import AVFoundation
import VideoToolbox

final class CameraStreamer: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let device: Device
    private let stream: ClientStream
    let lensFacing: Int // 0 = BACK, 1 = FRONT

    private let captureSession = AVCaptureSession()
    private let captureQueue = DispatchQueue(label: "easycontrol.camera.capture", qos: .userInitiated)
    private let sendQueue = DispatchQueue(label: "easycontrol.camera.send", qos: .userInitiated)

    private var compressionSession: VTCompressionSession?
    private var configSent = false
    private var forceKeyFrame = false
    private var isStopped = false
    private var pendingFrames = 0
    private let pendingLock = NSLock()
    private var streamWidth: Int32 = 720
    private var streamHeight: Int32 = 1280

    init(device: Device, stream: ClientStream, lensFacing: Int) {
        self.device = device
        self.stream = stream
        self.lensFacing = lensFacing
        super.init()
    }

    func start() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                if granted { self?.configureAndStart() }
            }
            return
        }
        guard status == .authorized else { return }
        configureAndStart()
    }

    private func configureAndStart() {
        captureQueue.async { [weak self] in
            guard let self, !self.isStopped else { return }
            let position: AVCaptureDevice.Position = (self.lensFacing == 1) ? .front : .back
            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
                    ?? AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: camera) else { return }

            self.captureSession.beginConfiguration()
            self.captureSession.sessionPreset = .hd1280x720
            if self.captureSession.canAddInput(input) {
                self.captureSession.addInput(input)
            }

            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            ]
            output.setSampleBufferDelegate(self, queue: self.captureQueue)
            if self.captureSession.canAddOutput(output) {
                self.captureSession.addOutput(output)
            }
            if let conn = output.connection(with: .video) {
                if conn.isVideoRotationAngleSupported(90) {
                    conn.videoRotationAngle = 90
                }
                if self.lensFacing == 1 && conn.isVideoMirroringSupported {
                    conn.isVideoMirrored = true
                }
            }
            self.captureSession.commitConfiguration()

            let fps: Int32 = self.device.fluentMode ? 30 : 30
            if (try? camera.lockForConfiguration()) != nil {
                camera.activeVideoMinFrameDuration = CMTime(value: 1, timescale: fps)
                camera.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: fps)
                camera.unlockForConfiguration()
            }

            self.setupEncoder(width: 720, height: 1280, fps: fps)
            self.captureSession.startRunning()
        }
    }

    private func setupEncoder(width: Int32, height: Int32, fps: Int32) {
        self.streamWidth = width
        self.streamHeight = height
        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: width,
            height: height,
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: { outputCallbackRefCon, _, status, _, sampleBuffer in
                guard status == noErr, let ref = outputCallbackRefCon, let sampleBuffer else { return }
                let streamer = Unmanaged<CameraStreamer>.fromOpaque(ref).takeUnretainedValue()
                streamer.handleEncodedSample(sampleBuffer)
            },
            refcon: Unmanaged.passUnretained(self).toOpaque(),
            compressionSessionOut: &session
        )
        guard status == noErr, let session else { return }

        let bitrate = device.fluentMode ? 2_000_000 : 4_000_000
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_Baseline_AutoLevel)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bitrate))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: fps))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: fps * 2))
        VTCompressionSessionPrepareToEncodeFrames(session)
        self.compressionSession = session
    }

    func requestSyncFrame() {
        captureQueue.async { [weak self] in
            self?.forceKeyFrame = true
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !isStopped, let session = compressionSession,
              let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        var frameProps: [String: Any]? = nil
        if forceKeyFrame {
            forceKeyFrame = false
            frameProps = [kVTEncodeFrameOptionKey_ForceKeyFrame as String: true]
        }
        VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: imageBuffer,
            presentationTimeStamp: pts,
            duration: .invalid,
            frameProperties: frameProps as CFDictionary?,
            sourceFrameRefcon: nil,
            infoFlagsOut: nil
        )
    }

    private func handleEncodedSample(_ sampleBuffer: CMSampleBuffer) {
        guard !isStopped else { return }

        if !configSent, let fmt = CMSampleBufferGetFormatDescription(sampleBuffer) {
            var spsPtr: UnsafePointer<UInt8>?
            var spsSize = 0
            var ppsPtr: UnsafePointer<UInt8>?
            var ppsSize = 0
            if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: 0, parameterSetPointerOut: &spsPtr, parameterSetSizeOut: &spsSize, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr,
               CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: 1, parameterSetPointerOut: &ppsPtr, parameterSetSizeOut: &ppsSize, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr,
               let spsPtr, let ppsPtr {
                var spsData = Data([0, 0, 0, 1])
                spsData.append(spsPtr, count: spsSize)
                var ppsData = Data([0, 0, 0, 1])
                ppsData.append(ppsPtr, count: ppsSize)
                configSent = true
                let startPkt = ControlPacket.reverseVideoStart(
                    width: streamWidth,
                    height: streamHeight,
                    rotation: 0,
                    sps: spsData,
                    pps: ppsData
                )
                enqueuePacket(startPkt)
            }
        }

        guard configSent, let dataBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var totalLength = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(dataBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &totalLength, dataPointerOut: &dataPointer) == noErr,
              let dataPointer else { return }

        var annexB = Data(capacity: totalLength + 16)
        var offset = 0
        let startCode = Data([0, 0, 0, 1])
        while offset + 4 <= totalLength {
            var naluLenBE: UInt32 = 0
            memcpy(&naluLenBE, dataPointer.advanced(by: offset), 4)
            let naluLen = Int(UInt32(bigEndian: naluLenBE))
            offset += 4
            guard naluLen > 0, offset + naluLen <= totalLength else { break }
            annexB.append(startCode)
            annexB.append(Data(bytes: dataPointer.advanced(by: offset), count: naluLen))
            offset += naluLen
        }

        guard !annexB.isEmpty else { return }
        let ptsUs = Int64(CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds * 1_000_000)
        let pkt = ControlPacket.reverseVideoFrame(pts: ptsUs, payload: annexB)
        enqueuePacket(pkt)
    }

    private func enqueuePacket(_ pkt: Data) {
        pendingLock.lock()
        if pendingFrames >= 3 {
            pendingLock.unlock()
            forceKeyFrame = true
            return
        }
        pendingFrames += 1
        pendingLock.unlock()

        sendQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.pendingLock.lock()
                self.pendingFrames -= 1
                self.pendingLock.unlock()
            }
            guard !self.isStopped else { return }
            try? self.stream.writeToMain(pkt)
        }
    }

    func stop() {
        isStopped = true
        captureQueue.async { [weak self] in
            guard let self else { return }
            self.captureSession.stopRunning()
            if let session = self.compressionSession {
                VTCompressionSessionInvalidate(session)
                self.compressionSession = nil
            }
            if self.configSent {
                try? self.stream.writeToMain(ControlPacket.reverseVideoStop())
            }
        }
    }
}
