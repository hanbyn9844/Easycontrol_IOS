import Foundation
import UIKit
import Combine

@MainActor
final class SessionManager: ObservableObject {
    static let shared = SessionManager()

    @Published private(set) var sessions: [RemoteSession] = []
    @Published var activeSessionId: String?
    @Published private(set) var windowOrder: [String] = []

    var activeSession: RemoteSession? {
        guard let activeSessionId else { return nil }
        return sessions.first { $0.id == activeSessionId }
    }

    var minimizedSessions: [RemoteSession] {
        sessions.filter { $0.id != activeSessionId && !$0.isWindowed && $0.isMinimized }
    }

    var windowedSessions: [RemoteSession] {
        let active = sessions.filter { $0.id != activeSessionId && $0.isWindowed && !$0.isMinimized }
        return active.sorted { a, b in
            let ia = windowOrder.firstIndex(of: a.id) ?? 0
            let ib = windowOrder.firstIndex(of: b.id) ?? 0
            return ia < ib
        }
    }

    private init() {}

    func startSession(for device: Device, sourceDeviceUuid: String? = nil) {
        if let existing = sessions.first(where: { $0.id == device.uuid }) {
            if existing.isWindowed && !existing.isMinimized {
                bringWindowToFront(uuid: existing.id)
                return
            }
            existing.isMinimized = false
            existing.isWindowed = false
            activeSessionId = existing.id
            return
        }
        let session = RemoteSession(device: device, sourceDeviceUuid: sourceDeviceUuid)
        let launchWindowed = !device.isTempDevice && !device.changeToFullOnConnect
        session.isMinimized = false
        session.isWindowed = launchWindowed
        sessions.append(session)
        if launchWindowed {
            bringWindowToFront(uuid: session.id)
        } else {
            activeSessionId = session.id
        }
        session.start()
    }

    func minimizeActiveSession() {
        guard let active = activeSession else { return }
        objectWillChange.send()
        active.releaseAllPointers()
        active.preferWindowOnRestore = false
        active.isWindowed = false
        active.isMinimized = true
        activeSessionId = nil
    }

    func moveActiveToWindow() {
        guard let active = activeSession else { return }
        objectWillChange.send()
        active.releaseAllPointers()
        active.preferWindowOnRestore = true
        active.isMinimized = false
        active.isWindowed = true
        bringWindowToFront(uuid: active.id)
        activeSessionId = nil
    }

    func minimizeWindow(uuid: String) {
        guard let session = sessions.first(where: { $0.id == uuid }) else { return }
        objectWillChange.send()
        session.releaseAllPointers()
        session.preferWindowOnRestore = true
        session.isWindowed = false
        session.isMinimized = true
    }

    func bringWindowToFront(uuid: String) {
        windowOrder.removeAll { $0 == uuid }
        windowOrder.append(uuid)
    }

    func restoreSession(uuid: String) {
        guard let session = sessions.first(where: { $0.id == uuid }) else { return }
        objectWillChange.send()
        session.releaseAllPointers()
        session.isMinimized = false
        if session.preferWindowOnRestore {
            session.isWindowed = true
            bringWindowToFront(uuid: session.id)
        } else {
            session.isWindowed = false
            activeSessionId = session.id
        }
    }

    func maximizeSession(uuid: String) {
        guard let session = sessions.first(where: { $0.id == uuid }) else { return }
        AppLogger.log("SessionMgr", "maximizeSession uuid=\(uuid)")
        objectWillChange.send()
        session.releaseAllPointers()
        session.preferWindowOnRestore = false
        session.isMinimized = false
        session.isWindowed = false
        activeSessionId = session.id
    }

    func removeSession(uuid: String) {
        sessions.removeAll { $0.id == uuid }
        windowOrder.removeAll { $0 == uuid }
        if activeSessionId == uuid {
            activeSessionId = sessions.first(where: { !$0.isWindowed && !$0.isMinimized })?.id
        }
        if sessions.isEmpty {
            UIApplication.shared.isIdleTimerDisabled = false
            BackgroundKeepAlive.shared.stopIfIdle()
        }
    }
}
