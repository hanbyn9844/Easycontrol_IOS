import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

struct MainView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var store = DeviceStore.shared
    @ObservedObject private var settings = AppSettings.shared

    @State private var showAddDevice = false
    @State private var editingDevice: Device?
    @State private var cloningDevice: Device?
    @State private var actionMenuDevice: Device?
    @State private var actionMenuAnchor: CGPoint = .zero
    @State private var browsingDevice: Device?
    @State private var pushTargetDevice: Device?

    @State private var draggingDeviceId: String?
    @State private var dragStartWindowY: CGFloat = 0
    @State private var dragOffsetY: CGFloat = 0
    @State private var dragStartIndex: Int = 0
    @State private var dragTargetIndex: Int = 0
    @State private var dragSnapshotFrames: [CGRect] = []
    @State private var dragSettling = false
    @State private var dragGeneration: Int = 0
    @State private var frameCache = RowFrameCache()

    @State private var openSwipeUuid: String?
    @State private var swipeDragUuid: String?
    @State private var swipeDeltaX: CGFloat = 0
    @State private var triggeredDeepSwipeHaptic = false
    @State private var triggeredDirectDeleteHaptic = false
    @State private var pendingDeleteDevice: Device?

    @State private var showSettings = false
    @State private var statusMessage: String?
    @State private var isOperating = false
    @State private var uploadingName: String?
    @State private var uploadProgress: Double = 0
    @State private var uploadToken: TransferToken?
    @State private var didAutoStart = false
    @State private var windowedInputSessionId: String?

    var body: some View {
        ZStack {
            GeometryReader { geo in
            ZStack(alignment: .bottom) {
                adaptiveBackground
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    headerBar

                    MinimizedSessionsBar()

                    if store.devices.isEmpty {
                        emptyState
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 14) {
                                ForEach(Array(store.devices.enumerated()), id: \.element.uuid) { index, device in
                                    swipeableDeviceRow(device, index: index)
                                }
                            }
                            .coordinateSpace(name: "deviceList")
                            .padding(.horizontal, 16)
                            .padding(.top, 7)
                            .padding(.bottom, 100)
                            .background(ScrollViewTouchProbe(draggingDeviceId: draggingDeviceId, swipeDragUuid: swipeDragUuid))
                        }
                        .scrollDisabled(draggingDeviceId != nil)
                        .onPreferenceChange(DeviceRowFrameKey.self) { frames in
                            frameCache.frames = frames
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

                FloatingWindowsHost(
                    containerSize: geo.size,
                    windowedInputSessionId: $windowedInputSessionId
                )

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
            .coordinateSpace(name: "mainRoot")
            .animation(.spring(response: 0.24, dampingFraction: 0.84), value: actionMenuDevice?.uuid)
            }
            .ignoresSafeArea(.keyboard)

            SessionOverlayAndFullscreenHost(
                windowedInputSessionId: $windowedInputSessionId,
                onSessionBoundary: {
                    if swipeDragUuid != nil || swipeDeltaX != 0 {
                        swipeDragUuid = nil
                        swipeDeltaX = 0
                        triggeredDeepSwipeHaptic = false
                        triggeredDirectDeleteHaptic = false
                        HapticFeedback.shared.stopContinuous()
                    }
                }
            )
        }
        .onAppear {
            if !didAutoStart {
                didAutoStart = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    for dev in store.devices where dev.connectOnStart {
                        SessionManager.shared.startSession(for: dev)
                    }
                }
            }
        }
        .onDisappear {
            HapticFeedback.shared.stopContinuous()
        }
        .sheet(isPresented: $showAddDevice) {
            DeviceDetailView()
                .preferredColorScheme(settings.themeMode.colorScheme)
        }
        .sheet(item: $editingDevice) { dev in
            DeviceDetailView(existing: dev)
                .preferredColorScheme(settings.themeMode.colorScheme)
        }
        .sheet(item: $cloningDevice) { dev in
            DeviceDetailView(cloneFrom: dev)
                .preferredColorScheme(settings.themeMode.colorScheme)
        }
        .sheet(item: $browsingDevice) { dev in
            RemoteFilesView(device: dev)
                .preferredColorScheme(settings.themeMode.colorScheme)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .preferredColorScheme(settings.themeMode.colorScheme)
        }
        .sheet(item: $pushTargetDevice) { dev in
            DocumentPicker { url in
                pushFile(url: url, to: dev)
            }
            .preferredColorScheme(settings.themeMode.colorScheme)
        }
        .alert(L("提示", "Notice"), isPresented: Binding(
            get: { statusMessage != nil },
            set: { if !$0 { statusMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(statusMessage ?? "")
        }
        .alert(
            L("确认删除", "Confirm Delete"),
            isPresented: Binding(
                get: { pendingDeleteDevice != nil },
                set: { if !$0 { pendingDeleteDevice = nil } }
            ),
            presenting: pendingDeleteDevice
        ) { target in
            Button(L("取消", "Cancel"), role: .cancel) {
                pendingDeleteDevice = nil
            }
            Button(L("删除", "Delete"), role: .destructive) {
                store.delete(target)
                pendingDeleteDevice = nil
            }
        } message: { target in
            Text(L("确定要删除设备「\(target.name)」吗？", "Delete device \"\(target.name)\"?"))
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

    private func swipeableDeviceRow(_ device: Device, index: Int) -> some View {
        let isDraggingThis = draggingDeviceId == device.uuid
        let isLifted = isDraggingThis && !dragSettling
        let restX: CGFloat = (openSwipeUuid == device.uuid) ? -84 : 0
        let activeDeltaX: CGFloat = (swipeDragUuid == device.uuid) ? swipeDeltaX : 0
        let totalSwipeX = min(10, restX + activeDeltaX)
        let visibleActionWidth = max(0, -totalSwipeX - 8)
        let confirmThreshold: CGFloat = -150
        let directDeleteThreshold: CGFloat = -250
        let isConfirmPull = totalSwipeX < confirmThreshold
        let isDirectDeletePull = totalSwipeX <= directDeleteThreshold

        return ZStack(alignment: .trailing) {
            if visibleActionWidth > 2 && !isDraggingThis {
                Button(role: .destructive) {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        openSwipeUuid = nil
                    }
                    pendingDeleteDevice = device
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: isConfirmPull ? "trash.fill" : "trash")
                            .font(.system(size: isDirectDeletePull ? 20 : 16, weight: .semibold))
                        Text(isDirectDeletePull ? L("直接删除", "Delete Now") : (isConfirmPull ? L("松手确认", "Release") : L("删除", "Delete")))
                            .font(.caption2.weight(isDirectDeletePull ? .bold : .medium))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(AppTheme.alert)
                .buttonBorderShape(.roundedRectangle(radius: 16))
                .frame(width: visibleActionWidth)
                .clipped()
                .padding(.vertical, 2)
            }

            deviceCard(device, isDraggingThis: isLifted)
                .offset(x: isDraggingThis ? 0 : totalSwipeX)
        }
        .background(
            GeometryReader { g in
                Color.clear.preference(
                    key: DeviceRowFrameKey.self,
                    value: [device.uuid: g.frame(in: .named("deviceList"))]
                )
            }
        )
        .scaleEffect(isLifted ? 1.03 : 1.0)
        .offset(y: rowVisualOffsetY(for: device, index: index))
        .zIndex(isDraggingThis ? 100 : 0)
    }

    private func rowVisualOffsetY(for device: Device, index: Int) -> CGFloat {
        guard draggingDeviceId != nil,
              dragSnapshotFrames.count == store.devices.count else {
            return 0
        }
        if device.uuid == draggingDeviceId {
            return dragOffsetY
        }
        if dragStartIndex < dragTargetIndex,
           index > dragStartIndex && index <= dragTargetIndex {
            return dragSnapshotFrames[index - 1].minY - dragSnapshotFrames[index].minY
        }
        if dragStartIndex > dragTargetIndex,
           index >= dragTargetIndex && index < dragStartIndex {
            return dragSnapshotFrames[index + 1].minY - dragSnapshotFrames[index].minY
        }
        return 0
    }

    private func beginReorder(device: Device, windowY: CGFloat) {
        if dragSettling {
            commitReorderAndReset()
        }
        withAnimation(.spring(response: 0.2, dampingFraction: 0.85)) {
            openSwipeUuid = nil
        }
        guard let startIdx = store.devices.firstIndex(where: { $0.uuid == device.uuid }),
              let anchorFrame = frameCache.frames[device.uuid] else {
            return
        }
        let pitch = max(44, anchorFrame.height + 14)
        let orderedFrames: [CGRect] = store.devices.enumerated().map { idx, dev in
            if let measured = frameCache.frames[dev.uuid] {
                return measured
            }
            let y = anchorFrame.minY + CGFloat(idx - startIdx) * pitch
            return CGRect(x: anchorFrame.minX, y: y, width: anchorFrame.width, height: anchorFrame.height)
        }
        HapticFeedback.shared.impact(intensity: 0.75, sharpness: 0.55, style: .medium)
        dragGeneration += 1
        dragStartWindowY = windowY
        dragOffsetY = 0
        dragStartIndex = startIdx
        dragTargetIndex = startIdx
        dragSnapshotFrames = orderedFrames
        dragSettling = false
        withAnimation(.spring(response: 0.2, dampingFraction: 0.85)) {
            draggingDeviceId = device.uuid
        }
    }

    private func handleReorderChanged(deviceUuid: String, windowY: CGFloat) {
        guard draggingDeviceId == deviceUuid, !dragSettling,
              dragStartIndex < dragSnapshotFrames.count else { return }

        // Keep the dragged card locked 1:1 to the finger without mutating layout mid-drag
        let totalOffset = windowY - dragStartWindowY
        dragOffsetY = totalOffset

        let draggedMidY = dragSnapshotFrames[dragStartIndex].midY + totalOffset
        var newTarget = dragTargetIndex

        // Displace a neighbor only once the dragged card fully overlaps its slot center
        while newTarget + 1 < dragSnapshotFrames.count,
              draggedMidY >= dragSnapshotFrames[newTarget + 1].midY {
            newTarget += 1
        }
        while newTarget - 1 >= 0,
              draggedMidY <= dragSnapshotFrames[newTarget - 1].midY {
            newTarget -= 1
        }

        if newTarget != dragTargetIndex {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                dragTargetIndex = newTarget
            }
            HapticFeedback.shared.selection()
        }
    }

    private func endReorder() {
        guard draggingDeviceId != nil, !dragSettling else { return }
        let targetOffset: CGFloat
        if dragStartIndex < dragSnapshotFrames.count,
           dragTargetIndex < dragSnapshotFrames.count {
            targetOffset = dragSnapshotFrames[dragTargetIndex].minY - dragSnapshotFrames[dragStartIndex].minY
        } else {
            targetOffset = 0
        }
        let gen = dragGeneration
        withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
            dragOffsetY = targetOffset
            dragSettling = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) {
            guard dragGeneration == gen, draggingDeviceId != nil else { return }
            commitReorderAndReset()
        }
    }

    private func commitReorderAndReset() {
        var tx = Transaction()
        tx.disablesAnimations = true
        tx.animation = nil
        withTransaction(tx) {
            if dragStartIndex != dragTargetIndex,
               dragStartIndex < store.devices.count,
               dragTargetIndex < store.devices.count {
                let dest = dragTargetIndex > dragStartIndex ? dragTargetIndex + 1 : dragTargetIndex
                store.move(from: IndexSet(integer: dragStartIndex), to: dest)
            }
            draggingDeviceId = nil
            dragSettling = false
            dragOffsetY = 0
            dragStartIndex = 0
            dragTargetIndex = 0
            dragSnapshotFrames = []
        }
    }

    private func deviceCard(_ device: Device, isDraggingThis: Bool) -> some View {
        let colors = AppTheme.badgeColors(for: device.uuid)
        return HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(colors.bg)
                    .frame(width: 50, height: 50)
                if let assetName = AppTheme.brandAssetName(for: device.cachedBrand) {
                    Image(assetName)
                        .resizable()
                        .renderingMode(.template)
                        .scaledToFit()
                        .frame(width: 26, height: 26)
                        .foregroundColor(colors.fg)
                } else {
                    Image(systemName: "iphone.gen3")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundColor(colors.fg)
                }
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

                let ep = device.cardDisplayEndpoint(global: settings.networkRoute)
                HStack(spacing: 4) {
                    Text(device.usesOpCore ? L("直连", "Direct") : "ADB")
                        .font(.caption.weight(.medium))
                        .foregroundColor(AppTheme.onCardBackgroundSecond)
                    Text("·")
                        .foregroundColor(AppTheme.onCardBackgroundSecond)
                    if let tag = ep.tag {
                        let isLan = (tag == L("内", "LAN"))
                        Text(tag)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(isLan ? .green : .blue)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background((isLan ? Color.green : Color.blue).opacity(0.15))
                            .cornerRadius(4)
                    }
                    Text(ep.address)
                        .font(.caption.monospacedDigit())
                        .foregroundColor(AppTheme.onCardBackgroundSecond)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(1)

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
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: isDraggingThis ? "line.3.horizontal" : "slider.horizontal.3")
                .font(.system(size: 16, weight: isDraggingThis ? .bold : .regular))
                .foregroundColor(isDraggingThis ? .accentColor : AppTheme.onCardBackgroundSecond)
                .frame(width: 34, height: 40)
                .contentShape(Rectangle())
                .overlay(
                    ReorderHandleOverlay(
                        onTap: {
                            if openSwipeUuid != nil {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                    openSwipeUuid = nil
                                }
                                return
                            }
                            editingDevice = device
                        },
                        onDragBegan: { windowY in
                            beginReorder(device: device, windowY: windowY)
                        },
                        onDragChanged: { windowY in
                            handleReorderChanged(deviceUuid: device.uuid, windowY: windowY)
                        },
                        onDragEnded: {
                            endReorder()
                        }
                    )
                )
        }
        .padding(.leading, 13)
        .padding(.trailing, 9)
        .padding(.vertical, 14)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .shadow(
            color: .black.opacity(isDraggingThis ? 0.26 : 0.06),
            radius: isDraggingThis ? 18 : 8,
            y: isDraggingThis ? 8 : 3
        )
        .overlay(
            CardTouchOverlay(
                trailingPassthroughWidth: 58,
                canSwipe: { draggingDeviceId == nil },
                onTap: {
                    if draggingDeviceId != nil {
                        if dragSettling {
                            commitReorderAndReset()
                        } else {
                            return
                        }
                    }
                    if openSwipeUuid != nil {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            openSwipeUuid = nil
                        }
                        return
                    }
                    SessionManager.shared.startSession(for: device)
                },
                onLongPress: { globalPt in
                    guard draggingDeviceId == nil else { return }
                    if openSwipeUuid != nil {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            openSwipeUuid = nil
                        }
                        return
                    }
                    HapticFeedback.shared.impact(intensity: 0.75, sharpness: 0.55, style: .medium)
                    actionMenuAnchor = globalPt
                    actionMenuDevice = device
                },
                onSwipeBegan: {
                    if openSwipeUuid != nil && openSwipeUuid != device.uuid {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            openSwipeUuid = nil
                        }
                    }
                    swipeDragUuid = device.uuid
                    triggeredDeepSwipeHaptic = false
                    triggeredDirectDeleteHaptic = false
                    HapticFeedback.shared.prepare()
                },
                onSwipeChanged: { dx in
                    guard draggingDeviceId == nil else { return }
                    swipeDeltaX = dx
                    let restX: CGFloat = (openSwipeUuid == device.uuid) ? -84 : 0
                    let projected = restX + dx
                    let confirmThreshold: CGFloat = -150
                    let directDeleteThreshold: CGFloat = -250
                    if projected < confirmThreshold {
                        if !triggeredDeepSwipeHaptic {
                            triggeredDeepSwipeHaptic = true
                            HapticFeedback.shared.impact(intensity: 0.65, sharpness: 0.55, style: .medium)
                        }
                        let progress = Float((-projected + confirmThreshold) / (confirmThreshold - directDeleteThreshold))
                        HapticFeedback.shared.updateContinuous(progress: progress)
                        if projected <= directDeleteThreshold {
                            if !triggeredDirectDeleteHaptic {
                                triggeredDirectDeleteHaptic = true
                                HapticFeedback.shared.impact(intensity: 1.0, sharpness: 0.9, style: .heavy)
                            }
                        } else {
                            triggeredDirectDeleteHaptic = false
                        }
                    } else if triggeredDeepSwipeHaptic {
                        triggeredDeepSwipeHaptic = false
                        triggeredDirectDeleteHaptic = false
                        HapticFeedback.shared.stopContinuous()
                    }
                },
                onSwipeEnded: { dx in
                    guard swipeDragUuid == device.uuid else { return }
                    let restX: CGFloat = (openSwipeUuid == device.uuid) ? -84 : 0
                    let projected = restX + dx
                    let confirmThreshold: CGFloat = -150
                    let directDeleteThreshold: CGFloat = -250
                    triggeredDeepSwipeHaptic = false
                    triggeredDirectDeleteHaptic = false
                    HapticFeedback.shared.stopContinuous()
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                        if projected <= directDeleteThreshold {
                            openSwipeUuid = nil
                            store.delete(device)
                        } else if projected < confirmThreshold {
                            openSwipeUuid = nil
                            pendingDeleteDevice = device
                        } else if projected < -36 {
                            if openSwipeUuid != device.uuid {
                                HapticFeedback.shared.selection()
                            }
                            openSwipeUuid = device.uuid
                        } else {
                            openSwipeUuid = nil
                        }
                        swipeDragUuid = nil
                        swipeDeltaX = 0
                    }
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
                            pendingDeleteDevice = device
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
    let canSwipe: () -> Bool
    let onTap: () -> Void
    let onLongPress: (CGPoint) -> Void
    let onSwipeBegan: () -> Void
    let onSwipeChanged: (CGFloat) -> Void
    let onSwipeEnded: (CGFloat) -> Void

    func makeUIView(context: Context) -> PassthroughTouchView {
        let view = PassthroughTouchView()
        view.backgroundColor = .clear
        view.trailingPassthroughWidth = trailingPassthroughWidth

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap))
        tap.delaysTouchesEnded = false
        let longPress = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.38
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.delegate = context.coordinator

        context.coordinator.panGesture = pan
        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(longPress)
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ uiView: PassthroughTouchView, context: Context) {
        uiView.trailingPassthroughWidth = trailingPassthroughWidth
        context.coordinator.canSwipe = canSwipe
        context.coordinator.onTap = onTap
        context.coordinator.onLongPress = onLongPress
        context.coordinator.onSwipeBegan = onSwipeBegan
        context.coordinator.onSwipeChanged = onSwipeChanged
        context.coordinator.onSwipeEnded = onSwipeEnded
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            canSwipe: canSwipe,
            onTap: onTap,
            onLongPress: onLongPress,
            onSwipeBegan: onSwipeBegan,
            onSwipeChanged: onSwipeChanged,
            onSwipeEnded: onSwipeEnded
        )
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

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var canSwipe: () -> Bool
        var onTap: () -> Void
        var onLongPress: (CGPoint) -> Void
        var onSwipeBegan: () -> Void
        var onSwipeChanged: (CGFloat) -> Void
        var onSwipeEnded: (CGFloat) -> Void
        weak var panGesture: UIPanGestureRecognizer?

        init(
            canSwipe: @escaping () -> Bool,
            onTap: @escaping () -> Void,
            onLongPress: @escaping (CGPoint) -> Void,
            onSwipeBegan: @escaping () -> Void,
            onSwipeChanged: @escaping (CGFloat) -> Void,
            onSwipeEnded: @escaping (CGFloat) -> Void
        ) {
            self.canSwipe = canSwipe
            self.onTap = onTap
            self.onLongPress = onLongPress
            self.onSwipeBegan = onSwipeBegan
            self.onSwipeChanged = onSwipeChanged
            self.onSwipeEnded = onSwipeEnded
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === panGesture else { return true }
            guard canSwipe(), let pan = panGesture else { return false }
            let vel = pan.velocity(in: pan.view?.window)
            if vel != .zero {
                return abs(vel.x) > abs(vel.y) * 1.3
            }
            let tr = pan.translation(in: pan.view?.window)
            return abs(tr.x) > abs(tr.y) * 1.3
        }

        @objc func handleTap() {
            AppLogger.log("ListTouch", "Card tap")
            onTap()
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            if recognizer.state == .began || recognizer.state == .ended || recognizer.state == .cancelled {
                AppLogger.log("ListTouch", "Card longPress state=\(gestureStateName(recognizer.state))")
            }
            guard recognizer.state == .began, let view = recognizer.view else { return }
            let pt = recognizer.location(in: view.window)
            onLongPress(pt)
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            let dx = recognizer.translation(in: recognizer.view?.window).x
            switch recognizer.state {
            case .began:
                AppLogger.log("ListTouch", "Card horizontal pan began dx=\(Int(dx))")
                onSwipeBegan()
                onSwipeChanged(dx)
            case .changed:
                onSwipeChanged(dx)
            case .ended, .cancelled, .failed:
                AppLogger.log("ListTouch", "Card horizontal pan \(gestureStateName(recognizer.state)) dx=\(Int(dx))")
                onSwipeEnded(dx)
            default:
                break
            }
        }
    }
}

