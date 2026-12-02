import SwiftUI

struct RemoteControlView: View {
    @ObservedObject var session: RemoteSession
    @ObservedObject private var sessionManager = SessionManager.shared
    @ObservedObject var settings = AppSettings.shared

    @State private var showMoreMenu = false
    @State private var showInputSheet = false
    @State private var showLogSheet = false
    @State private var copiedLogTip = false
    @State private var inputText = ""
    @State private var liveKeyMode = false
    @State private var lastLiveText = ""
    @FocusState private var isInputFocused: Bool

    @State private var morePos: CGPoint = CGPoint(x: 34, y: 180)
    @State private var moreOffset: CGSize = .zero
    @State private var moreEdge: Int = 1 // 0=free, -1=left docked pill, 1=right docked pill
    @State private var isDraggingMore = false
    @State private var hasInitializedMorePos = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 0) {
                    VideoSurfaceView(
                        displayLayer: session.displayLayer,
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
                        onLayerReady: {
                            session.replayKeyFrameIfNeeded()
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
                if session.isConnected && session.isVideoReady {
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

                    moreMenuCard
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
                    let key = "more_btn_\(session.device.uuid)"
                    let savedX = UserDefaults.standard.object(forKey: "\(key)_x") as? Double
                    let savedY = UserDefaults.standard.object(forKey: "\(key)_y") as? Double
                    let savedEdge = UserDefaults.standard.object(forKey: "\(key)_edge") as? Int ?? 1
                    moreEdge = savedEdge
                    let y = (savedY ?? 0) > 0 ? min(max(60, CGFloat(savedY!) * geo.size.height), geo.size.height - 80) : geo.size.height * 0.45
                    let x: CGFloat
                    if savedEdge == -1 {
                        x = 7
                    } else if savedEdge == 1 {
                        x = max(7, geo.size.width - 7)
                    } else if let savedX, savedX > 0 {
                        x = min(max(22, CGFloat(savedX) * geo.size.width), max(22, geo.size.width - 22))
                    } else {
                        x = max(7, geo.size.width - 7)
                    }
                    morePos = CGPoint(x: x, y: y)
                }
                applyControlOrientation()
            }
            .onDisappear {
                OrientationManager.shared.apply(mask: .allButUpsideDown)
            }
            .onChange(of: settings.autoRotate) { _, _ in
                applyControlOrientation()
            }
            .onChange(of: session.videoSize) { _, _ in
                applyControlOrientation()
            }
        }
        .statusBarHidden(true)
        .sheet(isPresented: $showInputSheet) {
            inputTextSheet
                .preferredColorScheme(settings.themeMode.colorScheme)
        }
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

    private func moreFloatingButton(in size: CGSize) -> some View {
        let isDockedPill = (moreEdge != 0) && !isDraggingMore && !showMoreMenu
        let width: CGFloat = isDockedPill ? 12 : 46
        let height: CGFloat = isDockedPill ? 54 : 46

        let rawX = morePos.x + moreOffset.width
        let rawY = morePos.y + moreOffset.height
        let minX: CGFloat = isDockedPill ? 6 : 23
        let maxX: CGFloat = isDockedPill ? max(6, size.width - 6) : max(23, size.width - 23)
        let curX = min(max(minX, rawX), maxX)
        let curY = min(max(60, rawY), max(60, size.height - 80))

        let floatingGlass: Glass = isDockedPill ? .clear : .regular
        return ZStack {
            if isDockedPill {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.white.opacity(0.85))
                    .frame(width: 3, height: 22)
            } else {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.white)
            }
        }
        .frame(width: width, height: height)
        .glassEffect(floatingGlass, in: .capsule)
        .environment(\.colorScheme, .dark)
        .opacity(isDockedPill ? 0.85 : 1.0)
        .shadow(color: .black.opacity(isDockedPill ? 0.18 : 0.35), radius: isDraggingMore ? 12 : 7, y: 2)
        .scaleEffect(isDraggingMore ? 1.08 : 1.0)
        .contentShape(Rectangle().inset(by: -12))
        .position(x: curX, y: curY)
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

                    let maxFreeX = max(22, size.width - 22)
                    let maxY = max(60, size.height - 80)
                    let dropX = min(max(22, morePos.x + value.translation.width), maxFreeX)
                    let dropY = min(max(60, morePos.y + value.translation.height), maxY)
                    let edgeThreshold: CGFloat = 38

                    let newEdge: Int
                    let finalX: CGFloat
                    if dropX <= edgeThreshold {
                        newEdge = -1
                        finalX = 6
                    } else if dropX >= size.width - edgeThreshold {
                        newEdge = 1
                        finalX = max(6, size.width - 6)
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

                    if !session.device.isTempDevice && size.width > 0 && size.height > 0 {
                        let key = "more_btn_\(session.device.uuid)"
                        UserDefaults.standard.set(Double(finalX / size.width), forKey: "\(key)_x")
                        UserDefaults.standard.set(Double(dropY / size.height), forKey: "\(key)_y")
                        UserDefaults.standard.set(newEdge, forKey: "\(key)_edge")
                    }
                }
        )
    }

    private var moreMenuCard: some View {
        VStack(spacing: 12) {
            Text(session.displayTitle)
                .font(.headline)
                .foregroundColor(.white)
                .lineLimit(1)

            if !session.activeRouteLabel.isEmpty {
                Text(session.activeRouteLabel)
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(.white.opacity(0.72))
                    .lineLimit(1)
            }

            if sessionManager.sessions.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    GlassEffectContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            ForEach(sessionManager.sessions) { item in
                                let isCurrent = item.id == session.id
                                if isCurrent {
                                    Button {
                                        showMoreMenu = false
                                        sessionManager.restoreSession(uuid: item.id)
                                    } label: {
                                        Text(item.displayTitle)
                                            .font(.caption.weight(.medium))
                                            .foregroundColor(.white)
                                    }
                                    .buttonStyle(.glassProminent)
                                    .tint(.white.opacity(0.3))
                                    .buttonBorderShape(.capsule)
                                } else {
                                    Button {
                                        showMoreMenu = false
                                        sessionManager.restoreSession(uuid: item.id)
                                    } label: {
                                        Text(item.displayTitle)
                                            .font(.caption.weight(.medium))
                                            .foregroundColor(.white)
                                    }
                                    .buttonStyle(.glass)
                                    .buttonBorderShape(.capsule)
                                }
                            }
                        }
                    }
                }
            }

            GlassEffectContainer(spacing: 12) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    if session.device.startApp.isEmpty {
                        menuTile(icon: "rectangle.on.rectangle", title: L("分离投屏", "App Cast")) {
                            showMoreMenu = false
                            session.openFocusedAppSession()
                        }
                    }
                    menuTile(icon: "pip.enter", title: L("最小化", "Minimize")) {
                        showMoreMenu = false
                        SessionManager.shared.minimizeActiveSession()
                    }
                    menuTile(icon: "rotate.right", title: L("旋转被控端", "Rotate Remote")) {
                        session.sendRotate()
                        showMoreMenu = false
                    }
                    menuTile(
                        icon: settings.autoRotate ? "arrow.triangle.2.circlepath" : "lock.rotation",
                        title: L("随屏旋转", "Auto-Rotate"),
                        glassTint: settings.autoRotate ? Color.blue.opacity(0.65) : nil
                    ) {
                        settings.autoRotate.toggle()
                    }
                    menuTile(
                        icon: session.showNavBar ? "menubar.rectangle" : "rectangle.bottomhalf.inset.filled",
                        title: L("导航栏", "Nav Bar"),
                        glassTint: session.showNavBar ? Color.blue.opacity(0.65) : nil
                    ) {
                        session.showNavBar.toggle()
                    }
                    menuTile(icon: "power", title: L("电源按键", "Power")) {
                        session.sendPowerToggle()
                        showMoreMenu = false
                    }
                    menuTile(
                        icon: session.lightOn ? "lightbulb.fill" : "lightbulb.slash",
                        title: L("背光开关", "Backlight"),
                        glassTint: session.lightOn ? Color.blue.opacity(0.65) : nil
                    ) {
                        session.toggleLight()
                    }
                    menuTile(icon: "keyboard", title: L("输入文本", "Input Text")) {
                        showMoreMenu = false
                        showInputSheet = true
                    }
                    menuTile(icon: "xmark.circle", title: L("断开连接", "Disconnect"), tint: .white, glassTint: AppTheme.alert) {
                        showMoreMenu = false
                        session.close(userInitiated: true)
                    }
                }
            }
        }
        .padding(20)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .environment(\.colorScheme, .dark)
        .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
        .padding(.horizontal, 28)
    }

    @ViewBuilder
    private func menuTile(
        icon: String,
        title: String,
        tint: Color = .white,
        glassTint: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        if let glassTint {
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(tint)
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(tint)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 5)
            }
            .buttonStyle(.glassProminent)
            .tint(glassTint)
            .buttonBorderShape(.roundedRectangle(radius: 14))
        } else {
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(tint)
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(tint)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 5)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.roundedRectangle(radius: 14))
        }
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

    private var inputTextSheet: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Picker("", selection: $liveKeyMode) {
                    Text(L("文本发送", "Send Text")).tag(false)
                    Text(L("实时键盘（密码/锁屏）", "Live Keys (Password)")).tag(true)
                }
                .pickerStyle(.segmented)
                .onChange(of: liveKeyMode) { _, _ in
                    lastLiveText = ""
                    inputText = ""
                    isInputFocused = true
                }

                TextField(
                    liveKeyMode
                        ? L("实时键传已开启：点击输入密码/按键，回车自动确认", "Live key mode on: keystrokes, backspace & Return go straight to phone")
                        : L("先点选被控端输入框，再输入文本（支持中英文与表情）…", "Tap target field on remote phone, then type text…"),
                    text: $inputText,
                    axis: .vertical
                )
                .lineLimit(4...7)
                .focused($isInputFocused)
                .autocorrectionDisabled(liveKeyMode)
                .textInputAutocapitalization(liveKeyMode ? .never : .sentences)
                .padding(14)
                .glassEffect(.regular, in: .rect(cornerRadius: 18))
                .onChange(of: inputText) { _, newValue in
                    guard liveKeyMode else { return }
                    handleLiveInputChange(newValue)
                }

                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        Button {
                            if liveKeyMode && !inputText.isEmpty {
                                inputText.removeLast()
                            } else {
                                session.sendKey(ControlPacket.keycodeDel)
                            }
                        } label: {
                            Label(L("退格", "Backspace"), systemImage: "delete.left")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.roundedRectangle(radius: 12))

                        Button {
                            session.sendKey(ControlPacket.keycodeEnter)
                        } label: {
                            Label(L("回车", "Enter"), systemImage: "return")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.roundedRectangle(radius: 12))

                        if !inputText.isEmpty {
                            Button {
                                lastLiveText = ""
                                inputText = ""
                            } label: {
                                Label(L("清空", "Clear"), systemImage: "xmark.circle")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.roundedRectangle(radius: 12))
                        }
                    }
                }

                if !liveKeyMode {
                    GlassEffectContainer(spacing: 12) {
                        HStack(spacing: 12) {
                            Button {
                                let textToSend = inputText
                                inputText = ""
                                session.sendInputText(textToSend, forceKeyEvents: true)
                            } label: {
                                Label(L("逐键输入", "As Keys"), systemImage: "keyboard")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 4)
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.roundedRectangle(radius: 14))
                            .disabled(inputText.isEmpty)

                            Button {
                                let textToSend = inputText
                                inputText = ""
                                session.sendPasteText(textToSend)
                                showInputSheet = false
                            } label: {
                                Label(L("发送文本", "Send Text"), systemImage: "paperplane.fill")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 4)
                            }
                            .buttonStyle(.glassProminent)
                            .buttonBorderShape(.roundedRectangle(radius: 14))
                            .disabled(inputText.isEmpty)
                        }
                    }
                }

                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle(L("输入控制", "Input"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭", "Close")) { showInputSheet = false }
                }
            }
            .onAppear {
                lastLiveText = ""
                inputText = ""
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    isInputFocused = true
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func handleLiveInputChange(_ newValue: String) {
        guard newValue != lastLiveText else { return }

        if newValue.contains("\n") {
            let previous = lastLiveText
            let clean = newValue.replacingOccurrences(of: "\n", with: "")
            if clean.hasPrefix(previous) && clean.count > previous.count {
                let added = String(clean.dropFirst(previous.count))
                session.sendInputText(added, forceKeyEvents: true)
            }
            session.sendKey(ControlPacket.keycodeEnter)
            lastLiveText = clean
            if inputText != clean {
                inputText = clean
            }
            return
        }

        if newValue.hasPrefix(lastLiveText) {
            let added = String(newValue.dropFirst(lastLiveText.count))
            lastLiveText = newValue
            if !added.isEmpty {
                session.sendInputText(added, forceKeyEvents: true)
            }
        } else if lastLiveText.hasPrefix(newValue) {
            let delCount = lastLiveText.count - newValue.count
            lastLiveText = newValue
            for _ in 0..<delCount {
                session.sendKey(ControlPacket.keycodeDel)
            }
        } else {
            let delCount = lastLiveText.count
            lastLiveText = newValue
            for _ in 0..<delCount {
                session.sendKey(ControlPacket.keycodeDel)
            }
            if !newValue.isEmpty {
                session.sendInputText(newValue, forceKeyEvents: true)
            }
        }
    }
}
