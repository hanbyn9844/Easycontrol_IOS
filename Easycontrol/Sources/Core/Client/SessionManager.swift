import Foundation
import UIKit
import Combine

@MainActor
final class SessionManager: ObservableObject {
    static let shared = SessionManager()

    @Published private(set) var sessions: [RemoteSession] = []
    @Published var activeSessionId: String?

    var activeSession: RemoteSession? {
        guard let activeSessionId else { return nil }
        return sessions.first { $0.id == activeSessionId }
    }

    var minimizedSessions: [RemoteSession] {
        sessions.filter { $0.id != activeSessionId && $0.isConnected }
    }

    private init() {}

    func startSession(for device: Device) {
        if let existing = sessions.first(where: { $0.id == device.uuid }) {
            existing.isMinimized = false
            activeSessionId = existing.id
            return
        }
        let session = RemoteSession(device: device)
        sessions.append(session)
        activeSessionId = session.id
        session.start()
    }

    func minimizeActiveSession() {
        guard let active = activeSession else { return }
        active.isMinimized = true
        activeSessionId = nil
    }

    func restoreSession(uuid: String) {
        guard let session = sessions.first(where: { $0.id == uuid }) else { return }
        session.isMinimized = false
        activeSessionId = session.id
    }

    func removeSession(uuid: String) {
        sessions.removeAll { $0.id == uuid }
        if activeSessionId == uuid {
            activeSessionId = sessions.last?.id
        }
        if sessions.isEmpty {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
}