private final class RowFrameCache {
    var frames: [String: CGRect] = [:]
}

private struct MinimizedSessionsBar: View {
    @ObservedObject private var sessionManager = SessionManager.shared

    var body: some View {
        if !sessionManager.minimizedSessions.isEmpty {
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
    }
}

private struct FloatingWindowsHost: View {
    let containerSize: CGSize
    @Binding var windowedInputSessionId: String?
    @ObservedObject private var sessionManager = SessionManager.shared

    var body: some View {
        if !sessionManager.windowedSessions.isEmpty {
            FloatingWindowsOverlay(containerSize: containerSize) { targetSession in
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    windowedInputSessionId = targetSession.id
                }
            }
            .transition(.opacity)
        }
    }
}

private struct SessionOverlayAndFullscreenHost: View {
    @Binding var windowedInputSessionId: String?
    let onSessionBoundary: () -> Void
    @ObservedObject private var sessionManager = SessionManager.shared

    var body: some View {
        Group {
            if let inputId = windowedInputSessionId,
               let inputSession = sessionManager.windowedSessions.first(where: { $0.id == inputId }) {
                RemoteDockedInputOverlay(session: inputSession) {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                        windowedInputSessionId = nil
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                Color.clear
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: sessionManager.windowedSessions.map(\.id)) { _, ids in
            if let inputId = windowedInputSessionId, !ids.contains(inputId) {
                windowedInputSessionId = nil
            }
        }
        .onChange(of: sessionManager.activeSessionId) { oldVal, newVal in
            AppLogger.log("ListUI", "activeSessionId \(oldVal?.prefix(6) ?? "nil") -> \(newVal?.prefix(6) ?? "nil")")
            onSessionBoundary()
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
    }
}

private struct DeviceRowFrameKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct ReorderHandleOverlay: UIViewRepresentable {
    let onTap: () -> Void
    let onDragBegan: (CGFloat) -> Void
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap))
        let longPress = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.22
        longPress.allowableMovement = 24

        view.addGestureRecognizer(tap)
        view.addGestureRecognizer(longPress)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onTap = onTap
        context.coordinator.onDragBegan = onDragBegan
        context.coordinator.onDragChanged = onDragChanged
        context.coordinator.onDragEnded = onDragEnded
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onTap: onTap, onDragBegan: onDragBegan, onDragChanged: onDragChanged, onDragEnded: onDragEnded)
    }

    final class Coordinator: NSObject {
        var onTap: () -> Void
        var onDragBegan: (CGFloat) -> Void
        var onDragChanged: (CGFloat) -> Void
        var onDragEnded: () -> Void

        init(
            onTap: @escaping () -> Void,
            onDragBegan: @escaping (CGFloat) -> Void,
            onDragChanged: @escaping (CGFloat) -> Void,
            onDragEnded: @escaping () -> Void
        ) {
            self.onTap = onTap
            self.onDragBegan = onDragBegan
            self.onDragChanged = onDragChanged
            self.onDragEnded = onDragEnded
        }

        @objc func handleTap() {
            AppLogger.log("ListTouch", "Reorder handle tap")
            onTap()
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            let y = recognizer.location(in: nil).y
            if recognizer.state != .changed {
                AppLogger.log("ListTouch", "Reorder longPress state=\(gestureStateName(recognizer.state)) y=\(Int(y))")
            }
            switch recognizer.state {
            case .began:
                onDragBegan(y)
            case .changed:
                onDragChanged(y)
            case .ended, .cancelled, .failed:
                onDragEnded()
            default:
                break
            }
        }
    }
}

