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
    @State private var resizeStartOriginX: CGFloat?
    @State private var pinchStartWidth: CGFloat?
    @State private var hasInitialized = false

    private let titleBarHeight: CGFloat = 36

    var body: some View {
        let aspect: CGFloat = (session.videoSize.width > 0 && session.videoSize.height > 0)
            ? (session.videoSize.width / session.videoSize.height)
            : (9.0 / 20.0)
        let minW: CGFloat = 135
        let maxW: CGFloat = max(180, containerSize.width - 16)
        let curW = min(max(minW, width), maxW)
        let navH: CGFloat = (session.showNavBar && session.device.startApp.isEmpty) ? 26 : 0
        let rawVideoH = curW / max(0.25, aspect)
        let maxVideoH = max(160, containerSize.height - 130 - titleBarHeight - navH)
        let videoH = min(rawVideoH, maxVideoH)
        let displayW = (rawVideoH > maxVideoH) ? max(minW, videoH * aspect) : curW
        let totalH = titleBarHeight + videoH + navH

        let curX = min(max(6, origin.x + dragDelta.width), max(6, containerSize.width - displayW - 6))
        let curY = min(max(8, origin.y + dragDelta.height), max(8, containerSize.height - totalH - 8))

        VStack(spacing: 0) {
            // Top iOS-style Grabber Pill + Compact Header
            VStack(spacing: 3) {
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(0.68))
                    .frame(width: 30, height: 3.5)
                    .padding(.top, 5)

                HStack(spacing: 4) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(session.isConnected ? Color.green : (session.errorMessage != nil ? Color.red : Color.orange))
                            .frame(width: 6, height: 6)

                        Text(session.displayTitle)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)

                        Spacer(minLength: 2)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 3, coordinateSpace: .named("mainRoot"))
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

                    HStack(spacing: 2) {
                        Button {
                            sessionManager.minimizeWindow(uuid: session.id)
                        } label: {
                            Image(systemName: "minus")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.white.opacity(0.9))
                                .frame(width: 20, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            sessionManager.restoreSession(uuid: session.id)
                        } label: {
                            Image(systemName: "square")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.white.opacity(0.92))
                                .frame(width: 20, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            session.close(userInitiated: true)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.white.opacity(0.9))
                                .frame(width: 20, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 3)
            }
            .frame(height: titleBarHeight)
            .background(.ultraThinMaterial)
            .environment(\.colorScheme, .dark)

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
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white.opacity(0.88))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .buttonStyle(.plain)

                    Button { session.sendHome() } label: {
                        Image(systemName: "circle")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white.opacity(0.88))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .buttonStyle(.plain)

                    Button { session.sendSwitch() } label: {
                        Image(systemName: "square")
                            .font(.system(size: 10, weight: .semibold))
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
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
        )
        .overlay(alignment: .bottomLeading) {
            bottomLeftResizeHandle(aspect: aspect, minW: minW, maxW: maxW, currentW: displayW)
        }
        .overlay(alignment: .bottomTrailing) {
            bottomRightResizeHandle(aspect: aspect, minW: minW, maxW: maxW)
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

    private func bottomRightResizeHandle(aspect: CGFloat, minW: CGFloat, maxW: CGFloat) -> some View {
        CurvedCornerGrip(isLeading: false)
            .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
            .shadow(color: .black.opacity(0.55), radius: 2)
            .frame(width: 20, height: 20)
            .padding(3)
            .frame(width: 34, height: 34, alignment: .bottomTrailing)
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

    private func bottomLeftResizeHandle(aspect: CGFloat, minW: CGFloat, maxW: CGFloat, currentW: CGFloat) -> some View {
        CurvedCornerGrip(isLeading: true)
            .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
            .shadow(color: .black.opacity(0.55), radius: 2)
            .frame(width: 20, height: 20)
            .padding(3)
            .frame(width: 34, height: 34, alignment: .bottomLeading)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("mainRoot"))
                    .onChanged { value in
                        sessionManager.bringWindowToFront(uuid: session.id)
                        if resizeStartWidth == nil {
                            resizeStartWidth = currentW
                            resizeStartOriginX = origin.x
                        }
                        let baseW = resizeStartWidth ?? currentW
                        let startX = resizeStartOriginX ?? origin.x
                        let rightEdge = startX + baseW
                        let delta = abs(value.translation.width) >= abs(value.translation.height)
                            ? -value.translation.width
                            : value.translation.height * max(0.35, aspect)
                        let upperBoundW = min(maxW, max(minW, rightEdge - 6))
                        let newW = min(max(minW, baseW + delta), upperBoundW)
                        width = newW
                        origin.x = max(6, rightEdge - newW)
                    }
                    .onEnded { _ in
                        resizeStartWidth = nil
                        resizeStartOriginX = nil
                    }
            )
    }
}

private struct CurvedCornerGrip: Shape {
    let isLeading: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = min(rect.width, rect.height) - 3
        if isLeading {
            let center = CGPoint(x: rect.minX + 2 + r, y: rect.maxY - 2 - r)
            path.addArc(center: center, radius: r, startAngle: .degrees(95), endAngle: .degrees(175), clockwise: false)
        } else {
            let center = CGPoint(x: rect.maxX - 2 - r, y: rect.maxY - 2 - r)
            path.addArc(center: center, radius: r, startAngle: .degrees(5), endAngle: .degrees(85), clockwise: false)
        }
        return path
    }
}
