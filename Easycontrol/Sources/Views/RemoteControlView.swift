import SwiftUI

struct RemoteControlView: View {
    @ObservedObject var session: RemoteSession
    @ObservedObject private var sessionManager = SessionManager.shared
    @ObservedObject var settings = AppSettings.shared

    @State private var showMoreMenu = false
    @State private var showInputSheet = false
    @State private var showLogSheet = false
    @State private var copiedLogTip = false

    @State private var morePos: CGPoint = CGPoint(x: 34, y: 180)
    @State private var moreOffset: CGSize = .zero
    @State private var moreEdge: Int = 1 // 0=free, -1=left docked pill, 1=right docked pill
    @State private var isDraggingMore = false
    @State private var hasInitializedMorePos = false

    var body: some View {
        ZStack {
            GeometryReader { geo in
                ZStack {
                    Color.black.ignoresSafeArea()

                    VStack(spacing: 0) {
                        VideoSurfaceView(
                            videoSize: session.videoSize,
                            adaptiveCrop: !session.device.customResolutionOnConnect && session.device.changeResolutionOnRunning,
                            onTouch: { action, pid, x, y, offset in
                                session.sendTouch(action: action, pointerId: pid, x: x, y: y, offsetTime: offset)
                            },
                            onViewportSize: { size in
                                if size.height > 0 {
                                    session.updateAdaptiveRatio(Float(size.width / size.height))
                                }
                            },
                            onLayerReady: { layer in
                                session.bindDisplayLayer(layer)
                            }
                        )

                        if session.showNavBar {
                            navBar
                        }
                    }
                    .ignoresSafeArea(edges: session.showNavBar ? [.top, .horizontal] : .all)
                    .opacity(session.isVideoReady ? 1 : 0)
                    .animation(.easeOut(duration: 0.28), value: session.isVideoReady)

                    // Draggable floating ball (morphs into translucent rounded vertical pill when docked at edge)
                    if session.isConnected && session.isVideoReady && !showInputSheet {
                        moreFloatingButton(in: geo.size)
                            .transition(.opacity)
                    }

                    // More Menu Drawer
                    if showMoreMenu {
                        Color.black.opacity(0.45)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                                    showMoreMenu = false
                                }
                            }

                        RemoteControlMenuCard(
                            session: session,
                            isWindowMode: false,
                            onDismiss: {
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                                    showMoreMenu = false
                                }
                            },
                            onShowInput: {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                    showInputSheet = true
                                }
                            }
                        )
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                    }

                    // Connecting / Preparing Video Overlay
                    if (session.isConnecting || (session.isConnected && !session.isVideoReady)) && session.errorMessage == nil {
                        connectingOverlay
                            .transition(.opacity)
                    }

                    // Error Overlay
                    if let err = session.errorMessage {
                        errorOverlay(err)
                    }

