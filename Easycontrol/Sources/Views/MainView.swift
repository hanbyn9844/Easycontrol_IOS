import SwiftUI

struct MainView: View {
    @ObservedObject private var store = DeviceStore.shared
    @ObservedObject private var sessionManager = SessionManager.shared
    @ObservedObject private var settings = AppSettings.shared

    @State private var showAddDevice = false
    @State private var editingDevice: Device?
    @State private var browsingDevice: Device?
    @State private var pushTargetDevice: Device?
    @State private var showSettings = false
    @State private var statusMessage: String?
    @State private var didAutoStart = false

    var body: some View {
        ZStack(alignment: .bottom) {
            AppTheme.background.ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar

                if !sessionManager.minimizedSessions.isEmpty {
                    minimizedBar
                }

                if store.devices.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        LazyVStack(spacing: 14) {
                            ForEach(store.devices) { device in
                                deviceCard(device)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 110)
                    }
                }
            }

            // Floating Add Button
            Button {
                showAddDevice = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(AppTheme.onButton)
                    .frame(width: 60, height: 60)
                    .background(AppTheme.button)
                    .clipShape(Circle())
                    .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
            }
            .padding(.bottom, 32)
        }
        .onAppear {
            if !didAutoStart {
                didAutoStart = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    for dev in store.devices where dev.connectOnStart {
                        sessionManager.startSession(for: dev)
                    }
                }
            }
        }
        .sheet(isPresented: $showAddDevice) {
            DeviceDetailView()
        }
        .sheet(item: $editingDevice) { dev in
            DeviceDetailView(existing: dev)
        }
        .sheet(item: $browsingDevice) { dev in
            RemoteFilesView(device: dev)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .sheet(item: $pushTargetDevice) { dev in
            DocumentPicker { url in
                pushFile(url: url, to: dev)
            }
        }
        .fullScreenCover(item: Binding(
            get: { sessionManager.activeSession },
            set: { newVal in
                if newVal == nil {
                    sessionManager.activeSessionId = nil
                }
            }
        )) { session in
            RemoteControlView(session: session)
        }
        .alert(L("提示", "Notice"), isPresented: Binding(
            get: { statusMessage != nil },
            set: { if !$0 { statusMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(statusMessage ?? "")
        }
    }

    private var headerBar: some View {
        HStack {
            Text(L("天鹰云控", "Easycontrol"))
                .font(.system(size: 26, weight: .bold))
                .foregroundColor(AppTheme.onBackground)
            Spacer()
            Button {
                showSettings = true
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(AppTheme.onBackground)
                    .frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var minimizedBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(sessionManager.minimizedSessions) { session in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 8, height: 8)
                        Text(session.device.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(.white)
                        Button {
                            session.close(userInitiated: true)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.bold())
                                .foregroundColor(.white.opacity(0.7))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(AppTheme.button)
                    .cornerRadius(20)
                    .onTapGesture {
                        sessionManager.restoreSession(uuid: session.id)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "iphone.and.arrow.forward")
                .font(.system(size: 48))
                .foregroundColor(AppTheme.onBackgroundSecond.opacity(0.5))
            Text(L("点击下方 + 添加远程设备", "Tap + below to add a device"))
                .font(.subheadline)
                .foregroundColor(AppTheme.onBackgroundSecond)
            Spacer()
        }
    }

    private func deviceCard(_ device: Device) -> some View {
        let colors = AppTheme.badgeColors(for: device.uuid)
        return HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(colors.bg)
                    .frame(width: 50, height: 50)
                Image(systemName: AppTheme.brandSymbol(for: device.cachedBrand))
                    .font(.system(size: 22, weight: .medium))
                    .foregroundColor(colors.fg)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(device.name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(AppTheme.onCardBackground)
                        .lineLimit(1)

                    if let brandLabel = AppTheme.brandDisplayLabel(for: device.cachedBrand) {
                        Text(brandLabel)
                            .font(.caption2.weight(.medium))
                            .foregroundColor(colors.fg)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(colors.bg)
                            .cornerRadius(6)
                    }
                }

                HStack(spacing: 6) {
                    Text(device.usesOpCore ? L("直连", "Direct") : "ADB")
                        .font(.caption.weight(.medium))
                        .foregroundColor(AppTheme.onCardBackgroundSecond)
                    Text("·")
                        .foregroundColor(AppTheme.onCardBackgroundSecond)
                    Text("\(device.address):\(String(device.usesOpCore ? device.serverPort : device.adbPort))")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(AppTheme.onCardBackgroundSecond)
                        .lineLimit(1)

                    if device.isCameraRelayEnabled {
                        Image(systemName: "video.fill")
                            .font(.caption2)
                            .foregroundColor(colors.fg)
                    }
                    if device.isMicrophoneRelayEnabled {
                        Image(systemName: "mic.fill")
                            .font(.caption2)
                            .foregroundColor(colors.fg)
                    }
                }
            }

            Spacer()

            Button {
                editingDevice = device
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16))
                    .foregroundColor(AppTheme.onCardBackgroundSecond)
                    .frame(width: 36, height: 36)
            }
        }
        .padding(14)
        .background(AppTheme.cardBackground)
        .cornerRadius(16)
        .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
        .contentShape(Rectangle())
        .onTapGesture {
            sessionManager.startSession(for: device)
        }
        .contextMenu {
            Button {
                editingDevice = device
            } label: {
                Label(L("修改", "Edit"), systemImage: "pencil")
            }
            Button {
                let copy = device.cloned(newName: "\(device.name)\(L("（副本）", " (Copy)"))")
                store.upsert(copy)
            } label: {
                Label(L("克隆", "Clone"), systemImage: "doc.on.doc")
            }
            Button {
                resetResolution(device)
            } label: {
                Label(L("恢复分辨率", "Reset Resolution"), systemImage: "arrow.uturn.backward")
            }
            Button {
                browsingDevice = device
            } label: {
                Label(L("浏览文件", "Browse Files"), systemImage: "folder")
            }
            Button {
                pushTargetDevice = device
            } label: {
                Label(L("发送文件", "Send File"), systemImage: "paperplane")
            }
            Divider()
            Button(role: .destructive) {
                store.delete(device)
            } label: {
                Label(L("删除", "Delete"), systemImage: "trash")
            }
        }
    }

    private func resetResolution(_ device: Device) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try DeviceOperations(device: device).resetResolution()
                Task { @MainActor in statusMessage = L("已发送恢复分辨率指令", "Resolution reset sent") }
            } catch {
                Task { @MainActor in statusMessage = error.localizedDescription }
            }
        }
    }

    private func pushFile(url: URL, to device: Device) {
        guard url.startAccessingSecurityScopedResource() else { return }
        defer { url.stopAccessingSecurityScopedResource() }
        guard let data = try? Data(contentsOf: url) else { return }
        let fileName = url.lastPathComponent
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try DeviceOperations(device: device).pushFile(data: data, fileName: fileName)
                Task { @MainActor in statusMessage = L("文件已发送到 /sdcard/Download/Easycontrol/", "Sent to /sdcard/Download/Easycontrol/") }
            } catch {
                Task { @MainActor in statusMessage = error.localizedDescription }
            }
        }
    }
}
