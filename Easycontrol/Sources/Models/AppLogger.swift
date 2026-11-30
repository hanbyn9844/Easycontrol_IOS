import Foundation
import Combine

@MainActor
final class AppLogger: ObservableObject {
    static let shared = AppLogger()
    nonisolated(unsafe) static var isEnabled: Bool = UserDefaults.standard.object(forKey: "enableLogging") as? Bool ?? false

    @Published private(set) var entries: [String] = []
    private let maxEntries = 400
    private let formatter: DateFormatter

    private init() {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss.SSS"
        df.timeZone = TimeZone(identifier: "Asia/Shanghai")
        self.formatter = df
    }

    nonisolated static func log(_ tag: String, _ message: String) {
        guard isEnabled else { return }
        Task { @MainActor in
            shared.append(tag: tag, message: message)
        }
    }

    private func append(tag: String, message: String) {
        guard Self.isEnabled else { return }
        let ts = formatter.string(from: Date())
        let line = "[\(ts)] [\(tag)] \(message)"
        entries.append(line)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
    }

    func clear() {
        entries.removeAll()
    }

    var fullText: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let time = Bundle.main.infoDictionary?["BuildTime"] as? String ?? "?"
        let sha = Bundle.main.infoDictionary?["BuildCommit"] as? String ?? "?"
        let header = "=== Easycontrol iOS v\(ver) (\(build)) | \(time) | \(sha) ==="
        return ([header] + entries).joined(separator: "\n")
    }
}
