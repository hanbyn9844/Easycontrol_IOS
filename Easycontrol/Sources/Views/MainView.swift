import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct MainView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var store = DeviceStore.shared
    @ObservedObject private var sessionManager = SessionManager.shared
    @ObservedObject private var settings = AppSettings.shared

    @State private var showAddDevice = false
    @State private var editingDevice: Device?
    @State private var cloningDevice: Device?
    @State private var actionMenuDevice: Device?
    @State private var actionMenuAnchor: CGPoint = .zero
    @State private var browsingDevice: Device?
    @State private var pushTargetDevice: Device?
    @State private var draggingDeviceId: String?
    @State private var showSettings = false
    @State private var statusMessage: String?
    @State private var isOperating = false
    @State private var uploadingName: String?
    @State private var uploadProgress: Double = 0
    @State private var uploadToken: TransferToken?
    @State private var didAutoStart = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                adaptiveBackground
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    headerBar

                    if !sessionManager.minimizedSessions.isEmpty {
                        minimizedBar
                    }

                    if store.devices.isEmpty {
                        emptyState
                    } else {
                        List {
                            ForEach(store.devices) { device in
                                deviceCard(device)
                                    .listRowBackground(Color.clear)
                                    .listRowSeparator(.hidden)
                                    .listRowInsets(EdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16))
                                    .onDrop(
                                        of: [.text],
                                        delegate: DeviceCardDropDelegate(
                                            targetUuid: device.uuid,
                                            onEnter: { targetUuid in
                                                guard let draggingId = draggingDeviceId,
                                                      draggingId != targetUuid,
                                                      let fromIndex = store.devices.firstIndex(where: { $0.uuid == draggingId }),
                                                      let toIndex = store.devices.firstIndex(where: { $0.uuid == targetUuid }) else {
                                                    return
                                                }
                                                withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                                                    store.move(
                                                        from: IndexSet(integer: fromIndex),
                                                        to: toIndex > fromIndex ? toIndex + 1 : toIndex
                                                    )
                                                }
                                            },
                                            onFinish: {
                                                draggingDeviceId = nil
                                            }
                                        )
                                    )
                                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                        Button(role: .destructive) {
                                            store.delete(device)
                                        } label: {
                                            Label(L("删除", "Delete"), systemImage: "trash")
                                        }

                                        Button {
                                            editingDevice = device
                                        } label: {
                                            Label(L("设置", "Settings"), systemImage: "slider.horizontal.3")
                                        }
                                        .tint(.blue)
                                    }
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                        .safeAreaInset(edge: .bottom) {
                            Color.clear.frame(height: 96)
                        }
                    }
                }

                // Floating Add Button
                Button {
                    showAddDevice = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 24, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
                .padding(.bottom, 32)

                // Android-style Long-Press Device Action Dialog positioned at press point
                if let target = actionMenuDevice {
                    Color.black.opacity(0.32)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(.easeOut(duration: 0.16)) {
                                actionMenuDevice = nil
                            }
                        }

                    let menuWidth = min(340, max(280, geo.size.width - 28))
                    let menuHeight: CGFloat = 248
                    let localAnchor = CGPoint(
                        x: actionMenuAnchor.x - geo.safeAreaInsets.leading,
                        y: actionMenuAnchor.y - geo.safeAreaInsets.top
                    )
                    let pos = clampedMenuPosition(
                        anchor: localAnchor,
                        menuSize: CGSize(width: menuWidth, height: menuHeight),
                        containerSize: geo.size
                    )

                    androidActionDialog(for: target, width: menuWidth)
                        .position(x: pos.x, y: pos.y)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }

                if let fileName = uploadingName {
                    Color.black.opacity(0.32).ignoresSafeArea()
                    VStack(spacing: 12) {
                        Text(L("正在发送文件", "Sending File"))
                            .font(.headline)
                            .foregroundColor(AppTheme.onCardBackground)
                        Text(fileName)
                            .font(.caption)
                            .foregroundColor(AppTheme.onCardBackgroundSecond)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        ProgressView(value: uploadProgress)
                            .progressViewStyle(.linear)
                        Text("\(Int(uploadProgress * 100))%")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(AppTheme.onCardBackgroundSecond)
                        Button(L("取消发送", "Cancel")) {
                            uploadToken?.cancel()
                            uploadingName = nil
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(AppTheme.alert)
                        .buttonStyle(.glass)
                        .padding(.top, 4)
                    }
                    .padding(22)
                    .frame(width: 268)
                    .glassEffect(.regular, in: .rect(cornerRadius: 24))
                    .shadow(color: .black.opacity(0.18), radius: 16)
                } else if isOperating {
                    Color.black.opacity(0.28).ignoresSafeArea()
                    ProgressView()
                        .padding(26)
                        .glassEffect(.regular, in: .rect(cornerRadius: 20))
                }
            }
            .animation(.spring(response: 0.24, dampingFraction: 0.84), value: actionMenuDevice?.uuid)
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
        .sheet(item: $cloningDevice) { dev in
            DeviceDetailView(cloneFrom: dev)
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
        .fullScreenCover(isPresented: Binding(
            get: { sessionManager.activeSession != nil },
            set: { presented in
                if !presented {
                    sessionManager.activeSessionId = nil
                }
            }
        )) {
            if let session = sessionManager.activeSession {
                RemoteControlView(session: session)
                    .id(session.id)
            }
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

    private func clampedMenuPosition(
        anchor: CGPoint,
        menuSize: CGSize,
        containerSize: CGSize
    ) -> CGPoint {
        // Horizontally centered on screen
        let x = containerSize.width / 2
        let halfH = menuSize.height / 2
        let margin: CGFloat = 16
        let clearance: CGFloat = 46

        let topBound = halfH + margin
        let bottomBound = max(topBound, containerSize.height - halfH - margin)
        // Pop below or above finger with generous clearance so finger never blocks the menu
        let belowCenterY = anchor.y + clearance + halfH
        let aboveCenterY = anchor.y - clearance - halfH
        let rawY: CGFloat
        if belowCenterY <= bottomBound {
            rawY = belowCenterY
        } else if aboveCenterY >= topBound {
            rawY = aboveCenterY
        } else {
            rawY = (containerSize.height - anchor.y) > anchor.y ? belowCenterY : aboveCenterY
        }
        let y = min(max(topBound, rawY), bottomBound)
        return CGPoint(x: x, y: y)
    }

    private var adaptiveBackground: some View {
        let isDark = colorScheme == .dark
        return ZStack {
            LinearGradient(
                colors: isDark
                    ? [Color(hex: 0x060A14), Color(hex: 0x04070F), Color(hex: 0x020308)]
                    : [Color(hex: 0xECF3FC), Color(hex: 0xF5F7FC), Color(hex: 0xEAEFFA)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    Color(hex: isDark ? 0x2563EB : 0x60A5FA).opacity(isDark ? 0.28 : 0.24),
                    Color.clear
                ],
                center: .topTrailing,
                startRadius: 16,
                endRadius: 380
            )

            RadialGradient(
                colors: [
                    Color(hex: isDark ? 0x6366F1 : 0x818CF8).opacity(isDark ? 0.20 : 0.16),
                    Color.clear
                ],
                center: .leading,
                startRadius: 20,
                endRadius: 340
            )

            RadialGradient(
                colors: [
                    Color(hex: isDark ? 0x0EA5E9 : 0x38BDF8).opacity(isDark ? 0.15 : 0.14),
                    Color.clear
                ],
                center: .bottomTrailing,
                startRadius: 10,
                endRadius: 320
            )
        }
    }

    private var headerBar: some View {
        HStack {
            Text(L("天鹰云控", "Easycontrol"))
                .font(.system(size: 26, weight: .bold))
                .foregroundColor(AppTheme.onBackground)
            Spacer()
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Menu {
                        ForEach(GlobalNetworkRoute.allCases, id: \.self) { route in
                            Button {
                                settings.networkRoute = route
                                EndpointResolver.shared.invalidateAll()
                            } label: {
                                if settings.networkRoute == route {
                                    Label(route.displayTitle, systemImage: "checkmark")
                                } else {
                                    Label(route.displayTitle, systemImage: route.systemImage)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: settings.networkRoute.systemImage)
                                .font(.system(size: 12, weight: .semibold))
                            Text(settings.networkRoute.shortTitle)
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 4)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)

                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 17, weight: .semibold))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var minimizedBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    ForEach(sessionManager.minimizedSessions) { session in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 8, height: 8)
                            Text(session.displayTitle)
                                .font(.subheadline.weight(.medium))
                                .foregroundColor(AppTheme.onBackground)
                            Button {
                                session.close(userInitiated: true)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption.bold())
                                    .foregroundColor(AppTheme.onBackgroundSecond)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .glassEffect(.regular, in: .capsule)
                        .contentShape(Capsule())
                        .onTapGesture {
                            sessionManager.restoreSession(uuid: session.id)
                        }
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

                    if !device.startApp.isEmpty {
                        Text(device.startApp)
                            .font(.caption2.weight(.medium))
                            .foregroundColor(colors.fg)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(colors.bg)
                            .cornerRadius(6)
                            .lineLimit(1)
                    }
                }

                HStack(spacing: 6) {
                    Text(device.usesOpCore ? L("直连", "Direct") : "ADB")
                        .font(.caption.weight(.medium))
                        .foregroundColor(AppTheme.onCardBackgroundSecond)
                    Text("·")
                        .foregroundColor(AppTheme.onCardBackgroundSecond)
                    Text(device.cardEndpointSummary(global: settings.networkRoute))
                        .font(.caption.monospacedDigit())
                        .foregroundColor(AppTheme.onCardBackgroundSecond)
                        .lineLimit(1)
                        .truncationMode(.middle)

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
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onDrag {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                draggingDeviceId = device.uuid
                return NSItemProvider(object: device.uuid as NSString)
            } preview: {
                HStack(spacing: 8) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 14, weight: .semibold))
                    Text(device.name)
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundColor(AppTheme.onCardBackground)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
            }
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .shadow(color: .black.opacity(0.06), radius: 8, y: 3)
        .overlay(
            CardTouchOverlay(
                trailingPassthroughWidth: 54,
                onTap: {
                    sessionManager.startSession(for: device)
                },
                onLongPress: { globalPt in
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    actionMenuAnchor = globalPt
                    actionMenuDevice = device
                }
            )
        )
    }

    private func androidActionDialog(for device: Device, width: CGFloat) -> some View {
        VStack(spacing: 16) {
            Text(device.name)
                .font(.headline)
                .foregroundColor(AppTheme.onCardBackground)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .center)

            GlassEffectContainer(spacing: 14) {
                VStack(spacing: 14) {
                    HStack(spacing: 14) {
                        androidActionButton(title: L("克隆", "Clone"), icon: "doc.on.doc") {
                            actionMenuDevice = nil
                            cloningDevice = device
                        }
                        androidActionButton(title: L("浏览", "Browse"), icon: "folder") {
                            actionMenuDevice = nil
                            browsingDevice = device
                        }
                    }
                    HStack(spacing: 14) {
                        androidActionButton(title: L("发送", "Send"), icon: "paperplane") {
                            actionMenuDevice = nil
                            pushTargetDevice = device
                        }
                        androidActionButton(title: L("恢复", "Reset"), icon: "arrow.clockwise") {
                            actionMenuDevice = nil
                            resetResolution(device)
                        }
                    }
                    HStack(spacing: 14) {
                        androidActionButton(title: L("修改", "Edit"), icon: "pencil") {
                            actionMenuDevice = nil
                            editingDevice = device
                        }
                        androidActionButton(
                            title: L("删除", "Delete"),
                            icon: "trash",
                            tint: AppTheme.alert,
                            fg: .white
                        ) {
                            actionMenuDevice = nil
                            store.delete(device)
                        }
                    }
                }
            }
        }
        .padding(22)
        .frame(width: width)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .shadow(color: .black.opacity(0.22), radius: 24, y: 8)
    }

    @ViewBuilder
    private func androidActionButton(
        title: String,
        icon: String,
        tint: Color? = nil,
        fg: Color = AppTheme.onCardBackground,
        action: @escaping () -> Void
    ) -> some View {
        if let tint {
            Button(action: action) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .medium))
                }
                .foregroundColor(fg)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .tint(tint)
            .buttonBorderShape(.roundedRectangle(radius: 14))
        } else {
            Button(action: action) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .medium))
                }
                .foregroundColor(fg)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.roundedRectangle(radius: 14))
        }
    }

    private func resetResolution(_ device: Device) {
        isOperating = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try DeviceOperations(device: device).resetResolution()
                Task { @MainActor in
                    isOperating = false
                    statusMessage = L("成功", "Success")
                }
            } catch {
                Task { @MainActor in
                    isOperating = false
                    statusMessage = "\(L("失败", "Failed")): \(error.localizedDescription)"
                }
            }
        }
    }

    private func pushFile(url: URL, to device: Device) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            statusMessage = L("无法读取所选文件", "Cannot read selected file")
            return
        }
        let fileName = url.lastPathComponent
        let token = TransferToken()
        uploadToken = token
        uploadingName = fileName
        uploadProgress = 0
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try DeviceOperations(device: device).pushFile(data: data, fileName: fileName, token: token) { pct in
                    Task { @MainActor in uploadProgress = pct }
                }
                Task { @MainActor in
                    uploadingName = nil
                    uploadToken = nil
                    statusMessage = L("文件已发送到 /sdcard/Download/Easycontrol/", "Sent to /sdcard/Download/Easycontrol/")
                }
            } catch {
                Task { @MainActor in
                    uploadingName = nil
                    uploadToken = nil
                    if token.isCancelled {
                        statusMessage = L("已取消发送", "Upload cancelled")
                    } else {
                        statusMessage = "\(L("失败", "Failed")): \(error.localizedDescription)"
                    }
                }
            }
        }
    }
}

