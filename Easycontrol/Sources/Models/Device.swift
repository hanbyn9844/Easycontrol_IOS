import Foundation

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

    var listenClip: Bool = true
    var cameraRelayOnRunning: Bool = false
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

    init(uuid: String = UUID().uuidString, name: String = "") {
        self.uuid = uuid
        self.name = name.isEmpty ? uuid : name
    }

    var isNetworkDevice: Bool { type == Device.typeNetwork }
    var usesOpCore: Bool { isNetworkDevice && isDirectService }
    var isCameraRelayEnabled: Bool { usesOpCore && cameraRelayOnRunning }
    var isMicrophoneRelayEnabled: Bool { usesOpCore && microphoneRelayOnRunning }
    var isTempDevice: Bool { name == "----" }

    func cloned(newUuid: String = UUID().uuidString, newName: String? = nil) -> Device {
        var copy = self
        let cloned = Device(
            uuid: newUuid,
            type: copy.type,
            name: newName ?? copy.name,
            address: copy.address,
            startApp: copy.startApp,
            adbPort: copy.adbPort,
            serverPort: copy.serverPort,
            listenClip: copy.listenClip,
            cameraRelayOnRunning: copy.cameraRelayOnRunning,
            microphoneRelayOnRunning: copy.microphoneRelayOnRunning,
            microphoneRelayGainDb: copy.microphoneRelayGainDb,
            isAudio: copy.isAudio,
            maxSize: copy.maxSize,
            maxFps: copy.maxFps,
            maxVideoBit: copy.maxVideoBit,
            useH265: copy.useH265,
            fluentMode: copy.fluentMode,
            connectOnStart: copy.connectOnStart,
            isDirectService: copy.isDirectService,
            customResolutionOnConnect: copy.customResolutionOnConnect,
            wakeOnConnect: copy.wakeOnConnect,
            lightOffOnConnect: copy.lightOffOnConnect,
            showNavBarOnConnect: copy.showNavBarOnConnect,
            changeToFullOnConnect: copy.changeToFullOnConnect,
            keepWakeOnRunning: copy.keepWakeOnRunning,
            changeResolutionOnRunning: copy.changeResolutionOnRunning,
            fullToMiniOnRunning: copy.fullToMiniOnRunning,
            miniTimeoutOnRunning: copy.miniTimeoutOnRunning,
            lockOnClose: copy.lockOnClose,
            lightOnClose: copy.lightOnClose,
            reconnectOnClose: copy.reconnectOnClose,
            customResolutionWidth: copy.customResolutionWidth,
            customResolutionHeight: copy.customResolutionHeight,
            cachedBrand: copy.cachedBrand
        )
        copy = cloned
        return copy
    }

    init(
        uuid: String,
        type: Int,
        name: String,
        address: String,
        startApp: String,
        adbPort: Int,
        serverPort: Int,
        listenClip: Bool,
        cameraRelayOnRunning: Bool,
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
        self.listenClip = listenClip
        self.cameraRelayOnRunning = cameraRelayOnRunning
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
}
