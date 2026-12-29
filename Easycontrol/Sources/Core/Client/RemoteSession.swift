import Foundation
import AVFoundation
import UIKit
import Combine

@MainActor
final class RemoteSession: ObservableObject, Identifiable {
    let id: String
    @Published var device: Device
    let sourceDeviceUuid: String?

    @Published var isConnecting = true
    @Published var progressText = "正在连接…"
    @Published var isConnected = false
    @Published var isVideoReady = false
    @Published var errorMessage: String?
    @Published var videoSize: CGSize = CGSize(width: 1080, height: 2400)
    @Published var showNavBar: Bool
    @Published var lightOn: Bool = true
    @Published var isMinimized: Bool = false
    @Published var isWindowed: Bool = false
    var preferWindowOnRestore: Bool = false
    var savedFloatingButtonPosition: (xRatio: Double, yRatio: Double, edge: Int)?
    var savedWindowOrigin: CGPoint?
    @Published var toastMessage: String?
    @Published var activeRouteLabel: String = ""

    var displayTitle: String {
        if device.isTempDevice && !device.startApp.isEmpty {
            return "分离: \(device.startApp)"
        }
        return device.name
    }

    private(set) var displayLayer = AVSampleBufferDisplayLayer()

    private var stream: ClientStream?
    private var videoDecoder: VideoDecoder?
    private var audioDecoder: AudioDecoder?
    private var cameraStreamer: CameraStreamer?
    private var microphoneRelay: MicrophoneRelay?
    private var keepAliveTimer: Timer?
    private var lastClipboardText: String = ""
    private var pendingViewportRatio: Float?
    private var downPointerIds: Set<UInt8> = []
    private nonisolated(unsafe) var isClosed = false
    private let sendQueue = DispatchQueue(label: "easycontrol.session.send", qos: .userInteractive)

    init(device: Device, sourceDeviceUuid: String? = nil) {
        self.id = device.uuid
        self.device = device
        self.sourceDeviceUuid = sourceDeviceUuid
        self.showNavBar = device.showNavBarOnConnect
        self.displayLayer.videoGravity = .resizeAspect
    }

    func start() {
        isConnecting = true
        isVideoReady = false
        errorMessage = nil
        let stream = ClientStream(device: device) { [weak self] text in
            Task { @MainActor in
                self?.progressText = text
            }
        }
        self.stream = stream

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                try stream.connect()
                AppLogger.log("Session", "stream.connect() succeeded for \(device.name)")
                Task { @MainActor [weak self] in
                    self?.onConnected(stream: stream)
                }
            } catch {
                AppLogger.log("Session", "stream.connect() failed: \(error.localizedDescription)")
                stream.close()
                Task { @MainActor [weak self] in
                    guard let self, !self.isClosed else { return }
                    self.isConnecting = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func cancelConnect() {
        isClosed = true
        stream?.cancelConnect()
        isConnecting = false
        SessionManager.shared.removeSession(uuid: id)
    }

    private func onConnected(stream: ClientStream) {
        guard !isClosed else {
            stream.close()
            return
        }
        isConnecting = false
        isConnected = true
        activeRouteLabel = stream.activeRouteLabel
        UIApplication.shared.isIdleTimerDisabled = true

        if !device.isTempDevice {
            let uuid = device.uuid
            if let kind = stream.activeEndpoint?.kind {
                DeviceStore.shared.updateLastRoute(uuid: uuid, route: kind == .lan ? "lan" : "wan")
            }
            DispatchQueue.global(qos: .utility).async {
                let brand = stream.readDeviceBrand()
                if !brand.isEmpty {
                    Task { @MainActor in
                        DeviceStore.shared.updateBrand(uuid: uuid, brand: brand)
                    }
                }
            }
        }

        startReaders(stream: stream)
        startTimers()

        // Startup actions
        if device.customResolutionOnConnect {
            sendPacket(ControlPacket.changeResolution(
                width: Int32(device.customResolutionWidth),
                height: Int32(device.customResolutionHeight)
            ))
        } else if device.changeResolutionOnRunning, let ratio = pendingViewportRatio, ratio > 0 {
            if AppSettings.shared.autoRotate || ratio <= 1.0 {
                sendPacket(ControlPacket.changeResolution(ratio: ratio))
            }
        }
        if !device.isTempDevice && device.wakeOnConnect {
            sendPacket(ControlPacket.powerEvent(mode: 1))
        }
        if !device.isTempDevice && device.lightOffOnConnect && device.startApp.isEmpty {
            lightOn = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                self?.sendPacket(ControlPacket.lightEvent(on: false))
            }
        }

        // If no video frame arrives within 5s, surface diagnostic status instead of blank black screen
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            guard let self, !self.isClosed, self.isConnected, !self.isVideoReady else { return }
            if !self.device.startApp.isEmpty {
                self.progressText = L("被控端未返回单应用画面（可能不支持该应用虚拟屏），请检查被控端或尝试镜像投屏", "No video from single-app virtual display")
            } else {
                self.isVideoReady = true
            }
        }
    }

