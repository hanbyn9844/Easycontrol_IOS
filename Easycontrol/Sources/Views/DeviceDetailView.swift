import SwiftUI

struct DeviceDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = DeviceStore.shared
    @ObservedObject private var settings = AppSettings.shared

    let isNew: Bool
    @State private var device: Device
    @State private var wanPortText: String
    @State private var wanAdbPortText: String
    @State private var lanPortText: String
    @State private var lanAdbPortText: String
    @State private var customWText: String
    @State private var customHText: String
    @State private var showAppPicker = false
    @State private var launcherApps: [String] = []
    @State private var appSearchText = ""
    @State private var isLoadingApps = false
    @State private var alertMessage: String?

    init(existing: Device? = nil, cloneFrom: Device? = nil) {
        if let cloneFrom {
            self.isNew = true
            let cloned = cloneFrom.cloned(newName: "\(cloneFrom.name)\(L("（副本）", " (Copy)"))")
            _device = State(initialValue: cloned)
            _wanPortText = State(initialValue: String(cloned.isDirectService ? cloned.serverPort : cloned.adbPort))
            _wanAdbPortText = State(initialValue: String(cloned.adbPort))
            _lanPortText = State(initialValue: String(cloned.isDirectService ? cloned.lanServerPort : cloned.lanAdbPort))
            _lanAdbPortText = State(initialValue: String(cloned.lanAdbPort))
            _customWText = State(initialValue: String(cloned.customResolutionWidth))
            _customHText = State(initialValue: String(cloned.customResolutionHeight))
        } else if let existing {
            self.isNew = false
            _device = State(initialValue: existing)
            _wanPortText = State(initialValue: String(existing.isDirectService ? existing.serverPort : existing.adbPort))
            _wanAdbPortText = State(initialValue: String(existing.adbPort))
            _lanPortText = State(initialValue: String(existing.isDirectService ? existing.lanServerPort : existing.lanAdbPort))
            _lanAdbPortText = State(initialValue: String(existing.lanAdbPort))
            _customWText = State(initialValue: String(existing.customResolutionWidth))
            _customHText = State(initialValue: String(existing.customResolutionHeight))
        } else {
            self.isNew = true
            let letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
            let suffix = String((0..<6).map { _ in letters.randomElement()! })
            let fresh = Device(name: L("设备 \(suffix)", "Device \(suffix)"))
            _device = State(initialValue: fresh)
            _wanPortText = State(initialValue: String(Device.defaultOpCorePort))
            _wanAdbPortText = State(initialValue: String(Device.defaultAdbPort))
            _lanPortText = State(initialValue: String(Device.defaultOpCorePort))
            _lanAdbPortText = State(initialValue: String(Device.defaultAdbPort))
            _customWText = State(initialValue: String(fresh.customResolutionWidth))
            _customHText = State(initialValue: String(fresh.customResolutionHeight))
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(header: Text(L("基本信息", "Basic Info"))) {
                    TextField(L("设备名称（留空自动生成）", "Device Name"), text: $device.name)

                    Picker(L("连接类型", "Connection Type"), selection: $device.isDirectService) {
                        Text(L("直连", "Direct")).tag(true)
                        Text("ADB").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: device.isDirectService) { oldIsDirect, newIsDirect in
                        flushPortsToModel(isDirect: oldIsDirect)
                        wanPortText = String(newIsDirect ? device.serverPort : device.adbPort)
                        wanAdbPortText = String(device.adbPort)
                        lanPortText = String(newIsDirect ? device.lanServerPort : device.lanAdbPort)
                        lanAdbPortText = String(device.lanAdbPort)
                    }

                    HStack {
                        Text(L("单应用投屏", "Single App"))
                        TextField(L("为空则镜像投屏", "Empty for mirror"), text: $device.startApp)
                            .multilineTextAlignment(.trailing)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        if !device.startApp.isEmpty {
                            Button {
                                device.startApp = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        Button {
                            lookupLauncherApps()
                        } label: {
                            if isLoadingApps {
                                ProgressView().controlSize(.small)
                            } else {
                                Text(L("查找", "Find"))
                            }
                        }
                        .buttonStyle(.glass)
                        .disabled((!device.hasWan && !device.hasLan) || isLoadingApps)
                    }
                }

                Section(
                    header: Text(L("外网与内网配置", "WAN & LAN Configuration")),
                    footer: Text(L("同时填写外网和内网地址时，自动模式会先快速探测内网（约 0.5 秒），可达即走内网，否则自动切外网；仅需一种方式时填写对应地址即可。", "When both are configured, Auto probes LAN (~0.5s) first and falls back to WAN."))
                ) {
                    Picker(L("连接路线", "Route Mode"), selection: $device.routeMode) {
                        ForEach(DeviceRouteMode.allCases, id: \.self) { mode in
                            Text(mode.displayTitle).tag(mode)
                        }
                    }

                    HStack {
                        Text(L("外网地址", "WAN Host"))
                            .frame(width: 76, alignment: .leading)
                        TextField(L("域名或公网 IP（选填）", "Domain / Public IP"), text: $device.address)
                            .keyboardType(.URL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }

                    HStack {
                        Text(device.isDirectService ? L("外网直连端口", "WAN Direct Port") : L("外网 ADB 端口", "WAN ADB Port"))
                        Spacer()
                        TextField(device.isDirectService ? "35992" : "35991", text: $wanPortText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }

                    if device.isDirectService {
                        HStack {
                            Text(L("外网 ADB 辅助端口", "WAN ADB Aux Port"))
                                .font(.subheadline)
                            Spacer()
                            TextField("35991", text: $wanAdbPortText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 90)
                        }
                    }

                    HStack {
                        Text(L("内网地址", "LAN Host"))
                            .frame(width: 76, alignment: .leading)
                        TextField(L("局域网 IP（选填，如 192.168.1.50）", "LAN IP (optional)"), text: $device.lanAddress)
                            .keyboardType(.URL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }

                    HStack {
                        Text(device.isDirectService ? L("内网直连端口", "LAN Direct Port") : L("内网 ADB 端口", "LAN ADB Port"))
                        Spacer()
                        TextField(device.isDirectService ? "35992" : "35991", text: $lanPortText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }

                    if device.isDirectService {
                        HStack {
                            Text(L("内网 ADB 辅助端口", "LAN ADB Aux Port"))
                                .font(.subheadline)
                            Spacer()
                            TextField("35991", text: $lanAdbPortText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 90)
                        }
                    }

                    if device.hasWan || device.hasLan {
                        Button {
                            swapWanLan()
                        } label: {
                            Label(L("对调外网与内网配置", "Swap WAN & LAN"), systemImage: "arrow.up.arrow.down")
                        }
                    }
                }

                Section(header: Text(L("参数", "Parameters"))) {
                    Toggle(isOn: $device.isAudio) {
                        VStack(alignment: .leading) {
                            Text(L("音频", "Audio"))
                            Text(L("被控端需要安卓12之上", "Requires Android 12+")).font(.caption).foregroundColor(.secondary)
                        }
                    }

                    Picker(L("最大大小", "Max Size"), selection: $device.maxSize) {
                        ForEach([2560, 1920, 1600, 1280, 1024, 800], id: \.self) { val in
                            Text("\(val)").tag(val)
                        }
                    }

                    Picker(L("最大帧率", "Max FPS"), selection: $device.maxFps) {
                        ForEach([90, 60, 40, 30, 20, 10], id: \.self) { val in
                            Text("\(val) fps").tag(val)
                        }
                    }

                    Picker(L("最大码率", "Max Bitrate"), selection: $device.maxVideoBit) {
                        ForEach([12, 8, 4, 2, 1], id: \.self) { val in
                            Text("\(val) Mbps").tag(val)
                        }
                    }

                    Toggle(isOn: $device.fluentMode) {
                        VStack(alignment: .leading) {
                            Text(L("流畅模式", "Fluent Mode"))
                            Text(L("弱网下按 720p/30fps/2Mbps 封顶", "Cap at 720p/30fps/2Mbps on slow networks")).font(.caption).foregroundColor(.secondary)
                        }
                    }

                    Toggle(isOn: $device.useH265) {
                        VStack(alignment: .leading) {
                            Text(L("使用 H265", "Use H.265"))
                            Text(L("体积小延迟低，异常可尝试关闭", "Smaller & lower latency")).font(.caption).foregroundColor(.secondary)
                        }
                    }

                    Toggle(L("软件启动时打开", "Auto-connect on Launch"), isOn: $device.connectOnStart)
                }

                Section(header: Text(L("连接时操作", "On Connect"))) {
                    Toggle(L("连接时修改分辨率", "Custom Resolution"), isOn: $device.customResolutionOnConnect)
                    if device.customResolutionOnConnect {
                        HStack {
                            Text(L("宽 × 高", "Width × Height"))
                            Spacer()
                            TextField("1080", text: $customWText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 70)
                            Text("×")
                            TextField("2400", text: $customHText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 70)
                        }
                    }
                    Toggle(L("连接时自动唤醒", "Wake on Connect"), isOn: $device.wakeOnConnect)
                    Toggle(L("连接时关闭背光", "Screen Off on Connect"), isOn: $device.lightOffOnConnect)
                    Toggle(L("打开导航栏显示", "Show Navigation Bar"), isOn: $device.showNavBarOnConnect)
                    Toggle(
                        L("窗口模式启动", "Launch in Floating Window"),
                        isOn: Binding(
                            get: { !device.changeToFullOnConnect },
                            set: { device.changeToFullOnConnect = !$0 }
                        )
                    )
                }

                Section(header: Text(L("运行时操作", "While Running"))) {
                    Toggle(L("被控端保持唤醒", "Keep Remote Awake"), isOn: $device.keepWakeOnRunning)
                    Toggle(L("自适应分辨率", "Adaptive Resolution"), isOn: $device.changeResolutionOnRunning)
                    Toggle(L("监听剪切板", "Sync Clipboard"), isOn: $device.listenClip)
                    if device.isDirectService {
                        Toggle(L("摄像头按需转发", "Camera Relay on Demand"), isOn: $device.cameraRelayOnRunning)
                        if device.cameraRelayOnRunning {
                            Picker(L("摄像头转发画质", "Camera Quality"), selection: $device.cameraRelayQuality) {
                                ForEach(CameraRelayQuality.allCases, id: \.self) { q in
                                    Text(q.displayTitle).tag(q)
                                }
                            }
                        }
                        Toggle(L("麦克风按需转发", "Microphone Relay on Demand"), isOn: $device.microphoneRelayOnRunning)
                        if device.microphoneRelayOnRunning {
                            Stepper(
                                value: $device.microphoneRelayGainDb,
                                in: -12...12,
                                step: 1
                            ) {
                                Text("\(L("麦克风转发音量", "Mic Gain")): \(device.microphoneRelayGainDb) dB")
                            }
                        }
                    }
                }

                Section(header: Text(L("断开时操作", "On Disconnect"))) {
                    Toggle(L("断开时锁定", "Lock on Close"), isOn: $device.lockOnClose)
                    Toggle(L("断开时恢复背光", "Restore Backlight on Close"), isOn: $device.lightOnClose)
                    Toggle(L("自动重连", "Auto Reconnect"), isOn: $device.reconnectOnClose)
                }
            }
            .navigationTitle(isNew ? L("新增设备", "Add Device") : L("编辑设备", "Edit Device"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("取消", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("保存", "Save")) { saveDevice() }
                }
            }
            .alert(item: Binding(
                get: { alertMessage.map { AlertItem(message: $0) } },
                set: { _ in alertMessage = nil }
            )) { item in
                Alert(title: Text(L("提示", "Notice")), message: Text(item.message), dismissButton: .default(Text("OK")))
            }
            .sheet(isPresented: $showAppPicker) {
                NavigationStack {
                    let filtered = appSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? launcherApps
                        : launcherApps.filter { $0.localizedCaseInsensitiveContains(appSearchText) }
                    List {
                        Button {
                            device.startApp = ""
                            showAppPicker = false
                        } label: {
                            Label(L("清空（恢复镜像投屏）", "Clear (Mirror Screen)"), systemImage: "rectangle.dashed")
                                .foregroundColor(.blue)
                        }
                        ForEach(filtered, id: \.self) { pkg in
                            Button {
                                device.startApp = pkg
                                showAppPicker = false
                            } label: {
                                HStack {
                                    Text(pkg).foregroundColor(.primary)
                                    Spacer()
                                    if device.startApp == pkg {
                                        Image(systemName: "checkmark").foregroundColor(.accentColor)
                                    }
                                }
                            }
                        }
                    }
                    .searchable(text: $appSearchText, prompt: L("搜索包名…", "Search package…"))
                    .navigationTitle(L("选择应用", "Select App"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(L("关闭", "Close")) { showAppPicker = false }
                        }
                    }
                }
            }
        }
    }

    private func flushPortsToModel(isDirect: Bool) {
        if isDirect {
            if let p = Int(wanPortText), p >= 1, p <= 65535 { device.serverPort = p }
            if let ap = Int(wanAdbPortText), ap >= 1, ap <= 65535 { device.adbPort = ap }
            if let lp = Int(lanPortText), lp >= 1, lp <= 65535 { device.lanServerPort = lp }
            if let lap = Int(lanAdbPortText), lap >= 1, lap <= 65535 { device.lanAdbPort = lap }
        } else {
            if let p = Int(wanPortText), p >= 1, p <= 65535 { device.adbPort = p }
            if let lp = Int(lanPortText), lp >= 1, lp <= 65535 { device.lanAdbPort = lp }
        }
    }

    private func swapWanLan() {
        flushPortsToModel(isDirect: device.isDirectService)
        let oldAddr = device.address
        let oldSP = device.serverPort
        let oldAP = device.adbPort
        device.address = device.lanAddress
        device.serverPort = device.lanServerPort
        device.adbPort = device.lanAdbPort
        device.lanAddress = oldAddr
        device.lanServerPort = oldSP
        device.lanAdbPort = oldAP

        wanPortText = String(device.isDirectService ? device.serverPort : device.adbPort)
        wanAdbPortText = String(device.adbPort)
        lanPortText = String(device.isDirectService ? device.lanServerPort : device.lanAdbPort)
        lanAdbPortText = String(device.lanAdbPort)
    }

    private func applyValidatedInputs(into target: inout Device) throws {
        let wanAddr = target.address.trimmingCharacters(in: .whitespacesAndNewlines)
        let lanAddr = target.lanAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanAddr.isEmpty || !lanAddr.isEmpty else {
            throw ValidationError(L("外网地址和内网地址不能同时为空", "Enter at least a WAN or LAN address"))
        }
        guard let wanPort = Int(wanPortText), wanPort >= 1, wanPort <= 65535,
              let lanPort = Int(lanPortText), lanPort >= 1, lanPort <= 65535 else {
            throw ValidationError(L("请输入 1 到 65535 的端口", "Enter a valid port (1-65535)"))
        }
        target.address = wanAddr
        target.lanAddress = lanAddr
        if target.isDirectService {
            target.serverPort = wanPort
            target.lanServerPort = lanPort
            if let wanAdb = Int(wanAdbPortText), wanAdb >= 1, wanAdb <= 65535 {
                target.adbPort = wanAdb
            }
            if let lanAdb = Int(lanAdbPortText), lanAdb >= 1, lanAdb <= 65535 {
                target.lanAdbPort = lanAdb
            }
        } else {
            target.adbPort = wanPort
            target.lanAdbPort = lanPort
        }
    }

    private func saveDevice() {
        do {
            try applyValidatedInputs(into: &device)
        } catch {
            alertMessage = error.localizedDescription
            return
        }
        if device.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            device.name = device.hasWan ? device.address : device.lanAddress
        }
        if let w = Int(customWText), w > 100 { device.customResolutionWidth = w }
        if let h = Int(customHText), h > 100 { device.customResolutionHeight = h }

        EndpointResolver.shared.invalidate(uuid: device.uuid)
        store.upsert(device)
        dismiss()
    }

    private func lookupLauncherApps() {
        var target = device
        do {
            try applyValidatedInputs(into: &target)
        } catch {
            alertMessage = error.localizedDescription
            return
        }

        isLoadingApps = true
        appSearchText = ""
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let apps = try DeviceOperations(device: target).listLauncherPackages()
                Task { @MainActor in
                    isLoadingApps = false
                    launcherApps = apps
                    if apps.isEmpty {
                        alertMessage = L("被控设备上没有可启动的应用", "No launcher apps found")
                    } else {
                        showAppPicker = true
                    }
                }
            } catch {
                Task { @MainActor in
                    isLoadingApps = false
                    alertMessage = L("无法读取应用列表，请检查设备连接", "Failed to list apps: \(error.localizedDescription)")
                }
            }
        }
    }
}

private struct ValidationError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

private struct AlertItem: Identifiable {
    let id = UUID()
    let message: String
}
