import Foundation
import AVFoundation
import VideoToolbox
import UIKit

final class CameraStreamer: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let device: Device
    private let stream: ClientStream
    let lensFacing: Int // 0 = BACK, 1 = FRONT

    private let captureSession = AVCaptureSession()
    private let captureQueue = DispatchQueue(label: "easycontrol.camera.capture", qos: .userInitiated)
    private let sendQueue = DispatchQueue(label: "easycontrol.camera.send", qos: .userInitiated)

    private var captureDevice: AVCaptureDevice?
    private var videoOutput: AVCaptureVideoDataOutput?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private var wbObservation: NSKeyValueObservation?
    private var aeObservation: NSKeyValueObservation?
    private var lock3AWorkItem: DispatchWorkItem?
    private var locked3A = false
    private var savedBrightness: CGFloat?

    private var compressionSession: VTCompressionSession?
    private var configSent = false
    private var forceKeyFrame = false
    private var needIdr = false
    private var lastSyncReqTime: TimeInterval = 0
    private var isStopped = false

    private var pendingFrames = 0
    private var droppedFrames: Int64 = 0
    private var sentFrames: Int64 = 0
    private var encodedFrames: Int64 = 0
    private var lastWindowDropped: Int64 = 0
    private var lastWindowSent: Int64 = 0
    private var cleanWindows = 0
    private var windowStartTime: TimeInterval = 0
    private let stateLock = NSLock()
    private var sessionObservers: [NSObjectProtocol] = []

    private let bitrateSteps: [Int]
    private var bitrateIndex: Int
    private var streamWidth: Int32 = 0
    private var streamHeight: Int32 = 0
    private var currentFps: Int32 = 30
    private let quality: CameraRelayQuality

    init(device: Device, stream: ClientStream, lensFacing: Int) {
        self.device = device
        self.stream = stream
        self.lensFacing = lensFacing
        self.quality = device.cameraRelayQuality
        switch device.cameraRelayQuality {
        case .hd:
            self.bitrateSteps = device.fluentMode
                ? [1_500_000, 2_500_000, 4_000_000, 6_000_000]
                : [2_500_000, 4_000_000, 6_000_000, 10_000_000]
            self.bitrateIndex = 2
        case .balanced:
            self.bitrateSteps = device.fluentMode
                ? [1_000_000, 1_500_000, 2_500_000, 3_500_000]
                : [1_500_000, 2_500_000, 4_000_000, 6_000_000]
            self.bitrateIndex = 2
        case .lowLatency:
            self.bitrateSteps = device.fluentMode
                ? [350_000, 600_000, 850_000, 1_200_000]
                : [450_000, 750_000, 1_050_000, 1_500_000]
            self.bitrateIndex = device.fluentMode ? 1 : 2
        }
        super.init()
    }

    func start() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        AppLogger.log("Camera", "start() authStatus=\(status.rawValue) facing=\(lensFacing) quality=\(quality.rawValue)")
        if status == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                AppLogger.log("Camera", "requestAccess granted=\(granted)")
                if granted { self?.configureAndStart() }
            }
            return
        }
        guard status == .authorized else {
            AppLogger.log("Camera", "ERROR: video permission not authorized (status=\(status.rawValue))")
            return
        }
        configureAndStart()
    }

    private func pickCaptureDevice(position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        let deviceTypes: [AVCaptureDevice.DeviceType]
        if position == .front {
            deviceTypes = [.builtInWideAngleCamera, .builtInTrueDepthCamera]
        } else if quality == .hd || quality == .balanced {
            // Virtual multi-cameras auto-switch to ultra-wide macro when holding QR codes close
            deviceTypes = [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
        } else {
            deviceTypes = [.builtInWideAngleCamera]
        }
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: deviceTypes,
            mediaType: .video,
            position: position
        )
        for type in deviceTypes {
            if let match = discovery.devices.first(where: { $0.deviceType == type }) {
                return match
            }
        }
        return discovery.devices.first ?? AVCaptureDevice.default(for: .video)
    }

    private func boostScreenBrightnessIfFront() {
        guard quality == .lowLatency, lensFacing == 1 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isStopped,
                  let screen = UIApplication.shared.connectedScenes
                    .compactMap({ $0 as? UIWindowScene })
                    .first?.screen else { return }
            if screen.brightness < 0.95 {
                self.savedBrightness = screen.brightness
                screen.brightness = 1.0
                AppLogger.log("Camera", "Boosted screen brightness for liveness flash")
            }
        }
    }

    private func restoreScreenBrightness() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let prev = self.savedBrightness else { return }
            self.savedBrightness = nil
            if let screen = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first?.screen {
                screen.brightness = prev
            }
        }
    }

    private func configureAndStart() {
        boostScreenBrightnessIfFront()
        captureQueue.async { [weak self] in
            guard let self, !self.isStopped else { return }
            let position: AVCaptureDevice.Position = (self.lensFacing == 1) ? .front : .back
            guard let camera = self.pickCaptureDevice(position: position) else {
                AppLogger.log("Camera", "ERROR: pickCaptureDevice returned nil for position=\(position.rawValue)")
                return
            }
            let input: AVCaptureDeviceInput
            do {
                input = try AVCaptureDeviceInput(device: camera)
            } catch {
                AppLogger.log("Camera", "ERROR: AVCaptureDeviceInput failed: \(error.localizedDescription)")
                return
            }

            self.captureDevice = camera
            let coordinator = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: nil)
            self.rotationCoordinator = coordinator

            self.captureSession.beginConfiguration()
            var addedInput = false
            if self.captureSession.canAddInput(input) {
                self.captureSession.addInput(input)
                addedInput = true
            }
            var presetLabel = "default"
            switch self.quality {
            case .lowLatency:
                if self.captureSession.canSetSessionPreset(.vga640x480) {
                    self.captureSession.sessionPreset = .vga640x480
                    presetLabel = "vga640x480"
                }
            case .balanced:
                if self.captureSession.canSetSessionPreset(.hd1280x720) {
                    self.captureSession.sessionPreset = .hd1280x720
                    presetLabel = "hd1280x720"
                } else if self.captureSession.canSetSessionPreset(.vga640x480) {
                    self.captureSession.sessionPreset = .vga640x480
                    presetLabel = "vga640x480"
                }
            case .hd:
                if self.captureSession.canSetSessionPreset(.hd1920x1080) {
                    self.captureSession.sessionPreset = .hd1920x1080
                    presetLabel = "hd1920x1080"
                } else if self.captureSession.canSetSessionPreset(.hd1280x720) {
                    self.captureSession.sessionPreset = .hd1280x720
                    presetLabel = "hd1280x720"
                }
            }

            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            ]
            output.setSampleBufferDelegate(self, queue: self.captureQueue)
            var addedOutput = false
            if self.captureSession.canAddOutput(output) {
                self.captureSession.addOutput(output)
                addedOutput = true
            }
            self.videoOutput = output
            if !addedInput || !addedOutput {
                AppLogger.log("Camera", "ERROR: session IO add failed addedInput=\(addedInput) addedOutput=\(addedOutput)")
            }

            let initialAngle = coordinator.videoRotationAngleForHorizonLevelCapture
            self.applyRotationAngle(initialAngle, to: output)
            // Keep raw feed unmirrored to match Android Camera2 / VCam HAL contract
            if let conn = output.connection(with: .video), conn.isVideoMirroringSupported {
                conn.automaticallyAdjustsVideoMirroring = false
                conn.isVideoMirrored = false
            }
            self.captureSession.commitConfiguration()

            self.rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { [weak self] _, change in
                guard let self, let angle = change.newValue else { return }
                self.captureQueue.async { [weak self] in
                    guard let self, !self.isStopped, let out = self.videoOutput else { return }
                    self.applyRotationAngle(angle, to: out)
                }
            }

            let fps = self.pickSupportedFps(for: camera, target: self.device.fluentMode ? 24 : 30)
            self.currentFps = fps
            var appliedZoom: CGFloat = 1.0
            if (try? camera.lockForConfiguration()) != nil {
                camera.activeVideoMinFrameDuration = CMTime(value: 1, timescale: fps)
                camera.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: fps)
                // Virtual ultra-wide + wide cameras expose 1.0 as 0.5x; step to switch-over zoom so FOV is 1x while Auto Macro stays active
                if (self.quality == .hd || self.quality == .balanced) && self.lensFacing == 0
                    && camera.isVirtualDevice
                    && camera.constituentDevices.first?.deviceType == .builtInUltraWideCamera,
                   let switchFactor = camera.virtualDeviceSwitchOverVideoZoomFactors.first {
                    let wideZoom = CGFloat(truncating: switchFactor)
                    let minZoom = max(1.0, camera.minAvailableVideoZoomFactor)
                    let maxZoom = min(camera.activeFormat.videoMaxZoomFactor, camera.maxAvailableVideoZoomFactor)
                    let clamped = min(max(minZoom, wideZoom), maxZoom)
                    camera.videoZoomFactor = clamped
                    appliedZoom = clamped
                }
                if camera.isFocusModeSupported(.continuousAutoFocus) {
                    camera.focusMode = .continuousAutoFocus
                }
                if camera.isAutoFocusRangeRestrictionSupported {
                    camera.autoFocusRangeRestriction = .none
                }
                if camera.isSmoothAutoFocusSupported {
                    camera.isSmoothAutoFocusEnabled = (self.quality == .lowLatency)
                }
                if camera.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                    camera.whiteBalanceMode = .continuousAutoWhiteBalance
                }
                if camera.isExposureModeSupported(.continuousAutoExposure) {
                    camera.exposureMode = .continuousAutoExposure
                }
                camera.unlockForConfiguration()
            }

            if self.quality == .lowLatency && self.lensFacing == 1 {
                self.schedule3ALock(for: camera)
            }
            self.windowStartTime = ProcessInfo.processInfo.systemUptime
            self.registerSessionObservers()
            AppLogger.log("Camera", "Start dev=\(camera.deviceType.rawValue) preset=\(presetLabel) zoom=\(String(format: "%.1f", appliedZoom)) facing=\(self.lensFacing) quality=\(self.quality.rawValue) angle=\(initialAngle) fps=\(fps) bitrate=\(self.currentTargetBitrate() / 1000)kbps")
            self.captureSession.startRunning()
            AppLogger.log("Camera", "startRunning done isRunning=\(self.captureSession.isRunning) isInterrupted=\(self.captureSession.isInterrupted)")
        }
    }

    private func registerSessionObservers() {
        let nc = NotificationCenter.default
        let errObs = nc.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: captureSession, queue: nil) { note in
            let err = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
            AppLogger.log("Camera", "ERROR: session runtimeError=\(err?.localizedDescription ?? "unknown") code=\(err?.code ?? -1)")
        }
        let intObs = nc.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: captureSession, queue: nil) { note in
            let reason = (note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?.intValue ?? -1
            AppLogger.log("Camera", "WARN: session interrupted reason=\(reason)")
        }
        let endIntObs = nc.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: captureSession, queue: nil) { _ in
            AppLogger.log("Camera", "session interruption ended")
        }
        sessionObservers = [errObs, intObs, endIntObs]
    }

    private func pickSupportedFps(for camera: AVCaptureDevice, target: Int32) -> Int32 {
        let ranges = camera.activeFormat.videoSupportedFrameRateRanges
        let minSupported = ranges.map { Int32($0.minFrameRate.rounded(.up)) }.min() ?? 15
        let maxSupported = ranges.map { Int32($0.maxFrameRate.rounded(.down)) }.max() ?? 30
        return max(minSupported, min(target, maxSupported))
    }

    /// Locks AWB & AE once ambient exposure/balance stabilize (2s max) so WeChat flash colors/brightness are preserved faithfully.
    private func schedule3ALock(for camera: AVCaptureDevice) {
        let warmupEnd = ProcessInfo.processInfo.systemUptime + 0.8
        let checkReady: () -> Void = { [weak self, weak camera] in
            guard let self, let camera else { return }
            guard ProcessInfo.processInfo.systemUptime >= warmupEnd,
                  !camera.isAdjustingWhiteBalance,
                  !camera.isAdjustingExposure else { return }
            self.captureQueue.async { [weak self] in
                self?.lock3AIfNeeded(for: camera, reason: "converged")
            }
        }
        wbObservation = camera.observe(\.isAdjustingWhiteBalance, options: [.new]) { _, _ in checkReady() }
        aeObservation = camera.observe(\.isAdjustingExposure, options: [.new]) { _, _ in checkReady() }

        let deadlineWork = DispatchWorkItem { [weak self, weak camera] in
            guard let self, let camera else { return }
            self.lock3AIfNeeded(for: camera, reason: "deadline")
        }
        lock3AWorkItem = deadlineWork
        captureQueue.asyncAfter(deadline: .now() + 2.0, execute: deadlineWork)
    }

    private func lock3AIfNeeded(for camera: AVCaptureDevice, reason: String) {
        guard !isStopped, !locked3A else { return }
        locked3A = true
        lock3AWorkItem?.cancel()
        lock3AWorkItem = nil
        wbObservation?.invalidate()
        wbObservation = nil
        aeObservation?.invalidate()
        aeObservation = nil

        if (try? camera.lockForConfiguration()) != nil {
            if camera.isWhiteBalanceModeSupported(.locked) {
                camera.whiteBalanceMode = .locked
            }
            if lensFacing == 1 && camera.isExposureModeSupported(.locked) {
                camera.exposureMode = .locked
            }
            AppLogger.log("Camera", "AWB/AE locked (\(reason))")
            camera.unlockForConfiguration()
        }
    }

    private func applyRotationAngle(_ rawAngle: CGFloat, to output: AVCaptureVideoDataOutput) {
        guard let conn = output.connection(with: .video) else { return }
        if conn.isVideoRotationAngleSupported(rawAngle) {
            conn.videoRotationAngle = rawAngle
            return
        }
        let snapped = CGFloat((((Int(rawAngle.rounded()) + 45) / 90) * 90 % 360 + 360) % 360)
        if conn.isVideoRotationAngleSupported(snapped) {
            conn.videoRotationAngle = snapped
        }
    }

    private func currentTargetBitrate() -> Int {
        stateLock.lock()
        let bps = bitrateSteps[bitrateIndex]
        stateLock.unlock()
        return bps
    }

    private func applyBitrate() {
        guard let session = compressionSession else { return }
        let bps = currentTargetBitrate()
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bps))
        AppLogger.log("Camera", "Adjusted bitrate -> \(bps / 1000)kbps")
    }

    private func setupEncoder(width: Int32, height: Int32, fps: Int32, sampleImage: CVImageBuffer) {
        if let old = compressionSession {
            VTCompressionSessionInvalidate(old)
            compressionSession = nil
        }
        self.configSent = false
        self.forceKeyFrame = false
        self.needIdr = false
        self.streamWidth = width
        self.streamHeight = height

        let sourceAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelBufferWidthKey as String: Int(width),
            kCVPixelBufferHeightKey as String: Int(height)
        ]

        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: width,
            height: height,
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: sourceAttrs as CFDictionary,
            compressedDataAllocator: nil,
            outputCallback: { outputCallbackRefCon, _, status, _, sampleBuffer in
                guard status == noErr else {
                    AppLogger.log("Camera", "ERROR: encode callback status=\(status)")
                    return
                }
                guard let ref = outputCallbackRefCon, let sampleBuffer else { return }
                let streamer = Unmanaged<CameraStreamer>.fromOpaque(ref).takeUnretainedValue()
                streamer.handleEncodedSample(sampleBuffer)
            },
            refcon: Unmanaged.passUnretained(self).toOpaque(),
            compressionSessionOut: &session
        )
        guard status == noErr, let session else {
            AppLogger.log("Camera", "ERROR: VTCompressionSessionCreate failed status=\(status) \(width)x\(height)")
            return
        }

        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        let profileLevel = (quality == .hd) ? kVTProfileLevel_H264_High_AutoLevel : kVTProfileLevel_H264_Baseline_AutoLevel
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: profileLevel)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: currentTargetBitrate()))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: fps))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: fps))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: NSNumber(value: 1.0))

        // Propagate source CVPixelBuffer color matrix/primaries/transfer so H.264 SPS VUI matches decoded NV12 range
        if let cp = CVBufferCopyAttachment(sampleImage, kCVImageBufferColorPrimariesKey, nil) {
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ColorPrimaries, value: cp)
        }
        if let tf = CVBufferCopyAttachment(sampleImage, kCVImageBufferTransferFunctionKey, nil) {
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_TransferFunction, value: tf)
        }
        if let ym = CVBufferCopyAttachment(sampleImage, kCVImageBufferYCbCrMatrixKey, nil) {
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_YCbCrMatrix, value: ym)
        }

        VTCompressionSessionPrepareToEncodeFrames(session)
        self.compressionSession = session
        AppLogger.log("Camera", "Encoder configured \(width)x\(height) facing=\(lensFacing)")
    }

    func requestSyncFrame() {
        captureQueue.async { [weak self] in
            guard let self, !self.isStopped else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - self.lastSyncReqTime >= 0.5 else { return }
            self.lastSyncReqTime = now
            self.forceKeyFrame = true
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !isStopped,
              let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        // Size encoder to the exact pixel buffer dimensions so hardware rotation never stretches frames
        let bufW = Int32(CVPixelBufferGetWidth(imageBuffer)) & ~1
        let bufH = Int32(CVPixelBufferGetHeight(imageBuffer)) & ~1
        guard bufW > 0, bufH > 0 else { return }
        if compressionSession == nil || bufW != streamWidth || bufH != streamHeight {
            setupEncoder(width: bufW, height: bufH, fps: currentFps, sampleImage: imageBuffer)
        }
        guard let session = compressionSession else { return }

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
            let spsStatus = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: 0, parameterSetPointerOut: &spsPtr, parameterSetSizeOut: &spsSize, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
            let ppsStatus = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: 1, parameterSetPointerOut: &ppsPtr, parameterSetSizeOut: &ppsSize, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
            if spsStatus == noErr, ppsStatus == noErr, let spsPtr, let ppsPtr {
                var spsData = Data([0, 0, 0, 1])
                spsData.append(spsPtr, count: spsSize)
                var ppsData = Data([0, 0, 0, 1])
                ppsData.append(ppsPtr, count: ppsSize)
                configSent = true
                AppLogger.log("Camera", "Sending reverseVideoStart \(streamWidth)x\(streamHeight) sps=\(spsData.count)B pps=\(ppsData.count)B profile=\(quality == .hd ? "High" : "Baseline")")
                let startPkt = ControlPacket.reverseVideoStart(
                    width: streamWidth,
                    height: streamHeight,
                    rotation: 0,
                    sps: spsData,
                    pps: ppsData
                )
                enqueuePacket(startPkt, critical: true)
            } else {
                AppLogger.log("Camera", "ERROR: H264 SPS/PPS extract failed spsStatus=\(spsStatus) ppsStatus=\(ppsStatus)")
            }
        }

        let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]]
        let notSync = attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false
        let isKeyFrame = !notSync

        stateLock.lock()
        if needIdr && !isKeyFrame {
            stateLock.unlock()
            return
        }
        if isKeyFrame {
            needIdr = false
        }
        stateLock.unlock()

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
        encodedFrames += 1
        if encodedFrames == 1 {
            AppLogger.log("Camera", "Encoded frame #1 key=\(isKeyFrame) bytes=\(annexB.count)")
        }
        let ptsUs = Int64(CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds * 1_000_000)
        let pkt = ControlPacket.reverseVideoFrame(pts: ptsUs, payload: annexB)
        enqueuePacket(pkt, critical: false)
    }

    private func enqueuePacket(_ pkt: Data, critical: Bool) {
        let maxPending: Int
        switch quality {
        case .hd: maxPending = 6
        case .balanced: maxPending = 4
        case .lowLatency: maxPending = 3
        }
        stateLock.lock()
        if !critical && pendingFrames >= maxPending {
            droppedFrames += 1
            needIdr = true
            stateLock.unlock()
            requestSyncFrame()
            return
        }
        pendingFrames += 1
        stateLock.unlock()

        sendQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.stateLock.lock()
                self.pendingFrames -= 1
                self.stateLock.unlock()
            }
            guard !self.isStopped else { return }
            do {
                try self.stream.writeToMain(pkt)
                self.stateLock.lock()
                self.sentFrames += 1
                self.stateLock.unlock()
            } catch {
                AppLogger.log("Camera", "ERROR: writeToMain failed: \(error.localizedDescription)")
            }
            self.evaluateBitrateWindow()
        }
    }

    private func evaluateBitrateWindow() {
        let now = ProcessInfo.processInfo.systemUptime
        var bitrateChanged = false

        stateLock.lock()
        if now - windowStartTime >= 2.0 {
            let drops = droppedFrames - lastWindowDropped
            let sents = sentFrames - lastWindowSent
            lastWindowDropped = droppedFrames
            lastWindowSent = sentFrames
            windowStartTime = now
            AppLogger.log("Camera", "Stats sent=\(sents) dropped=\(drops) pending=\(pendingFrames) bitrate=\(bitrateSteps[bitrateIndex] / 1000)kbps")
            if drops > 0 {
                cleanWindows = 0
                if bitrateIndex > 0 {
                    bitrateIndex -= 1
                    bitrateChanged = true
                }
            } else {
                cleanWindows += 1
                if cleanWindows >= 2 && bitrateIndex + 1 < bitrateSteps.count {
                    cleanWindows = 0
                    bitrateIndex += 1
                    bitrateChanged = true
                }
            }
        }
        stateLock.unlock()

        if bitrateChanged {
            captureQueue.async { [weak self] in
                guard let self, !self.isStopped else { return }
                self.applyBitrate()
            }
        }
    }

    func stop(sendStopPacket: Bool = true) {
        isStopped = true
        restoreScreenBrightness()
        captureQueue.async { [weak self] in
            guard let self else { return }
            self.lock3AWorkItem?.cancel()
            self.lock3AWorkItem = nil
            self.wbObservation?.invalidate()
            self.wbObservation = nil
            self.aeObservation?.invalidate()
            self.aeObservation = nil
            self.rotationObservation?.invalidate()
            self.rotationObservation = nil
            self.rotationCoordinator = nil
            self.captureDevice = nil
            for obs in self.sessionObservers {
                NotificationCenter.default.removeObserver(obs)
            }
            self.sessionObservers.removeAll()
            self.captureSession.stopRunning()
            if let session = self.compressionSession {
                VTCompressionSessionInvalidate(session)
                self.compressionSession = nil
            }
            if sendStopPacket && self.configSent {
                try? self.stream.writeToMain(ControlPacket.reverseVideoStop())
            }
        }
    }
}
