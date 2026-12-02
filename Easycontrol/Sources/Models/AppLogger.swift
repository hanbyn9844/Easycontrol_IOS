import Foundation
import Combine

@_silgen_name("installEasycontrolCrashHandler")
private func installEasycontrolCrashHandler(_ logPath: UnsafePointer<CChar>)

@MainActor
final class AppLogger: ObservableObject {
    static let shared = AppLogger()
    nonisolated(unsafe) static var isEnabled: Bool = UserDefaults.standard.object(forKey: "enableLogging") as? Bool ?? false

    @Published private(set) var entries: [String] = []
    private static let maxEntries = 400
    private static let fileLock = NSLock()
    private static let logFileURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("diagnostic_log.txt")
    }()
    private static let sharedFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss.SSS"
        df.timeZone = TimeZone(identifier: "Asia/Shanghai")
        return df
    }()

    private init() {
        Self.fileLock.lock()
        let saved = (try? String(contentsOf: Self.logFileURL, encoding: .utf8)) ?? ""
        Self.fileLock.unlock()
        if !saved.isEmpty {
            let lines = saved.components(separatedBy: .newlines).filter { !$0.isEmpty }
            entries = Array(lines.suffix(Self.maxEntries))
        }
    }

    nonisolated static func installCrashHandler() {
        logFileURL.path.withCString { cPath in
            installEasycontrolCrashHandler(cPath)
        }
        NSSetUncaughtExceptionHandler(easycontrolUncaughtExceptionHandler)
    }

    nonisolated static func log(_ tag: String, _ message: String) {
        guard isEnabled else { return }
        let line = formattedLine(tag: tag, message: message)
        persistLine(line)
        Task { @MainActor in
            shared.appendLine(line)
        }
    }

    nonisolated static func recordUrgent(tag: String, message: String) {
        let line = formattedLine(tag: tag, message: message)
        persistLine(line)
        Task { @MainActor in
            shared.appendLine(line)
        }
    }

    nonisolated private static func formattedLine(tag: String, message: String) -> String {
        fileLock.lock()
        let ts = sharedFormatter.string(from: Date())
        fileLock.unlock()
        return "[\(ts)] [\(tag)] \(message)"
    }

    nonisolated private static func persistLine(_ line: String) {
        fileLock.lock()
        defer { fileLock.unlock() }
        let payload = Data((line + "\n").utf8)
        if FileManager.default.fileExists(atPath: logFileURL.path),
           let handle = try? FileHandle(forWritingTo: logFileURL) {
            handle.seekToEndOfFile()
            handle.write(payload)
            try? handle.close()
            // Trim file if it grows above 64 KB
            if let attrs = try? FileManager.default.attributesOfItem(atPath: logFileURL.path),
               let size = attrs[.size] as? NSNumber, size.intValue > 65536,
               let text = try? String(contentsOf: logFileURL, encoding: .utf8) {
                let tail = text.components(separatedBy: .newlines).filter { !$0.isEmpty }.suffix(maxEntries).joined(separator: "\n") + "\n"
                try? tail.write(to: logFileURL, atomically: true, encoding: .utf8)
            }
        } else {
            try? payload.write(to: logFileURL, options: .atomic)
        }
    }

    private func appendLine(_ line: String) {
        entries.append(line)
        if entries.count > Self.maxEntries {
            entries.removeFirst(entries.count - Self.maxEntries)
        }
    }

    func clear() {
        entries.removeAll()
        Self.fileLock.lock()
        try? FileManager.default.removeItem(at: Self.logFileURL)
        Self.fileLock.unlock()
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

private func easycontrolUncaughtExceptionHandler(_ exception: NSException) {
    let stack = exception.callStackSymbols.prefix(12).joined(separator: " | ")
    AppLogger.recordUrgent(
        tag: "CRASH",
        message: "\(exception.name.rawValue): \(exception.reason ?? "") STACK: \(stack)"
    )
}
