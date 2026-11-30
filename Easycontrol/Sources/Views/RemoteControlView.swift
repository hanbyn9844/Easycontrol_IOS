import SwiftUI

struct RemoteControlView: View {
    @ObservedObject var session: RemoteSession
    @ObservedObject var settings = AppSettings.shared

    @State private var showMoreMenu = false
    @State private var showInputSheet = false
    @State private var showLogSheet = false
    @State private var copiedLogTip = false
    @State private var inputText = ""
    @State private var moreOffset: CGSize = .zero
    @State private var morePos: CGPoint = CGPoint(x: 34, y: 180)
    @State private var moreEdge: Int = 1 // 0=free, -1=left, 1=right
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

                // Draggable edge-snapping More button
                if session.isConnected {
                    moreFloatingButton(in: geo.size)
                }

                // More Menu Drawer
                if showMoreMenu {
                    Color.black.opacity(0.45)
                        .ignoresSafeArea()
                        .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { showMoreMenu = false } }

                    moreMenuCard
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                }

                // Connecting Overlay
                if session.isConnecting {
                    connectingOverlay
                }

                // Error Overlay
                if let err = session.errorMessage {
                    errorOverlay(err)
                }
            }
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
                        x = 21
                    } else if savedEdge == 1 {
                        x = geo.size.width - 21
                    } else if let savedX, savedX > 0 {
                        x = min(max(21, CGFloat(savedX) * geo.size.width), geo.size.width - 21)
                    } else {
                        x = geo.size.width - 21
                    }
                    morePos = CGPoint(x: x, y: y)
                }
            }
            .onChange(of: session.videoSize) { _, newSize in
                guard settings.autoRotate, newSize.width > 0, newSize.height > 0 else { return }
                let isLandscape = newSize.width > newSize.height
                if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
                    scene.requestGeometryUpdate(.iOS(interfaceOrientations: isLandscape ? .landscapeRight : .portrait)) { _ in }
                }
            }
        }
        .statusBarHidden(true)
        .sheet(isPresented: $showInputSheet) {
            inputTextSheet
        }
        .sheet(isPresented: $showLogSheet) {
            DiagnosticLogView()
        }
    }

    private var navBar: some View {
        HStack {
            Button { session.sendBack() } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if session.device.startApp.isEmpty {
                Button { session.sendHome() } label: {
                    Image(systemName: "circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(.white.opacity(0.85))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Button { session.sendSwitch() } label: {
                    Image(systemName: "square")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.white.opacity(0.85))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(height: 44)
        .background(Color.black.opacity(0.92))
    }

    private func moreFloatingButton(in size: CGSize) -> some View {
        let tuckedOffset: CGFloat = (!showMoreMenu && !isDraggingMore)
            ? (moreEdge == -1 ? -14 : (moreEdge == 1 ? 14 : 0))
            : 0
        let curX = min(max(21, morePos.x + moreOffset.width), max(21, size.width - 21)) + tuckedOffset
        let curY = min(max(60, morePos.y + moreOffset.height), max(60, size.height - 80))

        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                showMoreMenu.toggle()
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 42, height: 42)
                .background(Color(hex: 0x2E2E2E).opacity(isDraggingMore ? 0.95 : 0.85))
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.white.opacity(isDraggingMore ? 0.4 : 0.22), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: isDraggingMore ? 10 : 6, y: 2)
                .scaleEffect(isDraggingMore ? 1.12 : 1.0)
        }
        .position(x: curX, y: curY)
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    if !isDraggingMore {
                        withAnimation(.easeOut(duration: 0.12)) {
                            isDraggingMore = true
                        }
                    }
                    moreOffset = value.translation
                }
                .onEnded { value in
                    let maxX = max(21, size.width - 21)
                    let maxY = max(60, size.height - 80)
                    let rawX = min(max(21, morePos.x + value.translation.width), maxX)
                    let rawY = min(max(60, morePos.y + value.translation.height), maxY)
                    let snapThreshold: CGFloat = 46

                    let newEdge: Int
                    let finalX: CGFloat
                    if rawX <= snapThreshold {
                        newEdge = -1
                        finalX = 21
                    } else if rawX >= size.width - snapThreshold {
                        newEdge = 1
                        finalX = maxX
                    } else {
                        newEdge = 0
                        finalX = rawX
                    }

                    withAnimation(.spring(response: 0.34, dampingFraction: 0.76)) {
                        isDraggingMore = false
                        moreEdge = newEdge
                        morePos = CGPoint(x: finalX, y: rawY)
                        moreOffset = .zero
                    }

                    if !session.device.isTempDevice && size.width > 0 && size.height > 0 {
                        let key = "more_btn_\(session.device.uuid)"
                        UserDefaults.standard.set(Double(finalX / size.width), forKey: "\(key)_x")
                        UserDefaults.standard.set(Double(rawY / size.height), forKey: "\(key)_y")
                        UserDefaults.standard.set(newEdge, forKey: "\(key)_edge")
                    }
                }
        )
    }

    private var moreMenuCard: some View {
        VStack(spacing: 12) {
            Text(session.device.name)
                .font(.headline)
                .foregroundColor(.white)
                .padding(.bottom, 4)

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
                menuTile(icon: "rotate.right", title: L("旋转屏幕", "Rotate")) {
                    session.sendRotate()
                    showMoreMenu = false
                }
                menuTile(icon: session.showNavBar ? "menubar.rectangle" : "rectangle.bottomhalf.inset.filled", title: L("导航栏", "Nav Bar")) {
                    session.showNavBar.toggle()
                    showMoreMenu = false
                }
                menuTile(icon: "power", title: L("电源按键", "Power")) {
                    session.sendPowerToggle()
                    showMoreMenu = false
                }
                menuTile(icon: session.lightOn ? "lightbulb.slash" : "lightbulb", title: L("背光开关", "Backlight")) {
                    session.toggleLight()
                    showMoreMenu = false
                }
                menuTile(icon: "keyboard", title: L("输入文本", "Input Text")) {
                    showMoreMenu = false
                    showInputSheet = true
                }
                menuTile(icon: "xmark.circle", title: L("断开连接", "Disconnect"), tint: AppTheme.alert) {
                    showMoreMenu = false
                    session.close(userInitiated: true)
                }
            }
        }
        .padding(20)
        .background(Color(hex: 0x1F1F23).opacity(0.95))
        .cornerRadius(20)
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.white.opacity(0.12), lineWidth: 1))
        .padding(.horizontal, 28)
    }

    private func menuTile(icon: String, title: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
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
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.08))
            .cornerRadius(12)
        }
    }

    private var connectingOverlay: some View {
        VStack(spacing: 16) {
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle(tint: .white))
                .scaleEffect(1.25)
            Text(session.progressText)
                .font(.subheadline)
                .foregroundColor(.white)
            Button(L("取消", "Cancel")) {
                session.cancelConnect()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundColor(.white.opacity(0.85))
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.15))
            .cornerRadius(10)
        }
        .padding(28)
        .background(Color(hex: 0x1E1E22).opacity(0.92))
        .cornerRadius(18)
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
                .foregroundColor(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(Color.white.opacity(0.15))
                .cornerRadius(10)

                Button(L("重试", "Retry")) {
                    session.start()
                }
                .foregroundColor(.black)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(Color.white)
                .cornerRadius(10)
            }

            HStack(spacing: 12) {
                Button(copiedLogTip ? L("已复制日志", "Copied") : L("复制日志", "Copy Log")) {
                    UIPasteboard.general.string = AppLogger.shared.fullText
                    copiedLogTip = true
                }
                .font(.caption.weight(.medium))
                .foregroundColor(.white.opacity(0.85))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.12))
                .cornerRadius(8)

                Button(L("查看日志", "View Log")) {
                    showLogSheet = true
                }
                .font(.caption.weight(.medium))
                .foregroundColor(.white.opacity(0.85))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.12))
                .cornerRadius(8)
            }
        }
        .padding(24)
        .background(Color(hex: 0x1E1E22).opacity(0.95))
        .cornerRadius(18)
        .padding(.horizontal, 32)
    }

    private var inputTextSheet: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text(L("在此输入，ASCII 按键将实时同步到被控端（需先点中被控端输入框）", "Type here to send ASCII keystrokes in real time"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                TextField(L("输入内容…", "Enter text…"), text: $inputText)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)

                HStack(spacing: 12) {
                    Button {
                        session.sendKey(ControlPacket.keycodeDel)
                    } label: {
                        Label(L("退格", "Backspace"), systemImage: "delete.left")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        let textToSend = inputText
                        inputText = ""
                        session.sendInputText(textToSend)
                    } label: {
                        Label(L("发送", "Send"), systemImage: "paperplane.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(inputText.isEmpty)
                }
                Spacer()
            }
            .padding()
            .navigationTitle(L("输入文本", "Input Text"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭", "Close")) { showInputSheet = false }
                }
            }
        }
    }
}
