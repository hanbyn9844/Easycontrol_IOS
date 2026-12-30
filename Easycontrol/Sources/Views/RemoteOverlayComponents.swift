import SwiftUI

/// Shared glass control menu used by both the fullscreen floating ball and small floating windows.
struct RemoteControlMenuCard: View {
    @ObservedObject var session: RemoteSession
    let isWindowMode: Bool
    let onDismiss: () -> Void
    let onShowInput: () -> Void
    var onSelectWindowSession: ((RemoteSession) -> Void)? = nil

    @ObservedObject private var sessionManager = SessionManager.shared
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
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
                                sessionSwitcherChip(for: item)
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text(L("视图与窗口", "Display & Window"))
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.white.opacity(0.58))
                    .padding(.leading, 4)

                GlassEffectContainer(spacing: 10) {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        if isWindowMode {
                            menuTile(icon: "arrow.up.left.and.arrow.down.right", title: L("全屏显示", "Fullscreen")) {
                                let targetId = session.id
                                onDismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                                    sessionManager.maximizeSession(uuid: targetId)
                                }
                            }
                        } else {
                            menuTile(icon: "macwindow", title: L("窗口模式", "Window")) {
                                onDismiss()
                                sessionManager.moveActiveToWindow()
                            }
                        }

                        menuTile(icon: "pip.enter", title: L("最小化", "Minimize")) {
                            let targetId = session.id
                            onDismiss()
                            if isWindowMode {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                                    sessionManager.minimizeWindow(uuid: targetId)
                                }
                            } else {
                                sessionManager.minimizeActiveSession()
                            }
                        }

                        menuTile(
                            icon: settings.autoRotate ? "arrow.triangle.2.circlepath" : "lock.rotation",
                            title: L("允许横屏", "Landscape"),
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
                    }
                }

                Text(L("设备控制", "Device Controls"))
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.white.opacity(0.58))
                    .padding(.leading, 4)
                    .padding(.top, 2)

                GlassEffectContainer(spacing: 10) {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        menuTile(
                            icon: session.lightOn ? "lightbulb.fill" : "lightbulb.slash",
                            title: L("背光开关", "Backlight"),
                            glassTint: session.lightOn ? Color.blue.opacity(0.65) : nil
                        ) {
                            session.toggleLight()
                        }

                        menuTile(icon: "rotate.right", title: L("旋转被控端", "Rotate Remote")) {
                            session.sendRotate()
                            onDismiss()
                        }

                        menuTile(icon: "keyboard", title: L("输入文本", "Input Text")) {
                            onDismiss()
                            onShowInput()
                        }

                        menuTile(icon: "power", title: L("电源按键", "Power")) {
                            session.sendPowerToggle()
                            onDismiss()
                        }
                    }
                }

                if session.device.isCameraRelayEnabled {
                    let quality = session.device.cameraRelayQuality
                    let qualityIcon: String = {
                        switch quality {
                        case .hd: return "camera.aperture"
                        case .balanced: return "dial.medium"
                        case .lowLatency: return "bolt.horizontal.circle"
                        }
                    }()
                    let qualityTint: Color = {
                        switch quality {
                        case .hd: return Color.blue.opacity(0.55)
                        case .balanced: return Color.teal.opacity(0.55)
                        case .lowLatency: return Color.orange.opacity(0.55)
                        }
                    }()
                    menuTile(
                        icon: qualityIcon,
                        title: "\(L("摄像头画质", "Camera"))：\(quality.displayTitle)",
                        glassTint: qualityTint,
                        centered: true
                    ) {
                        session.toggleCameraQuality()
                    }
                }

                if session.device.startApp.isEmpty {
                    menuTile(icon: "rectangle.on.rectangle", title: L("分离当前应用投屏", "Cast Current App"), centered: true) {
                        onDismiss()
                        session.openFocusedAppSession()
                    }
                }

                menuTile(icon: "xmark.circle", title: L("断开连接", "Disconnect"), tint: .white, glassTint: AppTheme.alert, centered: true) {
                    onDismiss()
                    session.close(userInitiated: true)
                }
                .padding(.top, 2)
            }
        }
        .padding(18)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .environment(\.colorScheme, .dark)
        .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
        .padding(.horizontal, 24)
    }

    @ViewBuilder
    private func sessionSwitcherChip(for item: RemoteSession) -> some View {
        let isCurrent = item.id == session.id
        let action = {
            if isWindowMode {
                if item.isWindowed && !item.isMinimized {
                    sessionManager.bringWindowToFront(uuid: item.id)
                    onSelectWindowSession?(item)
                } else {
                    onDismiss()
                    sessionManager.restoreSession(uuid: item.id)
                }
            } else {
                onDismiss()
                sessionManager.maximizeSession(uuid: item.id)
            }
        }
        if isCurrent {
            Button(action: action) {
                Text(item.displayTitle)
                    .font(.caption.weight(.medium))
                    .foregroundColor(.white)
            }
            .buttonStyle(.glassProminent)
            .tint(.white.opacity(0.3))
            .buttonBorderShape(.capsule)
        } else {
            Button(action: action) {
                Text(item.displayTitle)
                    .font(.caption.weight(.medium))
                    .foregroundColor(.white)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
        }
    }

    @ViewBuilder
    private func menuTile(
        icon: String,
        title: String,
        tint: Color = .white,
        glassTint: Color? = nil,
        centered: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        if let glassTint {
            Button(action: action) {
                HStack(spacing: 8) {
                    if centered { Spacer(minLength: 0) }
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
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
                HStack(spacing: 8) {
                    if centered { Spacer(minLength: 0) }
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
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
}

/// Shared keyboard-docked remote input bar usable from fullscreen or small window mode.
struct RemoteDockedInputOverlay: View {
    @ObservedObject var session: RemoteSession
    let onDismiss: () -> Void

    @ObservedObject private var settings = AppSettings.shared
    @State private var inputText = ""
    @State private var liveKeyMode = false
    @State private var lastLiveText = ""
    @FocusState private var isInputFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Color.black.opacity(0.24)
                .ignoresSafeArea()
                .onTapGesture {
                    dismiss()
                }

            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Picker("", selection: $liveKeyMode) {
                        Text(L("文本发送", "Text")).tag(false)
                        Text(L("实时键盘 (密码)", "Live Keys")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: liveKeyMode) { _, _ in
                        lastLiveText = ""
                        inputText = ""
                        isInputFocused = true
                    }

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                }

                ZStack(alignment: .bottomTrailing) {
                    TextField(
                        liveKeyMode
                            ? L("实时键传已开启：按键、退格与回车直接传到手机", "Live keys on: keystrokes, Del & Enter go straight to phone")
                            : L("先点选被控端输入框，再输入文本（支持中英文）…", "Tap remote field first, then type text…"),
                        text: $inputText,
                        axis: .vertical
                    )
                    .lineLimit(2...4)
                    .focused($isInputFocused)
                    .autocorrectionDisabled(liveKeyMode)
                    .textInputAutocapitalization(liveKeyMode ? .never : .sentences)
                    .padding(.vertical, 12)
                    .padding(.leading, 12)
                    .padding(.trailing, inputText.isEmpty ? 12 : 34)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.8)
                    )
                    .onChange(of: inputText) { _, newValue in
                        guard liveKeyMode else { return }
                        handleLiveInputChange(newValue)
                    }

                    if !inputText.isEmpty {
                        Button {
                            lastLiveText = ""
                            inputText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundColor(.secondary.opacity(0.85))
                                .padding(10)
                        }
                        .buttonStyle(.plain)
                    }
                }

                GlassEffectContainer(spacing: 8) {
                    if liveKeyMode {
                        HStack(spacing: 8) {
                            Button {
                                if !inputText.isEmpty {
                                    inputText.removeLast()
                                } else {
                                    session.sendKey(ControlPacket.keycodeDel)
                                }
                            } label: {
                                Label(L("退格", "Backspace"), systemImage: "delete.left")
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.roundedRectangle(radius: 12))

                            Button {
                                session.sendKey(ControlPacket.keycodeEnter)
                            } label: {
                                Label(L("回车确认", "Enter"), systemImage: "return")
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.roundedRectangle(radius: 12))
                        }
                    } else {
                        HStack(spacing: 8) {
                            Button {
                                session.sendKey(ControlPacket.keycodeDel)
                            } label: {
                                Image(systemName: "delete.left")
                                    .font(.system(size: 15, weight: .medium))
                                    .frame(width: 30, height: 22)
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.roundedRectangle(radius: 12))

                            Button {
                                session.sendKey(ControlPacket.keycodeEnter)
                            } label: {
                                Image(systemName: "return")
                                    .font(.system(size: 15, weight: .medium))
                                    .frame(width: 30, height: 22)
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.roundedRectangle(radius: 12))

                            Button {
                                let textToSend = inputText
                                inputText = ""
                                session.sendInputText(textToSend, forceKeyEvents: true)
                            } label: {
                                Label(L("逐键", "Keys"), systemImage: "keyboard")
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.roundedRectangle(radius: 12))
                            .disabled(inputText.isEmpty)

                            Button {
                                let textToSend = inputText
                                inputText = ""
                                session.sendPasteText(textToSend)
                                dismiss()
                            } label: {
                                Label(L("发送", "Send"), systemImage: "paperplane.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.glassProminent)
                            .buttonBorderShape(.roundedRectangle(radius: 12))
                            .disabled(inputText.isEmpty)
                        }
                    }
                }
            }
            .padding(12)
            .glassEffect(.regular, in: .rect(cornerRadius: 22))
            .environment(\.colorScheme, settings.themeMode == .light ? .light : .dark)
            .shadow(color: .black.opacity(0.28), radius: 18, y: 4)
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
        .onAppear {
            lastLiveText = ""
            inputText = ""
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                isInputFocused = true
            }
        }
    }

    private func dismiss() {
        isInputFocused = false
        onDismiss()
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
