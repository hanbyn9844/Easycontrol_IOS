import Foundation

final class TransferToken: @unchecked Sendable {
    private let lock = NSLock()
    private var _isCancelled = false
    private var cancelAction: (() -> Void)?

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isCancelled
    }

    func attachCancel(_ action: @escaping () -> Void) {
        lock.lock()
        if _isCancelled {
            lock.unlock()
            action()
            return
        }
        cancelAction = action
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        if _isCancelled {
            lock.unlock()
            return
        }
        _isCancelled = true
        let action = cancelAction
        cancelAction = nil
        lock.unlock()
        action?()
    }
}

private final class AdbSessionPool: @unchecked Sendable {
    static let shared = AdbSessionPool()
    private let lock = NSLock()
    private var clients: [String: AdbClient] = [:]
    private var unsupportedOpCore: Set<String> = []

    func isOpCoreUnsupported(host: String, port: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return unsupportedOpCore.contains("\(host):\(port)")
    }

    func markOpCoreUnsupported(host: String, port: Int) {
        lock.lock()
        unsupportedOpCore.insert("\(host):\(port)")
        lock.unlock()
    }

    func client(host: String, port: Int) throws -> AdbClient {
        let key = "\(host):\(port)"
        lock.lock()
        if let existing = clients[key], !existing.isClosed {
            lock.unlock()
            return existing
        }
        lock.unlock()

        let keyPair = try AdbKeyPair.loadOrGenerate()
        AppLogger.log("DevOp", "Opening pooled ADB \(key)")
        let fresh = try AdbClient(host: host, port: port, keyPair: keyPair, timeoutMs: 5000)

        lock.lock()
        clients[key]?.close()
        clients[key] = fresh
        lock.unlock()
        return fresh
    }

    func invalidate(host: String, port: Int) {
        let key = "\(host):\(port)"
        lock.lock()
        let old = clients.removeValue(forKey: key)
        lock.unlock()
        old?.close()
    }
}

final class DeviceOperations {
    private let device: Device

    init(device: Device) {
        self.device = device
    }

    private func sendOpCoreRequest(_ payload: [String: Any], connectTimeoutMs: Int = 2500, readTimeoutMs: Int = 3000) throws -> (TcpSocket, [String: Any]) {
        guard device.usesOpCore else {
            throw SocketError.connectionFailed("OpCore unavailable in ADB mode")
        }
        let opName = payload["op"] as? String ?? "?"
        AppLogger.log("DevOp", "OpCore request op=\(opName) path=\(payload["path"] as? String ?? "") -> \(device.address):\(device.serverPort)")
        let sock = TcpSocket()
        do {
            try sock.connect(host: device.address, port: device.serverPort, timeoutMs: connectTimeoutMs)
            sock.setReadTimeout(ms: readTimeoutMs)
            sock.setTcpNoDelay(true)

            var header = Data([UInt8]("OCR2".utf8))
            header.append(contentsOf: [3, 0, 0, 0, 0])
            let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.withoutEscapingSlashes])
            var lenBE = Int32(jsonData.count).bigEndian
            var packet = header
            withUnsafeBytes(of: &lenBE) { packet.append(contentsOf: $0) }
            packet.append(jsonData)
            try sock.write(packet)

