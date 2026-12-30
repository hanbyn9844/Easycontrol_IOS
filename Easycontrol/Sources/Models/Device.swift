import Foundation

enum CameraRelayQuality: String, CaseIterable, Codable, Sendable {
    case hd = "hd"
    case balanced = "balanced"
    case lowLatency = "lowLatency"

    var displayTitle: String {
        switch self {
        case .hd: return L("超清 (1080p · 扫码微距)", "FHD (1080p · Macro QR)")
        case .balanced: return L("均衡 (720p · 高清流畅)", "HD (720p · Balanced)")
        case .lowLatency: return L("极速 (480p · 低延迟活体)", "Fast (480p · Low Latency)")
        }
    }

    var shortLabel: String {
        switch self {
        case .hd: return L("超清", "FHD")
        case .balanced: return L("均衡", "HD")
        case .lowLatency: return L("极速", "Fast")
        }
    }

    var next: CameraRelayQuality {
        switch self {
        case .hd: return .balanced
        case .balanced: return .lowLatency
        case .lowLatency: return .hd
        }
    }
}

enum DeviceRouteMode: String, CaseIterable, Codable, Sendable {
    case followGlobal = "followGlobal"
    case auto = "auto"
    case lan = "lan"
    case wan = "wan"

    var displayTitle: String {
        switch self {
        case .followGlobal: return L("跟随全局", "Follow Global")
        case .auto: return L("自动（内网优先）", "Auto (LAN First)")
        case .lan: return L("仅内网", "LAN Only")
        case .wan: return L("仅外网", "WAN Only")
        }
    }
}

struct Device: Identifiable, Codable, Equatable, Hashable {
    static let typeNetwork = 1
    static let adbForwardPort = 25166
    static let defaultOpCorePort = 35992
    static let defaultAdbPort = 35991

    var id: String { uuid }
    let uuid: String
    var type: Int = Device.typeNetwork
    var name: String
    var address: String = ""
    var startApp: String = ""
    var adbPort: Int = Device.defaultAdbPort
    var serverPort: Int = Device.defaultOpCorePort

    var lanAddress: String = ""
    var lanAdbPort: Int = Device.defaultAdbPort
    var lanServerPort: Int = Device.defaultOpCorePort
    var routeMode: DeviceRouteMode = .followGlobal

    var listenClip: Bool = true
    var cameraRelayOnRunning: Bool = false
    var cameraRelayQuality: CameraRelayQuality = .hd
    var microphoneRelayOnRunning: Bool = false
    var microphoneRelayGainDb: Int = 0
    var isAudio: Bool = false
    var maxSize: Int = 1600
    var maxFps: Int = 60
    var maxVideoBit: Int = 4
    var useH265: Bool = true
    var fluentMode: Bool = false
    var connectOnStart: Bool = false
    var isDirectService: Bool = true

    var customResolutionOnConnect: Bool = false
    var wakeOnConnect: Bool = true
    var lightOffOnConnect: Bool = false
    var showNavBarOnConnect: Bool = true
    var changeToFullOnConnect: Bool = true

    var keepWakeOnRunning: Bool = true
    var changeResolutionOnRunning: Bool = false
    var fullToMiniOnRunning: Bool = true
    var miniTimeoutOnRunning: Bool = false

    var lockOnClose: Bool = true
    var lightOnClose: Bool = false
    var reconnectOnClose: Bool = false

    var customResolutionWidth: Int = 1080
    var customResolutionHeight: Int = 2400

    var cachedBrand: String = ""
    var lastSuccessfulRoute: String = "" // "lan" or "wan"

    init(uuid: String = UUID().uuidString, name: String = "") {
        self.uuid = uuid
        self.name = name.isEmpty ? uuid : name
    }

    var isNetworkDevice: Bool { type == Device.typeNetwork }
    var usesOpCore: Bool { isNetworkDevice && isDirectService }
    var isCameraRelayEnabled: Bool { usesOpCore && cameraRelayOnRunning }
    var isMicrophoneRelayEnabled: Bool { usesOpCore && microphoneRelayOnRunning }
    var isTempDevice: Bool { name == "----" }