private struct CardTouchOverlay: UIViewRepresentable {
    let trailingPassthroughWidth: CGFloat
    let onTap: () -> Void
    let onLongPress: (CGPoint) -> Void

    func makeUIView(context: Context) -> PassthroughTouchView {
        let view = PassthroughTouchView()
        view.backgroundColor = .clear
        view.trailingPassthroughWidth = trailingPassthroughWidth

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap))
        let longPress = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.38

        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(longPress)
        return view
    }

    func updateUIView(_ uiView: PassthroughTouchView, context: Context) {
        uiView.trailingPassthroughWidth = trailingPassthroughWidth
        context.coordinator.onTap = onTap
        context.coordinator.onLongPress = onLongPress
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onTap: onTap, onLongPress: onLongPress)
    }

    final class PassthroughTouchView: UIView {
        var trailingPassthroughWidth: CGFloat = 54
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            if point.x > bounds.width - trailingPassthroughWidth {
                return nil
            }
            return super.hitTest(point, with: event)
        }
    }

    final class Coordinator: NSObject {
        var onTap: () -> Void
        var onLongPress: (CGPoint) -> Void

        init(onTap: @escaping () -> Void, onLongPress: @escaping (CGPoint) -> Void) {
            self.onTap = onTap
            self.onLongPress = onLongPress
        }

        @objc func handleTap() {
            onTap()
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .began, let view = recognizer.view else { return }
            let pt = recognizer.location(in: view.window)
            onLongPress(pt)
        }
    }
}

private struct DeviceCardDropDelegate: DropDelegate {
    let targetUuid: String
    let onEnter: @MainActor (String) -> Void
    let onFinish: @MainActor () -> Void

    func dropEntered(info: DropInfo) {
        MainActor.assumeIsolated {
            onEnter(targetUuid)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        MainActor.assumeIsolated {
            onFinish()
        }
        return true
    }
}