            let resp = try readOpCoreResponse(from: sock)
            AppLogger.log("DevOp", "OpCore response ok for op=\(opName)")
            return (sock, resp)
        } catch {
            AppLogger.log("DevOp", "OpCore op=\(opName) failed: \(error.localizedDescription)")
            sock.close()
            throw error
        }
    }

    private func readOpCoreResponse(from sock: TcpSocket) throws -> [String: Any] {
        let len = Int(try sock.readInt32BigEndian())
        guard len >= 2, len <= 8 * 1024 * 1024 else {
            throw SocketError.readFailed("Invalid management response len=\(len)")
        }
        let data = try sock.readExact(count: len)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SocketError.readFailed("Invalid JSON response")
        }
        if (obj["ok"] as? Bool) != true {
            throw SocketError.readFailed(obj["error"] as? String ?? "OpCore request failed")
        }
        return obj
    }

    private func runAdbOperation<T>(_ block: (AdbClient) throws -> T) throws -> T {
        do {
            let client = try AdbSessionPool.shared.client(host: device.address, port: device.adbPort)
            return try block(client)
        } catch {
            AdbSessionPool.shared.invalidate(host: device.address, port: device.adbPort)
            let fresh = try AdbSessionPool.shared.client(host: device.address, port: device.adbPort)
            return try block(fresh)
        }
    }

    private func withOpCoreOrAdb<T>(opCore: () throws -> T, adbFallback: (AdbClient) throws -> T) throws -> T {
        if device.usesOpCore && !AdbSessionPool.shared.isOpCoreUnsupported(host: device.address, port: device.serverPort) {
            do {
                return try opCore()
            } catch let opError {
                AdbSessionPool.shared.markOpCoreUnsupported(host: device.address, port: device.serverPort)
                guard device.adbPort > 0 && device.adbPort <= 65535 else {
                    throw opError
                }
                AppLogger.log("DevOp", "OpCore mgmt unsupported/timed out, switching to pooled ADB:\(device.adbPort)")
                return try runAdbOperation(adbFallback)
            }
        }
        return try runAdbOperation(adbFallback)
    }

    func readOpCoreBrand() throws -> String {
        if AdbSessionPool.shared.isOpCoreUnsupported(host: device.address, port: device.serverPort) {
            return (try? runAdbOperation { try $0.runAdbCmd("getprop ro.product.brand") }) ?? ""
        }
        do {
            let (sock, caps) = try sendOpCoreRequest(["op": "capabilities"], connectTimeoutMs: 2000, readTimeoutMs: 2000)
            defer { sock.close() }
            guard (caps["version"] as? Int) == 1 else {
                throw SocketError.readFailed("Unsupported OpCore management version")
            }
            return caps["brand"] as? String ?? ""
        } catch {
            AdbSessionPool.shared.markOpCoreUnsupported(host: device.address, port: device.serverPort)
            return (try? runAdbOperation { try $0.runAdbCmd("getprop ro.product.brand") }) ?? ""
        }
    }

    func listLauncherPackages() throws -> [String] {
        try withOpCoreOrAdb(
            opCore: {
                let (sock, resp) = try sendOpCoreRequest(["op": "launcher-apps"])
                defer { sock.close() }
                return resp["packages"] as? [String] ?? []
            },
            adbFallback: { adb in
                let cmds = [
                    "cmd package query-activities --brief --components --user current -a android.intent.action.MAIN -c android.intent.category.LAUNCHER",
                    "cmd package query-activities --brief --components -a android.intent.action.MAIN -c android.intent.category.LAUNCHER"
                ]
                var packages = Set<String>()
                for cmd in cmds {
                    if let output = try? adb.runAdbCmd(cmd) {
                        for line in output.components(separatedBy: .newlines) {
                            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                            if let slash = trimmed.firstIndex(of: "/"), slash != trimmed.startIndex {
                                let pkg = String(trimmed[..<slash])
                                if !pkg.contains(" ") { packages.insert(pkg) }
                            }
                        }
                        if !packages.isEmpty { break }
                    }
                }
                if packages.isEmpty {
                    let output = try adb.runAdbCmd("pm list packages -3")
                    for line in output.components(separatedBy: .newlines) {
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        if trimmed.hasPrefix("package:") {
                            packages.insert(String(trimmed.dropFirst(8)))
                        }
                    }
                }
                AppLogger.log("DevOp", "listLauncherPackages found \(packages.count) apps")
                return packages.sorted()
            }
        )
    }

    func listFiles(path: String) throws -> [RemoteEntry] {
        try withOpCoreOrAdb(
            opCore: {
                let (sock, resp) = try sendOpCoreRequest(["op": "list", "path": path])
                defer { sock.close() }
                let rawEntries = resp["entries"] as? [[String: Any]] ?? []
                return rawEntries.compactMap { item in
                    guard let name = item["name"] as? String else { return nil }
                    let isDir = item["directory"] as? Bool ?? false
                    let size = (item["size"] as? NSNumber)?.int64Value ?? 0
                    return RemoteEntry(name: name, isDirectory: isDir, size: size)
                }
            },
            adbFallback: { adb in
                try adb.listFiles(path: path)
            }
        )
    }

    func pullFile(path: String, limit: Int64 = Int64.max) throws -> Data {
        try withOpCoreOrAdb(
            opCore: {
                let (sock, _) = try sendOpCoreRequest(["op": "pull", "path": path], readTimeoutMs: 30000)
                defer { sock.close() }
                var result = Data()
                while true {
                    let count = Int(try sock.readInt32BigEndian())
                    if count == 0 { break }
                    if count < 0 || count > 65536 || Int64(result.count + count) > limit {
                        throw SocketError.readFailed("Invalid or oversized file data")
                    }
                    let chunk = try sock.readExact(count: count)
                    result.append(chunk)
                }
                return result
            },
            adbFallback: { adb in
                try adb.pullFile(path: path, limit: limit)
            }
        )
    }

    func pushFile(data: Data, fileName: String, token: TransferToken? = nil, onProgress: ((Double) -> Void)? = nil) throws {
        guard !fileName.isEmpty, !fileName.contains("/"), fileName != ".", fileName != ".." else {
            throw SocketError.writeFailed("Invalid filename")
        }
        let remotePath = "/sdcard/Download/Easycontrol/\(fileName)"
        try withOpCoreOrAdb(
            opCore: {
                if token?.isCancelled == true { throw CancellationError() }
                let (sock, _) = try sendOpCoreRequest(["op": "push", "path": remotePath], readTimeoutMs: 30000)
                token?.attachCancel { sock.close() }
                defer { sock.close() }
                let chunkSize = 65536
                var offset = 0
                let total = max(1, data.count)
                while offset < data.count {
                    if token?.isCancelled == true { throw CancellationError() }
                    let count = min(chunkSize, data.count - offset)
                    var pkt = Data()
                    var countBE = Int32(count).bigEndian
                    withUnsafeBytes(of: &countBE) { pkt.append(contentsOf: $0) }
                    pkt.append(data.subdata(in: offset..<(offset + count)))
                    try sock.write(pkt)
                    offset += count
                    onProgress?(Double(offset) / Double(total))
                }
                if token?.isCancelled == true { throw CancellationError() }
                try sock.write(Data([0, 0, 0, 0]))
                _ = try readOpCoreResponse(from: sock)
                onProgress?(1.0)
            },
            adbFallback: { adb in
                if token?.isCancelled == true { throw CancellationError() }
                _ = try? adb.runAdbCmd("mkdir -p /sdcard/Download/Easycontrol")
                do {
                    try adb.pushFile(data: data, remotePath: remotePath, token: token, onProgress: onProgress)
                } catch {
                    if token?.isCancelled == true {
                        try? adb.deleteFile(path: remotePath)
                    }
                    throw error
                }
            }
        )
    }

    func deleteFile(path: String) throws {
        try withOpCoreOrAdb(
            opCore: {
                let (sock, _) = try sendOpCoreRequest(["op": "delete", "path": path])
                sock.close()
            },
            adbFallback: { adb in
                try adb.deleteFile(path: path)
            }
        )
    }

    func runFixedCommand(_ command: String) throws {
        let (sock, _) = try sendOpCoreRequest(["op": "command", "command": command])
        sock.close()
    }

    func resetResolution() throws {
        try withOpCoreOrAdb(
            opCore: {
                let (sock, _) = try sendOpCoreRequest(["op": "reset"])
                sock.close()
            },
            adbFallback: { adb in
                _ = try adb.runAdbCmd("wm size reset")
            }
        )
    }

    func focusedPackage() throws -> String {
        try withOpCoreOrAdb(
            opCore: {
                let (sock, resp) = try sendOpCoreRequest(["op": "focus"])
                defer { sock.close() }
                return resp["package"] as? String ?? ""
            },
            adbFallback: { adb in
                let result = try adb.runAdbCmd("dumpsys window | grep -E 'mCurrentFocus|mFocusedApp'")
                for pattern in [#"mCurrentFocus=Window\{[^\}]*\s([a-zA-Z0-9_.]+)/"#, #"mFocusedApp=ActivityRecord\{[^\}]*\s([a-zA-Z0-9_.]+)/"#, #"\s([a-zA-Z0-9_.]+)/"#] {
                    if let regex = try? NSRegularExpression(pattern: pattern),
                       let match = regex.firstMatch(in: result, range: NSRange(result.startIndex..., in: result)),
                       let range = Range(match.range(at: 1), in: result) {
                        let pkg = String(result[range])
                        AppLogger.log("DevOp", "focusedPackage -> \(pkg)")
                        return pkg
                    }
                }
                throw SocketError.readFailed("No focused application")
            }
        )
    }
}
