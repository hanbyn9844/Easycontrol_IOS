import SwiftUI
import Darwin

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var settings = AppSettings.shared
    @State private var showIPSheet = false
    @State private var showKeySheet = false
    @State private var showLogSheet = false
    @State private var alertMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section(header: Text(L("常规", "General"))) {
                    Toggle(isOn: $settings.autoRotate) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("允许横屏旋转", "Allow Landscape Rotation"))
                            Text(L("关闭时全局锁定竖屏，横握手机也不旋转；开启后全局支持横竖屏", "Locks entire app to portrait when off; allows landscape rotation when on"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    Picker(selection: $settings.themeMode) {
                        ForEach(AppThemeMode.allCases, id: \.self) { mode in
                            Text(mode.displayTitle).tag(mode)
                        }
                    } label: {
                        Text(L("外观主题", "Appearance"))
                    }

                    Button {
                        settings.toggleLanguage()
                    } label: {
                        HStack {
                            Text(L("语言切换(中文/English)", "Language (中文/English)"))
                                .foregroundColor(.primary)
                            Spacer()
                            Text(settings.language == .zh ? "中文" : "English")
                                .foregroundColor(.secondary)
                        }
                    }

                    Picker(selection: $settings.networkRoute) {
                        ForEach(GlobalNetworkRoute.allCases, id: \.self) { route in
                            Text(route.displayTitle).tag(route)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("默认连接网络", "Default Network"))
                            Text(L("对路线设为「跟随全局」的设备生效", "Applies to devices using Follow Global"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .onChange(of: settings.networkRoute) { _, _ in
                        EndpointResolver.shared.invalidateAll()
                    }

                    Picker(selection: $settings.backgroundKeepAlive) {
                        ForEach(BackgroundKeepAliveOption.allCases, id: \.self) { option in
                            Text(option.displayTitle).tag(option)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("切后台保留连接", "Background Keep-Alive"))
                            Text(L("临时切到微信等应用时在限定时间内保持投屏不断开", "Keep connection alive for a few minutes when switching apps"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Section(header: Text(L("网络与密钥", "Network & Keys"))) {
                    Button(L("查看本机IP", "Local IP Addresses")) {
                        showIPSheet = true
                    }
                    Button(L("自定义密钥", "Custom ADB Key")) {
                        showKeySheet = true
                    }
                    Button(L("重置密钥", "Reset ADB Key"), role: .destructive) {
                        do {
                            _ = try AdbKeyPair.reset()
                            alertMessage = L("ADB 密钥已重置", "ADB keypair reset")
                        } catch {
                            alertMessage = error.localizedDescription
                        }
                    }
                    HStack {
                        Button(L("查看诊断日志", "View Diagnostic Logs")) {
                            showLogSheet = true
                        }
                        Spacer()
                        Toggle("", isOn: $settings.enableLogging)
                            .labelsHidden()
                    }
                }

                Section(header: Text(L("关于", "About"))) {
                    let versionStr = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
                    let buildNum = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
                    let buildTime = Bundle.main.infoDictionary?["BuildTime"] as? String ?? "LocalDev"
                    let buildCommit = Bundle.main.infoDictionary?["BuildCommit"] as? String ?? "dev"

                    Button {
                        UIPasteboard.general.string = "v\(versionStr) (\(buildNum)) | \(buildTime) | \(buildCommit)"
                        alertMessage = L("已复制版本与构建信息", "Copied version and build info")
                    } label: {
                        VStack(spacing: 8) {
                            HStack {
                                Text(L("版本", "Version"))
                                    .foregroundColor(.primary)
                                Spacer()
                                Text("v\(versionStr) (\(buildNum))")
                                    .foregroundColor(.secondary)
                            }
                            HStack {
                                Text(L("构建时间", "Build Time"))
                                    .foregroundColor(.primary)
                                Spacer()
                                Text(buildTime)
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.secondary)
                            }
                            HStack {
                                Text(L("构建提交", "Commit"))
                                    .foregroundColor(.primary)
                                Spacer()
                                Text(buildCommit)
                                    .font(.caption.monospaced())
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    Link(L("项目主页", "Project Homepage"), destination: URL(string: "https://github.com/hanbyn9844/Easycontrol_IOS")!)
                }
            }
            .navigationTitle(L("设置", "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭", "Close")) { dismiss() }
                }
            }
            .sheet(isPresented: $showIPSheet) {
                LocalIPView().preferredColorScheme(settings.themeMode.colorScheme)
            }
            .sheet(isPresented: $showKeySheet) {
                AdbKeyView().preferredColorScheme(settings.themeMode.colorScheme)
            }
            .sheet(isPresented: $showLogSheet) {
                DiagnosticLogView().preferredColorScheme(settings.themeMode.colorScheme)
            }
            .alert(L("提示", "Notice"), isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(alertMessage ?? "")
            }
        }
        .preferredColorScheme(settings.themeMode.colorScheme)
    }
}

struct LocalIPView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var ipv4List: [String] = []
    @State private var ipv6List: [String] = []
    @State private var copiedTip = false

    var body: some View {
        NavigationStack {
            List {
                Section(header: Text(L("IPv4 (点击复制)", "IPv4 (Tap to copy)"))) {
                    if ipv4List.isEmpty {
                        Text(L("无可用 IPv4 地址", "No IPv4 addresses"))
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(ipv4List, id: \.self) { ip in
                            Button(ip) {
                                UIPasteboard.general.string = ip
                                copiedTip = true
                            }
                            .foregroundColor(.primary)
                        }
                    }
                }
                Section(header: Text(L("IPv6 (点击复制)", "IPv6 (Tap to copy)"))) {
                    if ipv6List.isEmpty {
                        Text(L("无可用 IPv6 地址", "No IPv6 addresses"))
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(ipv6List, id: \.self) { ip in
                            Button(ip) {
                                UIPasteboard.general.string = ip
                                copiedTip = true
                            }
                            .font(.caption.monospaced())
                            .foregroundColor(.primary)
                        }
                    }
                }
            }
            .navigationTitle(L("本机 IP", "Local IP"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭", "Close")) { dismiss() }
                }
            }
            .onAppear { loadIPs() }
            .alert(L("已复制", "Copied"), isPresented: $copiedTip) {
                Button("OK", role: .cancel) {}
            }
        }
    }

    private func loadIPs() {
        var v4: [String] = []
        var v6: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let info = ptr {
            let flags = Int32(info.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_LOOPBACK) == 0
            if isUp, let addr = info.pointee.ifa_addr {
                let family = addr.pointee.sa_family
                if family == UInt8(AF_INET) || family == UInt8(AF_INET6) {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: host)
                        if family == UInt8(AF_INET) {
                            v4.append(ip)
                        } else if !ip.hasPrefix("fe80") {
                            v6.append(ip)
                        }
                    }
                }
            }
            ptr = info.pointee.ifa_next
        }
        ipv4List = Array(Set(v4)).sorted()
        ipv6List = Array(Set(v6)).sorted()
    }
}

struct AdbKeyView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var pubText = ""
    @State private var priText = ""
    @State private var errorMsg: String?

    var body: some View {
        NavigationStack {
            Form {
                Section(header: Text(L("公钥 (Base64编码)", "Public Key (Base64)"))) {
                    TextEditor(text: $pubText)
                        .font(.caption.monospaced())
                        .frame(height: 120)
                }
                Section(header: Text(L("私钥 (Base64编码)", "Private Key (Base64)"))) {
                    TextEditor(text: $priText)
                        .font(.caption.monospaced())
                        .frame(height: 160)
                }
            }
            .navigationTitle(L("自定义密钥", "ADB Key"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("取消", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("保存", "Save")) {
                        do {
                            _ = try AdbKeyPair.saveCustom(publicKeyBase64: pubText, privateKeyBase64: priText)
                            dismiss()
                        } catch {
                            errorMsg = error.localizedDescription
                        }
                    }
                }
            }
            .onAppear {
                if let kp = try? AdbKeyPair.loadOrGenerate() {
                    pubText = kp.publicKeyBase64
                    priText = kp.privateKeyBase64
                }
            }
            .alert(L("错误", "Error"), isPresented: Binding(
                get: { errorMsg != nil },
                set: { if !$0 { errorMsg = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMsg ?? "")
            }
        }
    }
}

struct DiagnosticLogView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var logger = AppLogger.shared
    @ObservedObject private var settings = AppSettings.shared
    @State private var copied = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Toggle(L("开启连接日志记录", "Enable Connection Logging"), isOn: $settings.enableLogging)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .glassEffect(.regular, in: .rect(cornerRadius: 16))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)

                ScrollView {
                    if logger.entries.isEmpty && !settings.enableLogging {
                        Text(L("日志开关当前已关闭，开启后将记录连接诊断信息。", "Logging is disabled. Turn on the switch above to record connection logs."))
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .padding(24)
                    } else {
                        Text(logger.fullText)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle(L("连接诊断日志", "Diagnostic Logs"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭", "Close")) { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(L("清空", "Clear")) {
                        logger.clear()
                    }
                    Button(copied ? L("已复制", "Copied") : L("复制", "Copy")) {
                        UIPasteboard.general.string = logger.fullText
                        copied = true
                    }
                }
            }
        }
    }
}