private func gestureStateName(_ state: UIGestureRecognizer.State) -> String {
    switch state {
    case .possible: return "possible"
    case .began: return "began"
    case .changed: return "changed"
    case .ended: return "ended"
    case .cancelled: return "cancelled"
    case .failed: return "failed"
    @unknown default: return "unknown(\(state.rawValue))"
    }
}

private struct ScrollViewTouchProbe: UIViewRepresentable {
    let draggingDeviceId: String?
    let swipeDragUuid: String?

    func makeUIView(context: Context) -> ProbeAnchorView {
        let view = ProbeAnchorView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.onWindowAttach = { anchor in
            context.coordinator.attachIfNeeded(from: anchor)
        }
        return view
    }

    func updateUIView(_ uiView: ProbeAnchorView, context: Context) {
        context.coordinator.draggingDeviceId = draggingDeviceId
        context.coordinator.swipeDragUuid = swipeDragUuid
        context.coordinator.attachIfNeeded(from: uiView)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    static func dismantleUIView(_ uiView: ProbeAnchorView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class ProbeAnchorView: UIView {
        var onWindowAttach: ((ProbeAnchorView) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                onWindowAttach?(self)
            }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var scrollView: UIScrollView?
        private var probeRecognizer: ListTouchProbeRecognizer?
        private var scrollEnabledObs: NSKeyValueObservation?
        private var lastPanLogTime: TimeInterval = 0
        private var wasOverscrolling = false
        var loggedLiveScrollInfo = false

        var draggingDeviceId: String?
        var swipeDragUuid: String?

        func attachIfNeeded(from anchor: UIView) {
            var cur: UIView? = anchor.superview
            var found: UIScrollView?
            while let view = cur {
                if let sv = view as? UIScrollView {
                    found = sv
                    break
                }
                cur = view.superview
            }
            guard let sv = found else { return }
            if sv === scrollView { return }
            detach()

            scrollView = sv
            let probe = ListTouchProbeRecognizer(coordinator: self)
            probe.cancelsTouchesInView = false
            probe.delaysTouchesBegan = false
            probe.delaysTouchesEnded = false
            probe.delegate = self
            sv.addGestureRecognizer(probe)
            probeRecognizer = probe

            sv.panGestureRecognizer.addTarget(self, action: #selector(onPanChanged(_:)))
            scrollEnabledObs = sv.observe(\.isScrollEnabled, options: [.new]) { sv, _ in
                AppLogger.log("ListScroll", "isScrollEnabled -> \(sv.isScrollEnabled)")
            }

            let minY = -sv.adjustedContentInset.top
            let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom)
            AppLogger.log("ListScroll", "Attached \(type(of: sv)) scrollEn=\(sv.isScrollEnabled) bounces=\(sv.bounces) alwaysV=\(sv.alwaysBounceVertical) panEn=\(sv.panGestureRecognizer.isEnabled) yRange=\(Int(minY))..\(Int(maxY)) content=\(Int(sv.contentSize.width))x\(Int(sv.contentSize.height)) bounds=\(Int(sv.bounds.width))x\(Int(sv.bounds.height))")
        }

        func logScrollDetailsOnce() {
            guard !loggedLiveScrollInfo, let sv = scrollView else { return }
            loggedLiveScrollInfo = true
            let svDel = sv.delegate.map { "\(type(of: $0))" } ?? "nil"
            let panDel = sv.panGestureRecognizer.delegate.map { "\(type(of: $0))" } ?? "nil"
            let svGrs = (sv.gestureRecognizers ?? []).map { "\(type(of: $0)):\($0.isEnabled ? "en" : "dis"):\(gestureStateName($0.state))" }.joined(separator: ",")
            AppLogger.log("ListScroll", "Info class=\(type(of: sv)) svDel=\(svDel) panDel=\(panDel) bounces=\(sv.bounces) dirLock=\(sv.isDirectionalLockEnabled) svGRs=[\(svGrs)]")
        }

        func detach() {
            scrollEnabledObs?.invalidate()
            scrollEnabledObs = nil
            if let sv = scrollView {
                sv.panGestureRecognizer.removeTarget(self, action: #selector(onPanChanged(_:)))
                if let probe = probeRecognizer {
                    sv.removeGestureRecognizer(probe)
                }
            }
            probeRecognizer = nil
            scrollView = nil
        }

        @objc private func onPanChanged(_ pan: UIPanGestureRecognizer) {
            guard AppLogger.isEnabled, let sv = scrollView else { return }
            let y = sv.contentOffset.y
            let minY = -sv.adjustedContentInset.top
            let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom)
            let overscrolling = (y < minY - 1 || y > maxY + 1)
            let now = ProcessInfo.processInfo.systemUptime

            if pan.state == .changed {
                if !overscrolling && !wasOverscrolling && (now - lastPanLogTime < 0.35) {
                    return
                }
                wasOverscrolling = overscrolling
            } else {
                wasOverscrolling = false
            }
            lastPanLogTime = now

            let vel = pan.velocity(in: sv)
            AppLogger.log("ListScroll", "Pan state=\(gestureStateName(pan.state)) offY=\(Int(y)) (\(Int(minY))..\(Int(maxY))) vel=(\(Int(vel.x)),\(Int(vel.y))) decel=\(sv.isDecelerating) drag=\(sv.isDragging) track=\(sv.isTracking)")
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            false
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            false
        }
    }

    final class ListTouchProbeRecognizer: UIGestureRecognizer {
        private weak var coordinator: Coordinator?
        private var startPt: CGPoint = .zero
        private var lastMoveLogTime: TimeInterval = 0
        private var loggedFirstMove = false

        init(coordinator: Coordinator) {
            self.coordinator = coordinator
            super.init(target: nil, action: nil)
        }

        override func reset() {
            super.reset()
            loggedFirstMove = false
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesBegan(touches, with: event)
            guard AppLogger.isEnabled, let sv = coordinator?.scrollView, let touch = touches.first else { return }
            coordinator?.logScrollDetailsOnce()
            startPt = touch.location(in: sv.window)
            lastMoveLogTime = ProcessInfo.processInfo.systemUptime
            loggedFirstMove = false

            let minY = -sv.adjustedContentInset.top
            let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom)
            AppLogger.log("ListTouch", "Down pt=(\(Int(startPt.x)),\(Int(startPt.y))) offY=\(Int(sv.contentOffset.y)) (\(Int(minY))..\(Int(maxY))) scrollEn=\(sv.isScrollEnabled) panEn=\(sv.panGestureRecognizer.isEnabled) pan=\(gestureStateName(sv.panGestureRecognizer.state)) track=\(sv.isTracking) drag=\(sv.isDragging) decel=\(sv.isDecelerating) dragId=\(coordinator?.draggingDeviceId?.prefix(6) ?? "nil") swipeId=\(coordinator?.swipeDragUuid?.prefix(6) ?? "nil")")
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesMoved(touches, with: event)
            guard AppLogger.isEnabled, let sv = coordinator?.scrollView, let touch = touches.first else { return }
            let pt = touch.location(in: sv.window)
            let dx = pt.x - startPt.x
            let dy = pt.y - startPt.y
            let now = ProcessInfo.processInfo.systemUptime
            let dist = hypot(dx, dy)
            guard (!loggedFirstMove && dist >= 10) || (now - lastMoveLogTime >= 0.25) else { return }
            loggedFirstMove = true
            lastMoveLogTime = now

            let active = activeGestureSummary(in: sv.window, excluding: self)
            AppLogger.log("ListTouch", "Move d=(\(Int(dx)),\(Int(dy))) offY=\(Int(sv.contentOffset.y)) pan=\(gestureStateName(sv.panGestureRecognizer.state)) track=\(sv.isTracking) drag=\(sv.isDragging) decel=\(sv.isDecelerating) activeGR=[\(active)]")
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesEnded(touches, with: event)
            logEnd(reason: "Up", touches: touches)
            state = .failed
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesCancelled(touches, with: event)
            logEnd(reason: "Cancel", touches: touches)
            state = .failed
        }

        private func logEnd(reason: String, touches: Set<UITouch>) {
            guard AppLogger.isEnabled, let sv = coordinator?.scrollView else { return }
            let pt = touches.first?.location(in: sv.window) ?? startPt
            let dx = pt.x - startPt.x
            let dy = pt.y - startPt.y
            let active = activeGestureSummary(in: sv.window, excluding: self)
            let extra = (sv.panGestureRecognizer.state == .failed) ? " svChain=[\(scrollAncestorAndPossibleSummary(from: sv, excluding: self))]" : ""
            AppLogger.log("ListTouch", "\(reason) d=(\(Int(dx)),\(Int(dy))) offY=\(Int(sv.contentOffset.y)) pan=\(gestureStateName(sv.panGestureRecognizer.state)) decel=\(sv.isDecelerating) activeGR=[\(active)]\(extra)")
        }

        private func scrollAncestorAndPossibleSummary(from sv: UIScrollView, excluding: UIGestureRecognizer) -> String {
            var items: [String] = []
            var cur: UIView? = sv
            var depth = 0
            while let v = cur, depth < 5 {
                for gr in (v.gestureRecognizers ?? []) where gr !== excluding {
                    items.append("\(depth):\(type(of: gr)):\(gestureStateName(gr.state))")
                }
                cur = v.superview
                depth += 1
            }
            return items.prefix(12).joined(separator: ",")
        }

        private func activeGestureSummary(in rootView: UIView?, excluding: UIGestureRecognizer) -> String {
            guard let rootView else { return "" }
            var items: [String] = []
            func walk(_ v: UIView) {
                if let grs = v.gestureRecognizers {
                    for gr in grs where gr !== excluding {
                        if gr.state == .began || gr.state == .changed || gr.state == .ended || gr.state == .failed {
                            items.append("\(type(of: gr)):\(gestureStateName(gr.state))")
                        }
                    }
                }
                for sub in v.subviews {
                    walk(sub)
                }
            }
            walk(rootView)
            return items.prefix(8).joined(separator: ", ")
        }
    }
}
