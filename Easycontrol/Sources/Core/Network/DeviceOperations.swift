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

    private func sendOpCoreRequest(_ payload: [String: Any], target: Device, connectTimeoutMs: Int = 2500, readTimeoutMs: Int = 3000) throws -> (TcpSocket, [String: Any]) {
        guard target.usesOpCore else {
            throw SocketError.connectionFailed("OpCore unavailable in ADB mode")
        }
        let opName = payload["op"] as? String ?? "?"
        AppLogger.log("DevOp", "OpCore request op=\(opName) path=\(payload["path"] as? String ?? "") -> \(target.address):\(target.serverPort)")
        let sock = TcpSocket()
        do {
            try sock.connect(host: target.address, port: target.serverPort, timeoutMs: connectTimeoutMs)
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

    private func runAdbOperation<T>(target: Device, _ block: (AdbClient) throws -> T) throws -> T {
        do {
            let client = try AdbSessionPool.shared.client(host: target.address, port: target.adbPort)
            return try block(client)
        } catch {
            AdbSessionPool.shared.invalidate(host: target.address, port: target.adbPort)
            let fresh = try AdbSessionPool.shared.client(host: target.address, port: target.adbPort)
            return try block(fresh)
        }
    }

    private func withEndpoint<T>(token: TransferToken? = nil, _ work: (Device) throws -> T) throws -> T {
        let candidates = try EndpointResolver.shared.candidates(for: device, forceFreshProbe: false)
        var lastError: Error = SocketError.connectionFailed("No reachable endpoint")
        for candidate in candidates {
            if token?.isCancelled == true { throw CancellationError() }
            let target = candidate.applying(to: device)
            do {
                let result = try work(target)
                EndpointResolver.shared.recordSuccess(uuid: device.uuid, kind: candidate.kind)
                return result
            } catch {
                if token?.isCancelled == true { throw error }
                lastError = error
                EndpointResolver.shared.invalidate(uuid: device.uuid)
            }
        }
        throw lastError
    }

    private func withOpCoreOrAdb<T>(token: TransferToken? = nil, opCore: (Device) throws -> T, adbFallback: (AdbClient) throws -> T) throws -> T {
        try withEndpoint(token: token) { target in
            if target.usesOpCore && !AdbSessionPool.shared.isOpCoreUnsupported(host: target.address, port: target.serverPort) {
                do {
                    return try opCore(target)
                } catch let opError {
                    if token?.isCancelled == true { throw opError }
                    AdbSessionPool.shared.markOpCoreUnsupported(host: target.address, port: target.serverPort)
                    guard target.adbPort > 0 && target.adbPort <= 65535 else {
                        throw opError
                    }
                    AppLogger.log("DevOp", "OpCore mgmt unsupported/timed out, switching to pooled ADB:\(target.adbPort)")
                    return try runAdbOperation(target: target, adbFallback)
                }
            }
            return try runAdbOperation(target: target, adbFallback)
        }
    }

    static func pickBestBrand(from candidates: [String]) -> String {
        let cleaned = candidates.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        for item in cleaned {
            if let known = AppTheme.normalizedKnownBrand(in: item) {
                return known
            }
        }
        let generic = Set(["lineage", "lineageos", "aosp", "android", "generic", "unknown", "qti", "qualcomm", "mediatek"])
        if let specific = cleaned.first(where: { !generic.contains($0.lowercased()) }) {
            return specific
        }
        return cleaned.first ?? ""
    }

    static func resolveBrandFromAdb(_ adb: AdbClient) -> String {
        let cmd = "getprop ro.product.brand; getprop ro.product.manufacturer; getprop ro.product.vendor.brand; getprop ro.product.vendor.manufacturer; getprop ro.product.odm.brand; getprop ro.product.system.brand; getprop ro.product.system.manufacturer; getprop ro.product.model; getprop ro.product.vendor.model; getprop ro.product.device"
        let raw = (try? adb.runAdbCmd(cmd)) ?? ""
        let lines = raw.components(separatedBy: .newlines)
        let resolved = pickBestBrand(from: lines)
        AppLogger.log("Brand", "ADB props -> '\(resolved)' (rawLines=\(lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(6).joined(separator: ",")))")
        return resolved
    }

    static func parseBrandFromBuildProp(_ text: String) -> String {
        let keys = [
            "ro.product.vendor.brand=",
            "ro.product.vendor.manufacturer=",
            "ro.product.brand=",
            "ro.product.manufacturer=",
            "ro.product.odm.brand=",
            "ro.product.odm.manufacturer=",
            "ro.product.system.brand=",
            "ro.product.system.manufacturer=",
            "ro.product.vendor.model=",
            "ro.product.model=",
            "ro.product.device="
        ]
        var candidates: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            for prefix in keys where trimmed.hasPrefix(prefix) {
                let val = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !val.isEmpty { candidates.append(val) }
            }
        }
        return pickBestBrand(from: candidates)
    }

    private func pullOpCoreBuildPropBrand(target: Device) -> String {
        let propPaths = ["/vendor/build.prop", "/system/build.prop", "/product/build.prop", "/odm/etc/build.prop"]
        let maxBytes = 65536
        for path in propPaths {
            do {
                let (sock, _) = try sendOpCoreRequest(["op": "pull", "path": path], target: target, connectTimeoutMs: 1200, readTimeoutMs: 1500)
                defer { sock.close() }
                var data = Data()
                while true {
                    let count = Int(try sock.readInt32BigEndian())
                    if count == 0 { break }
                    if count < 0 || count > 65536 { break }
                    let chunk = try sock.readExact(count: count)
                    let take = min(chunk.count, maxBytes - data.count)
                    if take > 0 {
                        data.append(chunk.prefix(take))
                    }
                    if data.count >= maxBytes { break }
                }
                if let text = String(data: data, encoding: .utf8) {
                    let found = Self.parseBrandFromBuildProp(text)
                    AppLogger.log("Brand", "OpCore build.prop \(path) -> '\(found)'")
                    if !found.isEmpty { return found }
                }
            } catch {
                continue
            }
        }
        return ""
    }

    func readOpCoreBrand() throws -> String {
        try withEndpoint { target in
            let canAdb = target.adbPort > 0 && target.adbPort <= 65535
            if AdbSessionPool.shared.isOpCoreUnsupported(host: target.address, port: target.serverPort) {
                guard canAdb else { return "" }
                return (try? runAdbOperation(target: target) { Self.resolveBrandFromAdb($0) }) ?? ""
            }
            var opCoreReachable = false
            do {
                let (sock, caps) = try sendOpCoreRequest(["op": "capabilities"], target: target, connectTimeoutMs: 2000, readTimeoutMs: 2000)
                defer { sock.close() }
                opCoreReachable = true
                guard (caps["version"] as? Int) == 1 else {
                    throw SocketError.readFailed("Unsupported OpCore management version")
                }
                let rawCandidates = [
                    caps["brand"] as? String ?? "",
                    caps["manufacturer"] as? String ?? "",
                    caps["vendor"] as? String ?? "",
                    caps["model"] as? String ?? "",
                    caps["device"] as? String ?? ""
                ]
                let picked = Self.pickBestBrand(from: rawCandidates)
                let capsSummary = caps.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: ", ")
                AppLogger.log("Brand", "OpCore caps [\(capsSummary)] -> '\(picked)'")
                if AppTheme.normalizedKnownBrand(in: picked) != nil {
                    return picked
                }
                if canAdb {
                    do {
                        let adbBrand = try runAdbOperation(target: target) { Self.resolveBrandFromAdb($0) }
                        if AppTheme.normalizedKnownBrand(in: adbBrand) != nil || (picked.isEmpty && !adbBrand.isEmpty) {
                            return adbBrand
                        }
                    } catch {
                        AppLogger.log("Brand", "ADB fallback failed on \(target.address):\(target.adbPort): \(error.localizedDescription)")
                    }
                }
                if opCoreReachable {
                    let propBrand = pullOpCoreBuildPropBrand(target: target)
                    if AppTheme.normalizedKnownBrand(in: propBrand) != nil || (picked.isEmpty && !propBrand.isEmpty) {
                        return propBrand
                    }
                }
                return picked
            } catch {
                AdbSessionPool.shared.markOpCoreUnsupported(host: target.address, port: target.serverPort)
                guard canAdb else { return "" }
                return (try? runAdbOperation(target: target) { Self.resolveBrandFromAdb($0) }) ?? ""
            }
        }
    }

    func listLauncherPackages() throws -> [String] {
        try withOpCoreOrAdb(
            opCore: { target in
                let (sock, resp) = try sendOpCoreRequest(["op": "launcher-apps"], target: target)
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
            opCore: { target in
                let (sock, resp) = try sendOpCoreRequest(["op": "list", "path": path], target: target)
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
            opCore: { target in
                let (sock, _) = try sendOpCoreRequest(["op": "pull", "path": path], target: target, readTimeoutMs: 30000)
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
            token: token,
            opCore: { target in
                if token?.isCancelled == true { throw CancellationError() }
                let (sock, _) = try sendOpCoreRequest(["op": "push", "path": remotePath], target: target, readTimeoutMs: 30000)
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
                    let start = data.startIndex + offset
                    pkt.append(data.subdata(in: start..<(start + count)))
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
            opCore: { target in
                let (sock, _) = try sendOpCoreRequest(["op": "delete", "path": path], target: target)
                sock.close()
            },
            adbFallback: { adb in
                try adb.deleteFile(path: path)
            }
        )
    }

    func runFixedCommand(_ command: String) throws {
        try withEndpoint { target in
            let (sock, _) = try sendOpCoreRequest(["op": "command", "command": command], target: target)
            sock.close()
        }
    }

    func rotateDisplayViaAdb(toLandscape: Bool) throws {
        try withEndpoint { target in
            guard target.adbPort > 0 && target.adbPort <= 65535 else {
                throw SocketError.connectionFailed("ADB port unavailable")
            }
            let rot = toLandscape ? 1 : 0
            let cmd = "settings put system accelerometer_rotation 0; wm user-rotation lock \(rot) 2>/dev/null || settings put system user_rotation \(rot)"
            _ = try runAdbOperation(target: target) { adb in
                try adb.runAdbCmd(cmd)
            }
        }
    }

    func resetResolution() throws {
        try withOpCoreOrAdb(
            opCore: { target in
                let (sock, _) = try sendOpCoreRequest(["op": "reset"], target: target)
                sock.close()
            },
            adbFallback: { adb in
                _ = try adb.runAdbCmd("wm size reset")
            }
        )
    }

    func focusedPackage() throws -> String {
        try withOpCoreOrAdb(
            opCore: { target in
                let (sock, resp) = try sendOpCoreRequest(["op": "focus"], target: target)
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