    var trimmedWanAddress: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedLanAddress: String { lanAddress.trimmingCharacters(in: .whitespacesAndNewlines) }
    var hasWan: Bool { !trimmedWanAddress.isEmpty }
    var hasLan: Bool { !trimmedLanAddress.isEmpty }
    var hasDualNetwork: Bool { hasWan && hasLan }

    func resolvedRouteStrategy(global: GlobalNetworkRoute) -> GlobalNetworkRoute {
        switch routeMode {
        case .followGlobal: return global
        case .auto: return .auto
        case .lan: return .lan
        case .wan: return .wan
        }
    }

    func cardDisplayEndpoint(global: GlobalNetworkRoute) -> (tag: String?, address: String) {
        let strategy = resolvedRouteStrategy(global: global)
        let lanPort = usesOpCore ? lanServerPort : lanAdbPort
        let wanPort = usesOpCore ? serverPort : adbPort
        let lanTag = L("内", "LAN")
        let wanTag = L("外", "WAN")
        let lanText = "\(trimmedLanAddress):\(lanPort)"
        let wanText = "\(trimmedWanAddress):\(wanPort)"

        switch strategy {
        case .lan:
            return hasLan ? (lanTag, lanText) : (nil, L("未配置内网", "No LAN"))
        case .wan:
            return hasWan ? (wanTag, wanText) : (nil, L("未配置外网", "No WAN"))
        case .auto:
            if hasDualNetwork {
                if lastSuccessfulRoute == "lan" {
                    return (lanTag, lanText)
                }
                return (wanTag, wanText)
            } else if hasLan {
                return (lanTag, lanText)
            } else if hasWan {
                return (wanTag, wanText)
            }
            return (nil, L("未配置地址", "No address"))
        }
    }

    func applyingEndpoint(host: String, serverPort: Int, adbPort: Int, forcedMode: DeviceRouteMode) -> Device {
        var copy = self
        copy.address = host
        copy.serverPort = serverPort
        copy.adbPort = adbPort
        if forcedMode == .lan {
            copy.lanAddress = host
            copy.lanServerPort = serverPort
            copy.lanAdbPort = adbPort
        } else {
            copy.lanAddress = ""
        }
        copy.routeMode = forcedMode
        return copy
    }

    func cloned(newUuid: String = UUID().uuidString, newName: String? = nil) -> Device {
        Device(
            uuid: newUuid,
            type: type,
            name: newName ?? name,
            address: address,
            startApp: startApp,
            adbPort: adbPort,
            serverPort: serverPort,
            lanAddress: lanAddress,
            lanAdbPort: lanAdbPort,
            lanServerPort: lanServerPort,
            routeMode: routeMode,
            listenClip: listenClip,
            cameraRelayOnRunning: cameraRelayOnRunning,
            cameraRelayQuality: cameraRelayQuality,
            microphoneRelayOnRunning: microphoneRelayOnRunning,
            microphoneRelayGainDb: microphoneRelayGainDb,
            isAudio: isAudio,
            maxSize: maxSize,
            maxFps: maxFps,
            maxVideoBit: maxVideoBit,
            useH265: useH265,
            fluentMode: fluentMode,
            connectOnStart: connectOnStart,
            isDirectService: isDirectService,
            customResolutionOnConnect: customResolutionOnConnect,
            wakeOnConnect: wakeOnConnect,
            lightOffOnConnect: lightOffOnConnect,
            showNavBarOnConnect: showNavBarOnConnect,
            changeToFullOnConnect: changeToFullOnConnect,
            keepWakeOnRunning: keepWakeOnRunning,
            changeResolutionOnRunning: changeResolutionOnRunning,
            fullToMiniOnRunning: fullToMiniOnRunning,
            miniTimeoutOnRunning: miniTimeoutOnRunning,
            lockOnClose: lockOnClose,
            lightOnClose: lightOnClose,
            reconnectOnClose: reconnectOnClose,
            customResolutionWidth: customResolutionWidth,
            customResolutionHeight: customResolutionHeight,
            cachedBrand: cachedBrand
        )
    }

