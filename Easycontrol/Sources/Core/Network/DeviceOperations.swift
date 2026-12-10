import Foundation

enum RootAccessMode: Equatable, Sendable {
    case unknown
    case none
    case directUid0
    case suDashC
    case suZero
    case opCorePrivileged

    var isRoot: Bool {
        switch self {
        case .directUid0, .suDashC, .suZero, .opCorePrivileged: return true
        case .unknown, .none: return false
        }
    }

    var usesAdbRootShell: Bool {
        switch self {
        case .directUid0, .suDashC, .suZero: return true
        default: return false
        }
    }

    var badgeLabel: String {
        switch self {
        case .directUid0, .suDashC, .suZero: return L("Root 模式", "Root Mode")
        case .opCorePrivileged: return L("特权模式", "Privileged")
        case .none: return L("普通权限", "Standard")
        case .unknown: return L("探测中…", "Probing…")
        }
    }
}

private enum OpCoreMgmtError: LocalizedError {
    case rejected(String)
    var errorDescription: String? {
        if case .rejected(let msg) = self { return msg }
        return nil
    }
}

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
            throw OpCoreMgmtError.rejected(obj["error"] as? String ?? "OpCore request failed")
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
                    if case OpCoreMgmtError.rejected = opError {
                        // Valid JSON error (e.g. Permission denied) shouldn't blacklist OpCore
                        guard target.adbPort > 0 && target.adbPort <= 65535 else {
                            throw opError
                        }
                        AppLogger.log("DevOp", "OpCore rejected (\(opError.localizedDescription)), trying ADB:\(target.adbPort)")
                        return try runAdbOperation(target: target, adbFallback)
                    }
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

    // MARK: - Root & File Management

    static func shellQuote(_ raw: String) -> String {
        "'" + raw.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    func probeRootAccess() -> RootAccessMode {
        do {
            return try withEndpoint { target in
                if target.adbPort > 0 && target.adbPort <= 65535 {
                    if let mode = try? runAdbOperation(target: target, { adb -> RootAccessMode in
                        let uidOut = (try? adb.runAdbCmd("id -u"))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        if uidOut == "0" { return .directUid0 }

                        let suDashCOut = (try? adb.runAdbCmd("su -c id 2>/dev/null")) ?? ""
                        if suDashCOut.contains("uid=0") { return .suDashC }

                        let suZeroOut = (try? adb.runAdbCmd("su 0 id 2>/dev/null")) ?? ""
                        if suZeroOut.contains("uid=0") { return .suZero }

                        return .none
                    }), mode != .none {
                        AppLogger.log("DevOp", "Root probe -> \(mode)")
                        return mode
                    }
                }
                if target.usesOpCore && !AdbSessionPool.shared.isOpCoreUnsupported(host: target.address, port: target.serverPort) {
                    for probePath in ["/data/system", "/data/adb", "/data"] {
                        if let (sock, resp) = try? sendOpCoreRequest(["op": "list", "path": probePath], target: target, connectTimeoutMs: 2000, readTimeoutMs: 2500) {
                            sock.close()
                            if let rawEntries = resp["entries"] as? [[String: Any]], !rawEntries.isEmpty {
                                AppLogger.log("DevOp", "OpCore privileged list '\(probePath)' count=\(rawEntries.count)")
                                return .opCorePrivileged
                            }
                        }
                    }
                }
                AppLogger.log("DevOp", "Root probe -> none")
                return .none
            }
        } catch {
            AppLogger.log("DevOp", "Root probe error: \(error.localizedDescription)")
            return .none
        }
    }

    private func runShell(_ command: String, rootMode: RootAccessMode, useRoot: Bool, target: Device) throws -> String {
        guard target.adbPort > 0 && target.adbPort <= 65535 else {
            throw SocketError.connectionFailed(L("此操作需要设备开启 ADB 端口", "Requires ADB port access"))
        }
        let wrapped: String
        if useRoot {
            switch rootMode {
            case .suDashC:
                wrapped = "su -c \(Self.shellQuote(command))"
            case .suZero:
                wrapped = "su 0 sh -c \(Self.shellQuote(command))"
            default:
                wrapped = command
            }
        } else {
            wrapped = command
        }
        return try runAdbOperation(target: target) { adb in
            try adb.runAdbCmd(wrapped)
        }
    }

    private func runShellChecked(_ command: String, rootMode: RootAccessMode, useRoot: Bool, target: Device) throws -> String {
        let sentinel = "__EC_EXIT__:"
        let out = try runShell("(\(command)) 2>&1; echo \"\(sentinel)$?\"", rootMode: rootMode, useRoot: useRoot, target: target)
        let lines = out.components(separatedBy: .newlines)
        if let markerLine = lines.last(where: { $0.contains(sentinel) }),
           let range = markerLine.range(of: sentinel) {
            let codeStr = markerLine[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            let body = lines
                .filter { !$0.contains(sentinel) }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let code = Int(codeStr), code != 0 {
                throw SocketError.readFailed(body.isEmpty ? "Command failed (exit \(code))" : body)
            }
            return body
        }
        return out
    }

    func listFiles(path: String, useRoot: Bool = false, rootMode: RootAccessMode = .none) throws -> [RemoteEntry] {
        if useRoot && rootMode.usesAdbRootShell {
            return try withEndpoint { target in
                try listFilesViaShell(path: path, useRoot: true, rootMode: rootMode, target: target)
            }
        }
        return try withOpCoreOrAdb(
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
                if useRoot && rootMode.usesAdbRootShell {
                    return try withEndpoint { target in
                        try listFilesViaShell(path: path, useRoot: true, rootMode: rootMode, target: target)
                    }
                }
                return try adb.listFiles(path: path)
            }
        )
    }

    private func listFilesViaShell(path: String, useRoot: Bool, rootMode: RootAccessMode, target: Device) throws -> [RemoteEntry] {
        let dirArg = path.hasSuffix("/") ? path : path + "/"
        let qDir = Self.shellQuote(dirArg)
        let cmd = "ls -la \(qDir) || exit $?; for f in \(qDir)* \(qDir).[!.]*; do [ -L \"$f\" ] && [ -d \"$f\" ] && printf '__EC_DIR__%s\\n' \"${f##*/}\"; done; true"
        let raw = try runShellChecked(cmd, rootMode: rootMode, useRoot: useRoot, target: target)
        return Self.parseLsOutput(raw)
    }

    static func parseLsOutput(_ raw: String) -> [RemoteEntry] {
        var dirSymlinks = Set<String>()
        let lines = raw.components(separatedBy: .newlines)
        for line in lines where line.hasPrefix("__EC_DIR__") {
            let name = String(line.dropFirst("__EC_DIR__".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { dirSymlinks.insert(name) }
        }

        let pattern = #"^([bcdlps\-][rwxstST\-]{9})[@+.]?\s+\d+\s+(\S+)\s+\S+\s+(?:(\d+)\s+|(\d+,\s*\d+)\s+)(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}(?::\d{2})?|[A-Z][a-z]{2}\s+\d+\s+[\d:]+)\s+(.+)$"#
        let regex = try? NSRegularExpression(pattern: pattern)

        let dfIso = DateFormatter()
        dfIso.locale = Locale(identifier: "en_US_POSIX")
        dfIso.dateFormat = "yyyy-MM-dd HH:mm"

        let dfIsoSec = DateFormatter()
        dfIsoSec.locale = Locale(identifier: "en_US_POSIX")
        dfIsoSec.dateFormat = "yyyy-MM-dd HH:mm:ss"

        var results: [RemoteEntry] = []
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty,
                  !line.hasPrefix("total "),
                  !line.hasPrefix("__EC_DIR__"),
                  let regex,
                  let m = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else {
                continue
            }
            func group(_ idx: Int) -> String? {
                let r = m.range(at: idx)
                guard r.location != NSNotFound, let sr = Range(r, in: line) else { return nil }
                return String(line[sr])
            }
            guard let perms = group(1),
                  let owner = group(2),
                  let dateStr = group(5),
                  let restName = group(6) else { continue }

            let size = Int64(group(3) ?? "0") ?? 0
            let modDate = dfIso.date(from: dateStr) ?? dfIsoSec.date(from: dateStr)

            let typeCh = perms.first
            var name = restName
            var linkTarget: String? = nil
            if typeCh == "l", let arrowRange = restName.range(of: " -> ") {
                name = String(restName[..<arrowRange.lowerBound])
                linkTarget = String(restName[arrowRange.upperBound...])
            }
            guard name != "." && name != ".." else { continue }
            let isDir = (typeCh == "d") || (typeCh == "l" && dirSymlinks.contains(name))
            results.append(RemoteEntry(
                name: name,
                isDirectory: isDir,
                size: size,
                permissions: perms,
                modifiedAt: modDate,
                owner: owner,
                linkTarget: linkTarget
            ))
        }
        return results
    }

    func pullFile(path: String, limit: Int64 = Int64.max, useRoot: Bool = false, rootMode: RootAccessMode = .none) throws -> Data {
        if useRoot && rootMode.usesAdbRootShell {
            return try withEndpoint { target in
                if rootMode == .directUid0 {
                    return try runAdbOperation(target: target) { adb in
                        try adb.pullFile(path: path, limit: limit)
                    }
                }
                let tmp = "/data/local/tmp/.ec_pull_\(UUID().uuidString.prefix(8))"
                _ = try runShellChecked("cp -f \(Self.shellQuote(path)) \(Self.shellQuote(tmp)) && chmod 644 \(Self.shellQuote(tmp))", rootMode: rootMode, useRoot: true, target: target)
                defer {
                    _ = try? runShell("rm -f \(Self.shellQuote(tmp))", rootMode: rootMode, useRoot: true, target: target)
                }
                return try runAdbOperation(target: target) { adb in
                    try adb.pullFile(path: tmp, limit: limit)
                }
            }
        }
        return try withOpCoreOrAdb(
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
        try pushFile(data: data, remotePath: "/sdcard/Download/Easycontrol/\(fileName)", token: token, useRoot: false, rootMode: .none, onProgress: onProgress)
    }

    func pushFile(
        data: Data,
        remotePath: String,
        token: TransferToken? = nil,
        useRoot: Bool = false,
        rootMode: RootAccessMode = .none,
        onProgress: ((Double) -> Void)? = nil
    ) throws {
        let parentDir = (remotePath as NSString).deletingLastPathComponent
        if useRoot && rootMode.usesAdbRootShell {
            try withEndpoint(token: token) { target in
                if token?.isCancelled == true { throw CancellationError() }
                if rootMode == .directUid0 {
                    _ = try? runShell("mkdir -p \(Self.shellQuote(parentDir))", rootMode: rootMode, useRoot: true, target: target)
                    try runAdbOperation(target: target) { adb in
                        try adb.pushFile(data: data, remotePath: remotePath, token: token, onProgress: onProgress)
                    }
                    return
                }
                let tmp = "/data/local/tmp/.ec_push_\(UUID().uuidString.prefix(8))"
                do {
                    try runAdbOperation(target: target) { adb in
                        try adb.pushFile(data: data, remotePath: tmp, token: token) { pct in
                            onProgress?(pct * 0.94)
                        }
                    }
                    if token?.isCancelled == true { throw CancellationError() }
                    _ = try runShellChecked(
                        "mkdir -p \(Self.shellQuote(parentDir)) && mv -f \(Self.shellQuote(tmp)) \(Self.shellQuote(remotePath)) && chmod 644 \(Self.shellQuote(remotePath))",
                        rootMode: rootMode,
                        useRoot: true,
                        target: target
                    )
                    onProgress?(1.0)
                } catch {
                    _ = try? runShell("rm -f \(Self.shellQuote(tmp))", rootMode: rootMode, useRoot: true, target: target)
                    throw error
                }
            }
            return
        }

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
                _ = try? adb.runAdbCmd("mkdir -p \(Self.shellQuote(parentDir))")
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

    func deleteFile(path: String, useRoot: Bool = false, rootMode: RootAccessMode = .none) throws {
        if useRoot && rootMode.usesAdbRootShell {
            try withEndpoint { target in
                _ = try runShellChecked("rm -rf \(Self.shellQuote(path))", rootMode: rootMode, useRoot: true, target: target)
            }
            return
        }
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

    func createDirectory(path: String, useRoot: Bool, rootMode: RootAccessMode) throws {
        try withEndpoint { target in
            _ = try runShellChecked("mkdir -p \(Self.shellQuote(path))", rootMode: rootMode, useRoot: useRoot, target: target)
        }
    }

    func createEmptyFile(path: String, useRoot: Bool, rootMode: RootAccessMode) throws {
        let parentDir = (path as NSString).deletingLastPathComponent
        do {
            try withEndpoint { target in
                if target.adbPort > 0 && target.adbPort <= 65535 {
                    _ = try runShellChecked("mkdir -p \(Self.shellQuote(parentDir)) && touch \(Self.shellQuote(path))", rootMode: rootMode, useRoot: useRoot, target: target)
                    return
                }
                throw SocketError.connectionFailed("No ADB")
            }
        } catch {
            if !useRoot {
                try pushFile(data: Data(), remotePath: path, useRoot: false, rootMode: rootMode)
            } else {
                throw error
            }
        }
    }

    func moveItem(from src: String, to dst: String, isDirectory: Bool, useRoot: Bool, rootMode: RootAccessMode) throws {
        do {
            try withEndpoint { target in
                guard target.adbPort > 0 && target.adbPort <= 65535 else {
                    throw SocketError.connectionFailed(L("移动/重命名文件夹需要 ADB 连接", "Requires ADB port"))
                }
                let dstDir = (dst as NSString).deletingLastPathComponent
                _ = try runShellChecked("mkdir -p \(Self.shellQuote(dstDir)) && mv -f \(Self.shellQuote(src)) \(Self.shellQuote(dst))", rootMode: rootMode, useRoot: useRoot, target: target)
            }
        } catch {
            // OpCore-only fallback for files <= 64MB when ADB isn't reachable
            if !isDirectory && !useRoot {
                let data = try pullFile(path: src, limit: 64 * 1024 * 1024)
                try pushFile(data: data, remotePath: dst)
                try deleteFile(path: src)
            } else {
                throw error
            }
        }
    }

    func copyItem(from src: String, to dst: String, isDirectory: Bool, useRoot: Bool, rootMode: RootAccessMode) throws {
        do {
            try withEndpoint { target in
                guard target.adbPort > 0 && target.adbPort <= 65535 else {
                    throw SocketError.connectionFailed(L("复制文件夹需要 ADB 连接", "Requires ADB port"))
                }
                let dstDir = (dst as NSString).deletingLastPathComponent
                _ = try runShellChecked("mkdir -p \(Self.shellQuote(dstDir)) && cp -rf \(Self.shellQuote(src)) \(Self.shellQuote(dst))", rootMode: rootMode, useRoot: useRoot, target: target)
            }
        } catch {
            if !isDirectory && !useRoot {
                let data = try pullFile(path: src, limit: 64 * 1024 * 1024)
                try pushFile(data: data, remotePath: dst)
            } else {
                throw error
            }
        }
    }

    func chmodItem(path: String, octalMode: String, useRoot: Bool, rootMode: RootAccessMode) throws {
        let clean = octalMode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.range(of: #"^[0-7]{3,4}$"#, options: .regularExpression) != nil else {
            throw SocketError.writeFailed(L("权限格式应为 3-4 位八进制（如 644 / 755）", "Mode must be 3-4 octal digits (e.g. 644 / 755)"))
        }
        try withEndpoint { target in
            _ = try runShellChecked("chmod \(clean) \(Self.shellQuote(path))", rootMode: rootMode, useRoot: useRoot, target: target)
        }
    }

    func searchFiles(in directory: String, query: String, useRoot: Bool, rootMode: RootAccessMode) throws -> [RemoteEntry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        let safePattern = "*\(q.replacingOccurrences(of: "'", with: ""))*"
        let qDir = Self.shellQuote(directory)
        let cmd = "find \(qDir) -maxdepth 3 -iname \(Self.shellQuote(safePattern)) 2>/dev/null | head -n 120 | while IFS= read -r p; do [ \"$p\" = \(qDir) ] && continue; [ -d \"$p\" ] && printf 'd|%s\\n' \"$p\" || printf 'f|%s\\n' \"$p\"; done; true"
        let out = try withEndpoint { target in
            try runShell(cmd, rootMode: rootMode, useRoot: useRoot, target: target)
        }
        return out.components(separatedBy: .newlines).compactMap { line in
            guard line.count > 2 else { return nil }
            let isDir = line.hasPrefix("d|")
            let full = String(line.dropFirst(2))
            let name = (full as NSString).lastPathComponent
            guard !name.isEmpty else { return nil }
            return RemoteEntry(name: name, isDirectory: isDir, size: 0, fullPath: full)
        }
    }

    func storageSummary(path: String, useRoot: Bool, rootMode: RootAccessMode) -> String? {
        try? withEndpoint { target in
            guard target.adbPort > 0 && target.adbPort <= 65535 else { return nil }
            let out = try runShell("df -h \(Self.shellQuote(path)) 2>/dev/null | tail -n 1", rootMode: rootMode, useRoot: useRoot, target: target)
            let cols = out.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard cols.count >= 4 else { return nil }
            return L("可用 \(cols[3]) / 共 \(cols[1])", "\(cols[3]) free / \(cols[1])")
        }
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
