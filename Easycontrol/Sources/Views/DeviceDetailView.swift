import SwiftUI

struct DeviceDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = DeviceStore.shared
    @ObservedObject private var settings = AppSettings.shared

    let isNew: Bool
    @State private var device: Device
    @State private var portText: String
    @State private var fallbackAdbPortText: String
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
            _portText = State(initialValue: String(cloned.isDirectService ? cloned.serverPort : cloned.adbPort))
            _fallbackAdbPortText = State(initialValue: String(cloned.adbPort))
            _customWText = State(initialValue: String(cloned.customResolutionWidth))
            _customHText = State(initialValue: String(cloned.customResolutionHeight))
        } else if let existing {
            self.isNew = false
            _device = State(initialValue: existing)
            _portText = State(initialValue: String(existing.isDirectService ? existing.serverPort : existing.adbPort))
            _fallbackAdbPortText = State(initialValue: String(existing.adbPort))
            _customWText = State(initialValue: String(existing.customResolutionWidth))
            _customHText = State(initialValue: String(existing.customResolutionHeight))
        } else {
            self.isNew = true
            let letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
            let suffix = String((0..<6).map { _ in letters.randomElement()! })
            let fresh = Device(name: L("设备 \(suffix)", "Device \(suffix)"))
            _device = State(initialValue: fresh)
            _portText = State(initialValue: String(Device.defaultOpCorePort))
            _fallbackAdbPortText = State(initialValue: String(Device.defaultAdbPort))
            _customWText = State(initialValue: String(fresh.customResolutionWidth))
            _customHText = State(initialValue: String(fresh.customResolutionHeight))
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(header: Text(L("基本信息", "Basic Info"))) {
                    TextField(L("设备名称（留空自动生成）", "Device Name"), text: $device.name)

                    TextField(L("地址（IPv4/IPv6/域名）", "Address (IP / Hostname)"), text: $device.address)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    Picker(L("连接类型", "Connection Type"), selection: $device.isDirectService) {
                        Text(L("直连", "Direct")).tag(true)
                        Text("ADB").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: device.isDirectService) { _, isDirect in
                        let p = isDirect ? device.serverPort : device.adbPort
                        portText = String(p)
                    }

                    HStack {
                        Text(device.isDirectService ? L("直连端口", "Direct Port") : L("ADB 端口", "ADB Port"))
                        Spacer()
                        TextField(device.isDirectService ? "35992" : "35991", text: $portText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }

                    if device.isDirectService {
                        HStack {
                            Text(L("ADB 辅助端口（文件/应用）", "ADB Aux Port"))
                                .font(.subheadline)
                            Spacer()
                            TextField("35991", text: $fallbackAdbPortText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 90)
                        }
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
                        .buttonStyle(.bordered)
                        .disabled(device.address.trimmingCharacters(in: .whitespaces).isEmpty || isLoadingApps)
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
                    Toggle(L("默认全屏启动", "Start Fullscreen"), isOn: $device.changeToFullOnConnect)
                }

                Section(header: Text(L("运行时操作", "While Running"))) {
                    Toggle(L("被控端保持唤醒", "Keep Remote Awake"), isOn: $device.keepWakeOnRunning)
                    Toggle(L("自适应分辨率", "Adaptive Resolution"), isOn: $device.changeResolutionOnRunning)
                    Toggle(L("监听剪切板", "Sync Clipboard"), isOn: $device.listenClip)
                    if device.isDirectService {
                        Toggle(L("摄像头按需转发", "Camera Relay on Demand"), isOn: $device.cameraRelayOnRunning)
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

    private func saveDevice() {
        let addr = device.address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !addr.isEmpty else {
            alertMessage = L("地址不能为空", "Address cannot be empty")
            return
        }
        guard let port = Int(portText), port >= 1, port <= 65535 else {
            alertMessage = L("请输入 1 到 65535 的端口", "Enter a valid port (1-65535)")
            return
        }
        device.address = addr
        if device.isDirectService {
            device.serverPort = port
            if let adbP = Int(fallbackAdbPortText), adbP >= 1, adbP <= 65535 {
                device.adbPort = adbP
            }
        } else {
            device.adbPort = port
        }
        if device.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            device.name = addr
        }
        if let w = Int(customWText), w > 100 { device.customResolutionWidth = w }
        if let h = Int(customHText), h > 100 { device.customResolutionHeight = h }

        store.upsert(device)
        dismiss()
    }

    private func lookupLauncherApps() {
        guard let port = Int(portText), port >= 1, port <= 65535 else { return }
        var target = device
        target.address = device.address.trimmingCharacters(in: .whitespacesAndNewlines)
        if target.isDirectService {
            target.serverPort = port
            if let adbP = Int(fallbackAdbPortText), adbP >= 1, adbP <= 65535 {
                target.adbPort = adbP
            }
        } else {
            target.adbPort = port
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

private struct AlertItem: Identifiable {
    let id = UUID()
    let message: String
}