    init(
        uuid: String,
        type: Int,
        name: String,
        address: String,
        startApp: String,
        adbPort: Int,
        serverPort: Int,
        lanAddress: String = "",
        lanAdbPort: Int = Device.defaultAdbPort,
        lanServerPort: Int = Device.defaultOpCorePort,
        routeMode: DeviceRouteMode = .followGlobal,
        listenClip: Bool,
        cameraRelayOnRunning: Bool,
        cameraRelayQuality: CameraRelayQuality = .hd,
        microphoneRelayOnRunning: Bool,
        microphoneRelayGainDb: Int,
        isAudio: Bool,
        maxSize: Int,
        maxFps: Int,
        maxVideoBit: Int,
        useH265: Bool,
        fluentMode: Bool,
        connectOnStart: Bool,
        isDirectService: Bool,
        customResolutionOnConnect: Bool,
        wakeOnConnect: Bool,
        lightOffOnConnect: Bool,
        showNavBarOnConnect: Bool,
        changeToFullOnConnect: Bool,
        keepWakeOnRunning: Bool,
        changeResolutionOnRunning: Bool,
        fullToMiniOnRunning: Bool,
        miniTimeoutOnRunning: Bool,
        lockOnClose: Bool,
        lightOnClose: Bool,
        reconnectOnClose: Bool,
        customResolutionWidth: Int,
        customResolutionHeight: Int,
        cachedBrand: String
    ) {
        self.uuid = uuid
        self.type = type
        self.name = name
        self.address = address
        self.startApp = startApp
        self.adbPort = adbPort
        self.serverPort = serverPort
        self.lanAddress = lanAddress
        self.lanAdbPort = lanAdbPort
        self.lanServerPort = lanServerPort
        self.routeMode = routeMode
        self.listenClip = listenClip
        self.cameraRelayOnRunning = cameraRelayOnRunning
        self.cameraRelayQuality = cameraRelayQuality
        self.microphoneRelayOnRunning = microphoneRelayOnRunning
        self.microphoneRelayGainDb = microphoneRelayGainDb
        self.isAudio = isAudio
        self.maxSize = maxSize
        self.maxFps = maxFps
        self.maxVideoBit = maxVideoBit
        self.useH265 = useH265
        self.fluentMode = fluentMode
        self.connectOnStart = connectOnStart
        self.isDirectService = isDirectService
        self.customResolutionOnConnect = customResolutionOnConnect
        self.wakeOnConnect = wakeOnConnect
        self.lightOffOnConnect = lightOffOnConnect
        self.showNavBarOnConnect = showNavBarOnConnect
        self.changeToFullOnConnect = changeToFullOnConnect
        self.keepWakeOnRunning = keepWakeOnRunning
        self.changeResolutionOnRunning = changeResolutionOnRunning
        self.fullToMiniOnRunning = fullToMiniOnRunning
        self.miniTimeoutOnRunning = miniTimeoutOnRunning
        self.lockOnClose = lockOnClose
        self.lightOnClose = lightOnClose
        self.reconnectOnClose = reconnectOnClose
        self.customResolutionWidth = customResolutionWidth
        self.customResolutionHeight = customResolutionHeight
        self.cachedBrand = cachedBrand
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        type = try c.decodeIfPresent(Int.self, forKey: .type) ?? Device.typeNetwork
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? uuid
        address = try c.decodeIfPresent(String.self, forKey: .address) ?? ""
        startApp = try c.decodeIfPresent(String.self, forKey: .startApp) ?? ""
        adbPort = try c.decodeIfPresent(Int.self, forKey: .adbPort) ?? Device.defaultAdbPort
        serverPort = try c.decodeIfPresent(Int.self, forKey: .serverPort) ?? Device.defaultOpCorePort

        lanAddress = try c.decodeIfPresent(String.self, forKey: .lanAddress) ?? ""
        lanAdbPort = try c.decodeIfPresent(Int.self, forKey: .lanAdbPort) ?? Device.defaultAdbPort
        lanServerPort = try c.decodeIfPresent(Int.self, forKey: .lanServerPort) ?? Device.defaultOpCorePort
        routeMode = try c.decodeIfPresent(DeviceRouteMode.self, forKey: .routeMode) ?? .followGlobal

        listenClip = try c.decodeIfPresent(Bool.self, forKey: .listenClip) ?? true
        cameraRelayOnRunning = try c.decodeIfPresent(Bool.self, forKey: .cameraRelayOnRunning) ?? false
        cameraRelayQuality = try c.decodeIfPresent(CameraRelayQuality.self, forKey: .cameraRelayQuality) ?? .hd
        microphoneRelayOnRunning = try c.decodeIfPresent(Bool.self, forKey: .microphoneRelayOnRunning) ?? false
        microphoneRelayGainDb = try c.decodeIfPresent(Int.self, forKey: .microphoneRelayGainDb) ?? 0
        isAudio = try c.decodeIfPresent(Bool.self, forKey: .isAudio) ?? false
        maxSize = try c.decodeIfPresent(Int.self, forKey: .maxSize) ?? 1600
        maxFps = try c.decodeIfPresent(Int.self, forKey: .maxFps) ?? 60
        maxVideoBit = try c.decodeIfPresent(Int.self, forKey: .maxVideoBit) ?? 4
        useH265 = try c.decodeIfPresent(Bool.self, forKey: .useH265) ?? true
        fluentMode = try c.decodeIfPresent(Bool.self, forKey: .fluentMode) ?? false
        connectOnStart = try c.decodeIfPresent(Bool.self, forKey: .connectOnStart) ?? false
        isDirectService = try c.decodeIfPresent(Bool.self, forKey: .isDirectService) ?? true

        customResolutionOnConnect = try c.decodeIfPresent(Bool.self, forKey: .customResolutionOnConnect) ?? false
        wakeOnConnect = try c.decodeIfPresent(Bool.self, forKey: .wakeOnConnect) ?? true
        lightOffOnConnect = try c.decodeIfPresent(Bool.self, forKey: .lightOffOnConnect) ?? false
        showNavBarOnConnect = try c.decodeIfPresent(Bool.self, forKey: .showNavBarOnConnect) ?? true
        changeToFullOnConnect = try c.decodeIfPresent(Bool.self, forKey: .changeToFullOnConnect) ?? true

        keepWakeOnRunning = try c.decodeIfPresent(Bool.self, forKey: .keepWakeOnRunning) ?? true
        changeResolutionOnRunning = try c.decodeIfPresent(Bool.self, forKey: .changeResolutionOnRunning) ?? false
        fullToMiniOnRunning = try c.decodeIfPresent(Bool.self, forKey: .fullToMiniOnRunning) ?? true
        miniTimeoutOnRunning = try c.decodeIfPresent(Bool.self, forKey: .miniTimeoutOnRunning) ?? false

        lockOnClose = try c.decodeIfPresent(Bool.self, forKey: .lockOnClose) ?? true
        lightOnClose = try c.decodeIfPresent(Bool.self, forKey: .lightOnClose) ?? false
        reconnectOnClose = try c.decodeIfPresent(Bool.self, forKey: .reconnectOnClose) ?? false

        customResolutionWidth = try c.decodeIfPresent(Int.self, forKey: .customResolutionWidth) ?? 1080
        customResolutionHeight = try c.decodeIfPresent(Int.self, forKey: .customResolutionHeight) ?? 2400

        cachedBrand = try c.decodeIfPresent(String.self, forKey: .cachedBrand) ?? ""
        lastSuccessfulRoute = try c.decodeIfPresent(String.self, forKey: .lastSuccessfulRoute) ?? ""
    }
}