                    // Toast Banner
                    if let toast = session.toastMessage {
                        VStack {
                            Text(toast)
                                .font(.caption.weight(.medium))
                                .foregroundColor(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                                .glassEffect(.regular, in: .capsule)
                                .environment(\.colorScheme, .dark)
                                .padding(.top, 52)
                            Spacer()
                        }
                        .transition(.opacity)
                    }
                }
                .coordinateSpace(name: "remoteRoot")
                .animation(.easeOut(duration: 0.25), value: session.isVideoReady)
                .onAppear {
                    if !hasInitializedMorePos {
                        hasInitializedMorePos = true
                        initializeMoreButtonPosition(in: geo.size)
                    }
                    applyControlOrientation()
                }
                .onChange(of: geo.size) { _, newSize in
                    guard hasInitializedMorePos, newSize.width > 0, newSize.height > 0 else { return }
                    let clampedY = min(max(60, morePos.y), max(60, newSize.height - 80))
                    let x: CGFloat
                    if moreEdge == -1 {
                        x = 23
                    } else if moreEdge == 1 {
                        x = max(23, newSize.width - 23)
                    } else {
                        x = min(max(23, morePos.x), max(23, newSize.width - 23))
                    }
                    morePos = CGPoint(x: x, y: clampedY)
                }
                .onDisappear {
                    let targetMask: UIInterfaceOrientationMask = settings.autoRotate ? .allButUpsideDown : .portrait
                    if OrientationManager.shared.mask != targetMask {
                        OrientationManager.shared.apply(
                            mask: targetMask,
                            requestOrientation: settings.autoRotate ? nil : .portrait
                        )
                    }
                }
                .onChange(of: settings.autoRotate) { _, _ in
                    applyControlOrientation()
                }
                .onChange(of: session.videoSize) { _, _ in
                    applyControlOrientation()
                }
            }
            .ignoresSafeArea(.keyboard)

            if showInputSheet {
                RemoteDockedInputOverlay(session: session) {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                        showInputSheet = false
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .statusBarHidden(true)
        .sheet(isPresented: $showLogSheet) {
            DiagnosticLogView()
                .preferredColorScheme(settings.themeMode.colorScheme)
        }
    }

    private func applyControlOrientation() {
        if settings.autoRotate {
            let hasSize = session.videoSize.width > 0 && session.videoSize.height > 0
            let isLandscape = hasSize && session.videoSize.width > session.videoSize.height
            let currentIsLandscape = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?
                .effectiveGeometry.interfaceOrientation.isLandscape
            let target: UIInterfaceOrientationMask? = (hasSize && currentIsLandscape != isLandscape)
                ? (isLandscape ? .landscapeRight : .portrait)
                : nil
            OrientationManager.shared.apply(
                mask: .allButUpsideDown,
                requestOrientation: target
            )
        } else {
            OrientationManager.shared.apply(mask: .portrait, requestOrientation: .portrait)
        }
    }

    private var navBar: some View {
        HStack {
            GlassEffectContainer(spacing: 0) {
                HStack(spacing: 0) {
                    Button { session.sendBack() } label: {
                        Image(systemName: "chevron.backward")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(.white.opacity(0.9))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if session.device.startApp.isEmpty {
                        Button { session.sendHome() } label: {
                            Image(systemName: "circle")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundColor(.white.opacity(0.9))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button { session.sendSwitch() } label: {
                            Image(systemName: "square")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(.white.opacity(0.9))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(height: 36)
                .glassEffect(.regular, in: .capsule)
                .environment(\.colorScheme, .dark)
            }
            .padding(.horizontal, 28)
        }
        .frame(height: 44)
        .background(Color.black.opacity(0.92))
    }

    private func initializeMoreButtonPosition(in size: CGSize) {
        let loaded = loadSavedMoreButtonPosition()
        moreEdge = loaded.edge
        let y = loaded.yRatio > 0
            ? min(max(60, CGFloat(loaded.yRatio) * size.height), max(60, size.height - 80))
            : size.height * 0.45
        let x: CGFloat
        if loaded.edge == -1 {
            x = 23
        } else if loaded.edge == 1 {
            x = max(23, size.width - 23)
        } else if loaded.xRatio > 0 {
            x = min(max(23, CGFloat(loaded.xRatio) * size.width), max(23, size.width - 23))
        } else {
            x = max(23, size.width - 23)
        }
        morePos = CGPoint(x: x, y: y)
    }

    private func loadSavedMoreButtonPosition() -> (xRatio: Double, yRatio: Double, edge: Int) {
        if let live = session.savedFloatingButtonPosition {
            return live
        }
        let defaults = UserDefaults.standard
        let candidatePrefixes = [
            "more_btn_\(session.device.uuid)",
            session.sourceDeviceUuid.map { "more_btn_\($0)" },
            "more_btn_last"
        ].compactMap { $0 }

        for prefix in candidatePrefixes {
            if let edge = defaults.object(forKey: "\(prefix)_edge") as? Int {
                let x = defaults.object(forKey: "\(prefix)_x") as? Double ?? 0
                let y = defaults.object(forKey: "\(prefix)_y") as? Double ?? 0
                return (x, y, edge)
            }
        }
        return (0, 0, 1)
    }

    private func moreFloatingButton(in size: CGSize) -> some View {
        let isDockedPill = (moreEdge != 0) && !isDraggingMore && !showMoreMenu
        let hitWidth: CGFloat = 46
        let hitHeight: CGFloat = isDockedPill ? 60 : 46

        let rawX = morePos.x + moreOffset.width
        let rawY = morePos.y + moreOffset.height
        let minX: CGFloat = 23
        let maxX: CGFloat = max(23, size.width - 23)
        let curX = min(max(minX, rawX), maxX)
        let curY = min(max(60, rawY), max(60, size.height - 80))

        return ZStack(alignment: isDockedPill ? (moreEdge < 0 ? .leading : .trailing) : .center) {
            // Generous 46pt hit frame keeps docked edge pill easy to grab & drag
            Color.clear

            if isDockedPill {
                ZStack {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(Color.white.opacity(0.85))
                        .frame(width: 3, height: 22)
                }
                .frame(width: 12, height: 54)
                .glassEffect(.clear, in: .capsule)
                .environment(\.colorScheme, .dark)
                .opacity(0.85)
                .shadow(color: .black.opacity(0.18), radius: 7, y: 2)
                .padding(.horizontal, 1)
            } else {
                ZStack {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                }
                .frame(width: 46, height: 46)
                .glassEffect(.regular, in: .capsule)
                .environment(\.colorScheme, .dark)
                .shadow(color: .black.opacity(0.35), radius: isDraggingMore ? 12 : 7, y: 2)
                .scaleEffect(isDraggingMore ? 1.08 : 1.0)
            }
        }
        .frame(width: hitWidth, height: hitHeight)
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("remoteRoot"))
                .onChanged { value in
                    let dist = hypot(value.translation.width, value.translation.height)
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        if dist > 4 && !isDraggingMore {
                            isDraggingMore = true
                            moreEdge = 0
                        }
                        moreOffset = value.translation
                    }
                }
                .onEnded { value in
                    let dist = hypot(value.translation.width, value.translation.height)
                    if dist < 6 && !isDraggingMore {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                            showMoreMenu.toggle()
                        }
                        moreOffset = .zero
                        return
                    }

                    let maxFreeX = max(23, size.width - 23)
                    let maxY = max(60, size.height - 80)
                    let dropX = min(max(23, morePos.x + value.translation.width), maxFreeX)
                    let dropY = min(max(60, morePos.y + value.translation.height), maxY)
                    let edgeThreshold: CGFloat = 42

                    let newEdge: Int
                    let finalX: CGFloat
                    if dropX <= edgeThreshold {
                        newEdge = -1
                        finalX = 23
                    } else if dropX >= size.width - edgeThreshold {
                        newEdge = 1
                        finalX = max(23, size.width - 23)
                    } else {
                        newEdge = 0
                        finalX = dropX
                    }

                    withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) {
                        isDraggingMore = false
                        moreEdge = newEdge
                        morePos = CGPoint(x: finalX, y: dropY)
                        moreOffset = .zero
                    }

                    if size.width > 0 && size.height > 0 {
                        let xRatio = Double(finalX / size.width)
                        let yRatio = Double(dropY / size.height)
                        session.savedFloatingButtonPosition = (xRatio, yRatio, newEdge)

                        let defaults = UserDefaults.standard
                        defaults.set(xRatio, forKey: "more_btn_last_x")
                        defaults.set(yRatio, forKey: "more_btn_last_y")
                        defaults.set(newEdge, forKey: "more_btn_last_edge")

                        if !session.device.isTempDevice {
                            let key = "more_btn_\(session.device.uuid)"
                            defaults.set(xRatio, forKey: "\(key)_x")
                            defaults.set(yRatio, forKey: "\(key)_y")
                            defaults.set(newEdge, forKey: "\(key)_edge")
                        }
                    }
                }
        )
        .position(x: curX, y: curY)
    }

    private var connectingOverlay: some View {
        VStack(spacing: 16) {
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle(tint: .white))
                .scaleEffect(1.25)
            Text(session.isConnected ? L("正在准备画面…", "Preparing display…") : session.progressText)
                .font(.subheadline)
                .foregroundColor(.white)
            Button(L("取消", "Cancel")) {
                session.cancelConnect()
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.glass)
        }
        .padding(28)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .environment(\.colorScheme, .dark)
    }

    private func errorOverlay(_ err: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 32))
                .foregroundColor(AppTheme.alert)
            Text(L("连接失败", "Connection Failed"))
                .font(.headline)
                .foregroundColor(.white)
            Text(err)
                .font(.caption)
                .foregroundColor(.white.opacity(0.75))
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button(L("关闭", "Close")) {
                    session.close(userInitiated: true)
                }
                .buttonStyle(.glass)

                Button(L("重试", "Retry")) {
                    session.start()
                }
                .buttonStyle(.glassProminent)
            }

            HStack(spacing: 12) {
                Button(copiedLogTip ? L("已复制日志", "Copied") : L("复制日志", "Copy Log")) {
                    UIPasteboard.general.string = AppLogger.shared.fullText
                    copiedLogTip = true
                }
                .font(.caption.weight(.medium))
                .buttonStyle(.glass)

                Button(L("查看日志", "View Log")) {
                    showLogSheet = true
                }
                .font(.caption.weight(.medium))
                .buttonStyle(.glass)
            }
        }
        .padding(24)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 32)
    }
}
