import SwiftUI

struct FloatingWindowsOverlay: View {
    let containerSize: CGSize
    @ObservedObject private var sessionManager = SessionManager.shared

    var body: some View {
        let windowed = sessionManager.windowedSessions
        ZStack(alignment: .topLeading) {
            ForEach(Array(windowed.enumerated()), id: \.element.id) { index, session in
                FloatingSessionWindow(
                    session: session,
                    initialIndex: index,
                    containerSize: containerSize
                )
                .zIndex(Double(index + 1))
            }
        }
        .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
        .allowsHitTesting(!windowed.isEmpty)
    }
}

private struct FloatingSessionWindow: View {
    @ObservedObject var session: RemoteSession
    let initialIndex: Int
    let containerSize: CGSize

    @ObservedObject private var sessionManager = SessionManager.shared

    @State private var origin: CGPoint = .zero
    @State private var dragDelta: CGSize = .zero
    @State private var width: CGFloat = 220
    @State private var resizeStartWidth: CGFloat?
    @State private var pinchStartWidth: CGFloat?
    @State private var hasInitialized = false

    private let titleBarHeight: CGFloat = 34

    var body: some View {
        let aspect: CGFloat = (session.videoSize.width > 0 && session.videoSize.height > 0)
            ? (session.videoSize.width / session.videoSize.height)
            : (9.0 / 20.0)
        let minW: CGFloat = 135
        let maxW: CGFloat = max(180, containerSize.width - 16)
        let curW = min(max(minW, width), maxW)
        let navH: CGFloat = (session.showNavBar && session.device.startApp.isEmpty) ? 28 : 0
        let rawVideoH = curW / max(0.25, aspect)
        let maxVideoH = max(160, containerSize.height - 130 - titleBarHeight - navH)
        let videoH = min(rawVideoH, maxVideoH)
        let displayW = (rawVideoH > maxVideoH) ? max(minW, videoH * aspect) : curW
        let totalH = titleBarHeight + videoH + navH

        let curX = min(max(6, origin.x + dragDelta.width), max(6, containerSize.width - displayW - 6))
        let curY = min(max(8, origin.y + dragDelta.height), max(8, containerSize.height - totalH - 8))

        VStack(spacing: 0) {
            // Draggable Title Bar
            HStack(spacing: 6) {
                Circle()
                    .fill(session.isConnected ? Color.green : (session.errorMessage != nil ? Color.red : Color.orange))
                    .frame(width: 7, height: 7)

                Text(session.displayTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button {
                    sessionManager.restoreSession(uuid: session.id)
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white.opacity(0.9))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    sessionManager.minimizeWindow(uuid: session.id)
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white.opacity(0.85))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    session.close(userInitiated: true)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.white.opacity(0.85))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .frame(height: titleBarHeight)
            .background(.ultraThinMaterial)
            .environment(\.colorScheme, .dark)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("mainRoot"))
                    .onChanged { value in
                        sessionManager.bringWindowToFront(uuid: session.id)
                        dragDelta = value.translation
                    }
                    .onEnded { value in
                        let nextX = min(max(6, origin.x + value.translation.width), max(6, containerSize.width - displayW - 6))
                        let nextY = min(max(8, origin.y + value.translation.height), max(8, containerSize.height - totalH - 8))
                        origin = CGPoint(x: nextX, y: nextY)
                        dragDelta = .zero
                    }
            )

            // Video + Overlay Content
            ZStack {
                Color.black

                VideoSurfaceView(
                    displayLayer: session.displayLayer,
                    videoSize: session.videoSize,
                    adaptiveCrop: false,
                    onTouch: { action, pid, x, y, offset in
                        sessionManager.bringWindowToFront(uuid: session.id)
                        session.sendTouch(action: action, pointerId: pid, x: x, y: y, offsetTime: offset)
                    },
                    onViewportSize: { _ in },
                    onLayerReady: {
                        session.replayKeyFrameIfNeeded()
                    }
                )
                .opacity(session.isVideoReady && session.errorMessage == nil ? 1 : 0)

                if let err = session.errorMessage {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(AppTheme.alert)
                        Text(err)
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.85))
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                        Button(L("重试", "Retry")) {
                            session.start()
                        }
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.glassProminent)
                    }
                    .padding(10)
                } else if !session.isVideoReady {
                    VStack(spacing: 8) {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.9)
                        Text(session.isConnected ? L("准备画面…", "Preparing…") : session.progressText)
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.85))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    }
                    .padding(8)
                }
            }
            .frame(width: displayW, height: videoH)
            .clipped()

            if navH > 0 {
                HStack(spacing: 0) {
                    Button { session.sendBack() } label: {
                        Image(systemName: "chevron.backward")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white.opacity(0.88))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .buttonStyle(.plain)

                    Button { session.sendHome() } label: {
                        Image(systemName: "circle")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white.opacity(0.88))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .buttonStyle(.plain)

                    Button { session.sendSwitch() } label: {
                        Image(systemName: "square")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white.opacity(0.88))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .buttonStyle(.plain)
                }
                .frame(height: navH)
                .background(Color.black.opacity(0.9))
            }
        }
        .frame(width: displayW, height: totalH)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
        )
        .overlay(alignment: .bottomTrailing) {
            resizeHandle(aspect: aspect, minW: minW, maxW: maxW)
        }
        .shadow(color: .black.opacity(0.36), radius: 18, y: 8)
        .position(x: curX + displayW / 2, y: curY + totalH / 2)
        .simultaneousGesture(
            MagnificationGesture()
                .onChanged { scale in
                    sessionManager.bringWindowToFront(uuid: session.id)
                    if pinchStartWidth == nil {
                        pinchStartWidth = displayW
                    }
                    let base = pinchStartWidth ?? displayW
                    width = min(max(minW, base * scale), maxW)
                }
                .onEnded { _ in
                    pinchStartWidth = nil
                }
        )
        .onAppear {
            if !hasInitialized {
                hasInitialized = true
                let defaultW = min(max(175, containerSize.width * 0.54), maxW)
                width = defaultW
                let step = CGFloat(initialIndex % 4)
                let startX = min(max(14, containerSize.width - defaultW - 18 - step * 20), max(14, containerSize.width - defaultW - 10))
                let startY = min(max(78, 86 + step * 34), max(78, containerSize.height - 320))
                origin = CGPoint(x: startX, y: startY)
            }
        }
    }

    private func resizeHandle(aspect: CGFloat, minW: CGFloat, maxW: CGFloat) -> some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.white.opacity(0.88))
                .rotationEffect(.degrees(90))
                .padding(5)
                .background(Color.black.opacity(0.55), in: Circle())
        }
        .frame(width: 34, height: 34, alignment: .bottomTrailing)
        .padding(4)
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("mainRoot"))
                .onChanged { value in
                    sessionManager.bringWindowToFront(uuid: session.id)
                    if resizeStartWidth == nil {
                        resizeStartWidth = width
                    }
                    let baseW = resizeStartWidth ?? width
                    let delta = abs(value.translation.width) >= abs(value.translation.height)
                        ? value.translation.width
                        : value.translation.height * max(0.35, aspect)
                    width = min(max(minW, baseW + delta), maxW)
                }
                .onEnded { _ in
                    resizeStartWidth = nil
                }
        )
    }
}