    private func startReaders(stream: ClientStream) {
        let layer = self.displayLayer
        // Main stream reader
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                let hasAudio = (try stream.readByteFromMain()) == 1
                let useOpus = hasAudio ? ((try stream.readByteFromMain()) == 1) : false
                if hasAudio {
                    self.startAudioReader(stream: stream, useOpus: useOpus)
                }
                while !self.isClosed {
                    let eventType = try stream.readByteFromMain()
                    switch eventType {
                    case 2: // CLIPBOARD_EVENT
                        let len = Int(try stream.readInt32FromMain())
                        if len > 0 && len <= 65536 {
                            let data = try stream.readExactFromMain(count: len)
                            if let text = String(data: data, encoding: .utf8) {
                                Task { @MainActor [weak self] in
                                    self?.lastClipboardText = text
                                    UIPasteboard.general.string = text
                                }
                            }
                        }
                    case 3: // CHANGE_SIZE_EVENT
                        let data = try stream.readExactFromMain(count: 8)
                        let w = data.subdata(in: 0..<4).withUnsafeBytes { $0.loadUnaligned(as: Int32.self).bigEndian }
                        let h = data.subdata(in: 4..<8).withUnsafeBytes { $0.loadUnaligned(as: Int32.self).bigEndian }
                        AppLogger.log("MainIn", "CHANGE_SIZE_EVENT \(w)x\(h)")
                        if w > 100 && h > 100 {
                            Task { @MainActor [weak self] in
                                self?.videoSize = CGSize(width: CGFloat(w), height: CGFloat(h))
                            }
                        }
                    case 4: // CAMERA_DEMAND_EVENT
                        let open = (try stream.readByteFromMain()) == 1
                        let facing = Int(try stream.readByteFromMain())
                        AppLogger.log("MainIn", "CAMERA_DEMAND_EVENT open=\(open) facing=\(facing) enabled=\(self.device.isCameraRelayEnabled)")
                        Task { @MainActor [weak self] in
                            self?.handleCameraDemand(open: open, facing: facing)
                        }
                    case 5: // REQUEST_SYNC_EVENT
                        AppLogger.log("MainIn", "REQUEST_SYNC_EVENT")
                        Task { @MainActor [weak self] in
                            self?.cameraStreamer?.requestSyncFrame()
                        }
                    case 6: // MICROPHONE_DEMAND_EVENT
                        let demanded = (try stream.readByteFromMain()) != 0
                        Task { @MainActor [weak self] in
                            self?.handleMicrophoneDemand(demanded: demanded)
                        }
                    default:
                        break
                    }
                }
            } catch {
                AppLogger.log("MainIn", "Main reader error: \(error.localizedDescription)")
                Task { @MainActor [weak self] in
                    self?.handleStreamDisconnected(reason: "MainIn: \(error.localizedDescription)")
                }
            }
        }

        // Video stream reader
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            guard let self else { return }
            do {
                let useH265 = (try stream.readByteFromVideo()) == 1
                let w = Int(try stream.readInt32FromVideo())
                let h = Int(try stream.readInt32FromVideo())
                AppLogger.log("VideoIn", "Header useH265=\(useH265) size=\(w)x\(h) startApp='\(self.device.startApp)'")
                if w > 100 && h > 100 {
                    Task { @MainActor [weak self] in
                        self?.videoSize = CGSize(width: CGFloat(w), height: CGFloat(h))
                    }
                }
                let csd0 = try stream.readFrameFromVideo()
                let csd1 = useH265 ? nil : (try stream.readFrameFromVideo())
                AppLogger.log("VideoIn", "csd0=\(csd0.count)B csd1=\(csd1?.count ?? 0)B")
                let decoder = VideoDecoder(useH265: useH265, displayLayer: layer, csd0: csd0, csd1: csd1) { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, !self.isClosed else { return }
                        self.isVideoReady = true
                    }
                }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.videoDecoder = decoder
                    if decoder.displayLayer !== self.displayLayer {
                        decoder.attachDisplayLayer(self.displayLayer)
                    } else {
                        decoder.replayLastKeyFrame()
                    }
                }

                var frameIdx = 0
                while !self.isClosed {
                    let frame = try stream.readFrameFromVideo()
                    frameIdx += 1
                    if frameIdx <= 12 {
                        AppLogger.log("VideoIn", "Recv frame #\(frameIdx) bytes=\(frame.count)")
                    }
                    decoder.decode(frame: frame)
                }
            } catch {
                AppLogger.log("VideoIn", "Video reader error: \(error.localizedDescription)")
                Task { @MainActor [weak self] in
                    self?.handleStreamDisconnected(reason: "VideoIn: \(error.localizedDescription)")
                }
            }
        }
    }

    nonisolated private func startAudioReader(stream: ClientStream, useOpus: Bool) {
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            guard let self else { return }
            do {
                let csd0 = try stream.readFrameFromAudio()
                let decoder = try AudioDecoder(useOpus: useOpus, csd0: csd0)
                Task { @MainActor [weak self] in
                    self?.audioDecoder = decoder
                }
                while !self.isClosed {
                    let frame = try stream.readFrameFromAudio()
                    decoder.decode(frame: frame)
                }
            } catch {
                // Audio stream ended
            }
        }
    }

    private func startTimers() {
        keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isClosed else { return }
                self.sendPacket(ControlPacket.keepAlive())
                self.checkClipboard()
            }
        }
    }

    private func checkClipboard() {
        guard device.listenClip else { return }
        if let text = UIPasteboard.general.string, !text.isEmpty, text != lastClipboardText {
            lastClipboardText = text
            if let pkt = ControlPacket.clipboardEvent(text) {
                sendPacket(pkt)
            }
        }
    }

    // MARK: - Actions
    func sendPacket(_ data: Data) {
        guard !isClosed, let stream else { return }
        sendQueue.async { [weak self] in
            do {
                try stream.writeToMain(data)
            } catch {
                AppLogger.log("MainIn", "Main reader error: \(error.localizedDescription)")
                Task { @MainActor [weak self] in
                    self?.handleStreamDisconnected(reason: "MainIn: \(error.localizedDescription)")
                }
            }
        }
    }

    func sendTouch(action: UInt8, pointerId: UInt8, x: Float, y: Float, offsetTime: Int32) {
        if action == ControlPacket.actionDown {
            downPointerIds.insert(pointerId)
        } else if action == ControlPacket.actionUp {
            downPointerIds.remove(pointerId)
        }
        sendPacket(ControlPacket.touchEvent(action: action, pointerId: pointerId, x: x, y: y, offsetTime: offsetTime))
    }

    func releaseAllPointers() {
        guard !downPointerIds.isEmpty else { return }
        let ids = Array(downPointerIds)
        downPointerIds.removeAll()
        for pid in ids {
            sendPacket(ControlPacket.touchEvent(action: ControlPacket.actionUp, pointerId: pid, x: 0.5, y: 0.5, offsetTime: 10))
        }
    }

    func sendKey(_ keycode: Int32, meta: Int32 = 0) {
        sendPacket(ControlPacket.keyEvent(key: keycode, meta: meta))
    }

    func sendInputText(_ text: String, forceKeyEvents: Bool = false) {
        guard !text.isEmpty else { return }
        if forceKeyEvents {
            var sent = 0
            for ch in text {
                if let pkt = ControlPacket.keyEvent(for: ch) {
                    sendPacket(pkt)
                    sent += 1
                }
            }
            AppLogger.log("Input", "Sent \(sent) forced key events")
            return
        }
        let isPureAscii = text.allSatisfy { $0.isASCII }
        if isPureAscii {
            var sent = 0
            for ch in text {
                if let pkt = ControlPacket.keyEvent(for: ch) {
                    sendPacket(pkt)
                    sent += 1
                }
            }
            AppLogger.log("Input", "Sent \(sent) ASCII key events")
            if sent == text.count { return }
        }
        // Clipboard + KEYCODE_PASTE (279) supports Chinese, Emoji, and arbitrary Unicode text
        lastClipboardText = text
        UIPasteboard.general.string = text
        if let clipPkt = ControlPacket.clipboardEvent(text) {
            sendPacket(clipPkt)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                self?.sendKey(ControlPacket.keycodePaste)
            }
            AppLogger.log("Input", "Sent clipboard + KEYCODE_PASTE len=\(text.count)")
        }
    }

    func sendPasteText(_ text: String) {
        guard !text.isEmpty else { return }
        lastClipboardText = text
        UIPasteboard.general.string = text
        if let clipPkt = ControlPacket.clipboardEvent(text) {
            sendPacket(clipPkt)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                self?.sendKey(ControlPacket.keycodePaste)
            }
            AppLogger.log("Input", "Sent paste text len=\(text.count)")
        }
    }

    func toggleLight() {
        lightOn.toggle()
        sendPacket(ControlPacket.lightEvent(on: lightOn))
    }

    func sendPowerToggle() { sendPacket(ControlPacket.powerEvent(mode: -1)) }
    func sendRotate() {
        guard isConnected, !isClosed else { return }
        let initialSize = videoSize
        let initialIsLandscape = initialSize.width > initialSize.height
        let targetDevice = stream?.activeDevice ?? device
        AppLogger.log("Rotate", "Requested rotate startApp='\(device.startApp)' size=\(Int(initialSize.width))x\(Int(initialSize.height)) mode=\(device.usesOpCore ? "OpCore" : "ADB")")

        sendPacket(ControlPacket.rotateEvent())

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, !self.isClosed, self.isConnected else { return }
            let nowLandscape = self.videoSize.width > self.videoSize.height
            if nowLandscape != initialIsLandscape {
                AppLogger.log("Rotate", "rotateEvent() succeeded -> \(Int(self.videoSize.width))x\(Int(self.videoSize.height))")
                return
            }

            if !self.device.startApp.isEmpty {
                let w = Int32(max(128, initialSize.height))
                let h = Int32(max(128, initialSize.width))
                AppLogger.log("Rotate", "rotateEvent() unchanged on virtual display, resizing to \(w)x\(h)")
                self.sendPacket(ControlPacket.changeResolution(width: w, height: h))
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
                    guard let self, !self.isClosed else { return }
                    if (self.videoSize.width > self.videoSize.height) == initialIsLandscape {
                        self.showToast(L("当前应用可能锁定了方向，无法旋转", "Current app may lock orientation"))
                    }
                }
                return
            }

            AppLogger.log("Rotate", "rotateEvent() unchanged, trying ADB rotation fallback")
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                do {
                    try DeviceOperations(device: targetDevice).rotateDisplayViaAdb(toLandscape: !initialIsLandscape)
                    AppLogger.log("Rotate", "ADB rotation command executed")
                } catch {
                    AppLogger.log("Rotate", "ADB rotation fallback skipped/failed: \(error.localizedDescription)")
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
                    guard let self, !self.isClosed else { return }
                    if (self.videoSize.width > self.videoSize.height) == initialIsLandscape {
                        AppLogger.log("Rotate", "Screen still unchanged after fallback")
                        self.showToast(L("当前界面可能锁定了方向，无法旋转", "Current screen may lock orientation"))
                    }
                }
            }
        }
    }
    func sendBack() { sendKey(ControlPacket.keycodeBack) }
    func sendHome() { sendKey(ControlPacket.keycodeHome) }
    func sendSwitch() { sendKey(ControlPacket.keycodeAppSwitch) }
    func bindDisplayLayer(_ layer: AVSampleBufferDisplayLayer) {
        guard displayLayer !== layer else {
            videoDecoder?.replayLastKeyFrame()
            return
        }
        displayLayer = layer
        videoDecoder?.attachDisplayLayer(layer)
    }

    func refreshRendererAfterForeground() {
        videoDecoder?.replayLastKeyFrame()
    }

    func updateAdaptiveRatio(_ ratio: Float) {
        guard ratio > 0 else { return }
        pendingViewportRatio = ratio
        guard isConnected, !device.customResolutionOnConnect && device.changeResolutionOnRunning else { return }
        if !AppSettings.shared.autoRotate && ratio > 1.0 { return }
        sendPacket(ControlPacket.changeResolution(ratio: ratio))
    }

    func showToast(_ msg: String) {
        toastMessage = msg
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self] in
            if self?.toastMessage == msg {
                self?.toastMessage = nil
            }
        }
    }

    func openFocusedAppSession() {
        showToast(L("正在识别前台应用并分离投屏…", "Detecting focused app…"))
        let targetDevice = stream?.activeDevice ?? device
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let pkg = try DeviceOperations(device: targetDevice).focusedPackage()
                guard !pkg.isEmpty else {
                    Task { @MainActor [weak self] in
                        self?.showToast(L("未检测到前台应用", "No focused app detected"))
                    }
                    return
                }
                let temp = targetDevice.cloned(newUuid: UUID().uuidString, newName: "----")
                var tempMutable = temp
                tempMutable.startApp = pkg
                let finalTemp = tempMutable
                let hostUuid = self.sourceDeviceUuid ?? self.device.uuid
                Task { @MainActor in
                    SessionManager.shared.startSession(for: finalTemp, sourceDeviceUuid: hostUuid)
                }
            } catch {
                Task { @MainActor [weak self] in
                    self?.showToast(L("分离投屏失败: \(error.localizedDescription)", "App cast failed: \(error.localizedDescription)"))
                }
            }
        }
    }

    func toggleCameraQuality() {
        let next: CameraRelayQuality = (device.cameraRelayQuality == .hd) ? .lowLatency : .hd
        device.cameraRelayQuality = next
        if !device.isTempDevice, var stored = DeviceStore.shared.device(for: device.uuid) {
            stored.cameraRelayQuality = next
            DeviceStore.shared.upsert(stored)
        }
        AppLogger.log("Camera", "Toggle quality -> \(next.rawValue) hasStreamer=\(cameraStreamer != nil)")
        if let existing = cameraStreamer, let stream {
            let facing = existing.lensFacing
            existing.stop(sendStopPacket: false)
            let fresh = CameraStreamer(device: device, stream: stream, lensFacing: facing)
            cameraStreamer = fresh
            fresh.start()
        }
        showToast(L("摄像头画质：\(next.displayTitle)", "Camera Quality: \(next.displayTitle)"))
    }

    private func handleCameraDemand(open: Bool, facing: Int) {
        guard let stream else {
            AppLogger.log("Camera", "Ignore demand open=\(open) facing=\(facing): stream=nil")
            return
        }
        guard device.isCameraRelayEnabled else {
            AppLogger.log("Camera", "Ignore demand open=\(open) facing=\(facing): relay disabled (usesOpCore=\(device.usesOpCore) flag=\(device.cameraRelayOnRunning))")
            return
        }
        if !open {
            AppLogger.log("Camera", "Demand close received")
            cameraStreamer?.stop(sendStopPacket: true)
            cameraStreamer = nil
            return
        }
        if let existing = cameraStreamer, existing.lensFacing == facing {
            AppLogger.log("Camera", "Demand open facing=\(facing) already active")
            return
        }
        AppLogger.log("Camera", "Demand open facing=\(facing) quality=\(device.cameraRelayQuality.rawValue) mode=\(device.usesOpCore ? "OpCore" : "ADB")")
        cameraStreamer?.stop(sendStopPacket: false)
        let streamer = CameraStreamer(device: device, stream: stream, lensFacing: facing)
        cameraStreamer = streamer
        streamer.start()
    }

    private func handleMicrophoneDemand(demanded: Bool) {
        guard device.isMicrophoneRelayEnabled, let stream, stream.isOpCoreServer else { return }
        if !demanded {
            microphoneRelay?.stop()
            microphoneRelay = nil
            return
        }
        if microphoneRelay != nil { return }
        let relay = MicrophoneRelay(stream: stream, gainDb: device.microphoneRelayGainDb)
        microphoneRelay = relay
        relay.start()
    }

    private func handleStreamDisconnected(reason: String) {
        guard !isClosed else { return }
        AppLogger.log("Session", "Disconnected unexpectedly: \(reason)")
        let shouldReconnect = device.reconnectOnClose
        close(userInitiated: false)
        if shouldReconnect {
            SessionManager.shared.startSession(for: device)
        }
    }

    func close(userInitiated: Bool = true) {
        if isClosed { return }
        isClosed = true
        keepAliveTimer?.invalidate()
        keepAliveTimer = nil

        let closingStream = stream
        let closePacket: Data?
        if isConnected && !device.isTempDevice {
            if device.lockOnClose {
                closePacket = ControlPacket.powerEvent(mode: 0)
            } else if device.lightOnClose {
                closePacket = ControlPacket.lightEvent(on: true)
            } else {
                closePacket = nil
            }
        } else {
            closePacket = nil
        }

        cameraStreamer?.stop()
        cameraStreamer = nil
        microphoneRelay?.stop()
        microphoneRelay = nil
        videoDecoder?.release()
        videoDecoder = nil
        audioDecoder?.release()
        audioDecoder = nil
        stream = nil

        isConnected = false
        isConnecting = false
        SessionManager.shared.removeSession(uuid: id)

        if let closingStream {
            DispatchQueue.global(qos: .utility).async {
                if let closePacket {
                    try? closingStream.writeToMain(closePacket)
                }
                closingStream.close()
            }
        }
    }
}
