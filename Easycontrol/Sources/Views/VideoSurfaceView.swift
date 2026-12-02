import SwiftUI
import AVFoundation
import UIKit

struct VideoSurfaceView: UIViewRepresentable {
    let displayLayer: AVSampleBufferDisplayLayer
    let videoSize: CGSize
    let adaptiveCrop: Bool
    let onTouch: (UInt8, UInt8, Float, Float, Int32) -> Void
    let onViewportSize: (CGSize) -> Void
    let onLayerReady: () -> Void

    func makeUIView(context: Context) -> TouchVideoUIView {
        let view = TouchVideoUIView()
        view.onTouch = onTouch
        view.onViewportSize = onViewportSize
        view.onLayerReady = onLayerReady
        view.videoSize = videoSize
        view.adaptiveCrop = adaptiveCrop
        view.attach(displayLayer: displayLayer)
        return view
    }

    func updateUIView(_ uiView: TouchVideoUIView, context: Context) {
        uiView.videoSize = videoSize
        uiView.adaptiveCrop = adaptiveCrop
        uiView.onTouch = onTouch
        uiView.onViewportSize = onViewportSize
        uiView.onLayerReady = onLayerReady
        uiView.attach(displayLayer: displayLayer)
        uiView.setNeedsLayout()
    }

    static func dismantleUIView(_ uiView: TouchVideoUIView, coordinator: ()) {
        uiView.cancelAllTouches()
    }
}

final class TouchVideoUIView: UIView {
    private var attachedLayer: AVSampleBufferDisplayLayer?
    var videoSize: CGSize = CGSize(width: 1080, height: 2400)
    var adaptiveCrop: Bool = false
    var onTouch: ((UInt8, UInt8, Float, Float, Int32) -> Void)?
    var onViewportSize: ((CGSize) -> Void)?
    var onLayerReady: (() -> Void)?

    private var activeTouches: [ObjectIdentifier: (pointerId: UInt8, downTime: TimeInterval, lastPt: CGPoint)] = [:]
    private var lastReportedSize: CGSize = .zero
    private var hasNotifiedLayerReady = false
    private var touchDiagCount = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .black
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func attach(displayLayer: AVSampleBufferDisplayLayer) {
        if attachedLayer !== displayLayer || displayLayer.superlayer !== layer {
            attachedLayer?.removeFromSuperlayer()
            displayLayer.frame = videoFrameInBounds()
            displayLayer.videoGravity = adaptiveCrop ? .resizeAspectFill : .resizeAspect
            layer.insertSublayer(displayLayer, at: 0)
            attachedLayer = displayLayer
            touchDiagCount = 0
            AppLogger.log("VideoUI", "attach crop=\(adaptiveCrop) bounds=\(Int(bounds.width))x\(Int(bounds.height))")
            if bounds.width > 0 && bounds.height > 0 {
                onLayerReady?()
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil && bounds.width > 0 && bounds.height > 0 {
            onLayerReady?()
        }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            cancelAllTouches()
        }
    }

    func cancelAllTouches() {
        guard !activeTouches.isEmpty else { return }
        let pending = activeTouches
        activeTouches.removeAll()
        for (_, info) in pending {
            onTouch?(ControlPacket.actionUp, info.pointerId, 0.5, 0.5, 10)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rect = videoFrameInBounds()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        attachedLayer?.frame = rect
        attachedLayer?.videoGravity = adaptiveCrop ? .resizeAspectFill : .resizeAspect
        CATransaction.commit()

        if bounds.width > 0 && bounds.height > 0 {
            if !hasNotifiedLayerReady {
                hasNotifiedLayerReady = true
                onLayerReady?()
            }
            if bounds.size != lastReportedSize {
                lastReportedSize = bounds.size
                onViewportSize?(bounds.size)
            }
        }
    }

    private func videoFrameInBounds() -> CGRect {
        guard bounds.width > 0, bounds.height > 0, videoSize.width > 0, videoSize.height > 0 else {
            return bounds
        }
        if adaptiveCrop {
            return bounds
        }
        let viewAspect = bounds.width / bounds.height
        let videoAspect = videoSize.width / videoSize.height
        if viewAspect > videoAspect {
            let h = bounds.height
            let w = h * videoAspect
            return CGRect(x: (bounds.width - w) / 2, y: 0, width: w, height: h)
        } else {
            let w = bounds.width
            let h = w / videoAspect
            return CGRect(x: 0, y: (bounds.height - h) / 2, width: w, height: h)
        }
    }

    private func allocPointerId() -> UInt8? {
        let used = Set(activeTouches.values.map(\.pointerId))
        for i in UInt8(0)..<10 where !used.contains(i) {
            return i
        }
        return nil
    }

    private func normalizedPoint(for touch: UITouch) -> CGPoint {
        let rect = videoFrameInBounds()
        guard rect.width > 0, rect.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        let pt = touch.location(in: self)
        let nx = (pt.x - rect.minX) / rect.width
        let ny = (pt.y - rect.minY) / rect.height
        return CGPoint(x: nx, y: ny)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let key = ObjectIdentifier(touch)
            guard activeTouches[key] == nil, let pid = allocPointerId() else { continue }
            let loc = touch.location(in: self)
            let now = touch.timestamp
            activeTouches[key] = (pid, now, loc)
            let norm = normalizedPoint(for: touch)
            if touchDiagCount < 6 {
                touchDiagCount += 1
                AppLogger.log("Touch", "UI Down #\(touchDiagCount) pid=\(pid) norm=(\(String(format: "%.2f", norm.x)),\(String(format: "%.2f", norm.y))) bounds=\(Int(bounds.width))x\(Int(bounds.height))")
            }
            onTouch?(ControlPacket.actionDown, pid, Float(norm.x), Float(norm.y), 0)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let key = ObjectIdentifier(touch)
            guard var info = activeTouches[key] else { continue }
            let loc = touch.location(in: self)
            if abs(loc.x - info.lastPt.x) < 4 && abs(loc.y - info.lastPt.y) < 4 {
                continue
            }
            info.lastPt = loc
            activeTouches[key] = info
            let offsetMs = Int32(max(0, (touch.timestamp - info.downTime) * 1000))
            let norm = normalizedPoint(for: touch)
            onTouch?(ControlPacket.actionMove, info.pointerId, Float(norm.x), Float(norm.y), offsetMs)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTouches(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTouches(touches)
    }

    private func finishTouches(_ touches: Set<UITouch>) {
        for touch in touches {
            let key = ObjectIdentifier(touch)
            guard let info = activeTouches.removeValue(forKey: key) else { continue }
            let offsetMs = Int32(max(0, (touch.timestamp - info.downTime) * 1000))
            let norm = normalizedPoint(for: touch)
            if touchDiagCount <= 6 {
                AppLogger.log("Touch", "UI Up pid=\(info.pointerId) norm=(\(String(format: "%.2f", norm.x)),\(String(format: "%.2f", norm.y)))")
            }
            onTouch?(ControlPacket.actionUp, info.pointerId, Float(norm.x), Float(norm.y), offsetMs)
        }
    }
}
