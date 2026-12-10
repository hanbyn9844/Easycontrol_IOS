import Foundation

struct RemoteEntry: Identifiable, Hashable {
    var id: String { fullPath ?? name }
    let name: String
    let isDirectory: Bool
    let size: Int64
    var permissions: String? = nil
    var modifiedAt: Date? = nil
    var owner: String? = nil
    var linkTarget: String? = nil
    var fullPath: String? = nil

    static func formatUnixMode(_ mode: UInt32) -> String {
        let typeChar: Character
        switch mode & 0o170000 {
        case 0o040000: typeChar = "d"
        case 0o120000: typeChar = "l"
        case 0o020000: typeChar = "c"
        case 0o060000: typeChar = "b"
        case 0o010000: typeChar = "p"
        case 0o140000: typeChar = "s"
        default: typeChar = "-"
        }
        let bits = [
            (UInt32(0o400), "r"), (UInt32(0o200), "w"), (UInt32(0o100), "x"),
            (UInt32(0o040), "r"), (UInt32(0o020), "w"), (UInt32(0o010), "x"),
            (UInt32(0o004), "r"), (UInt32(0o002), "w"), (UInt32(0o001), "x")
        ]
        var str = String(typeChar)
        for (mask, ch) in bits {
            str.append((mode & mask) != 0 ? ch : "-")
        }
        return str
    }
}

private enum AdbProto {
    static let headerLength = 24
    static let authTypeToken: UInt32 = 1
    static let authTypeSignature: UInt32 = 2
    static let authTypeRsaPublic: UInt32 = 3

    static let cmdAuth: UInt32 = 0x48545541
    static let cmdCnxn: UInt32 = 0x4e584e43
    static let cmdOpen: UInt32 = 0x4e45504f
    static let cmdOkay: UInt32 = 0x59414b4f
    static let cmdClse: UInt32 = 0x45534c43
    static let cmdWrte: UInt32 = 0x45545257

    static let connectVersion: UInt32 = 0x01000000
    static let connectMaxData: UInt32 = 15 * 1024
    static let connectPayload = Data("host::\0".utf8)

    static func message(cmd: UInt32, arg0: UInt32, arg1: UInt32, payload: Data? = nil) -> Data {
        var out = Data(capacity: headerLength + (payload?.count ?? 0))
        func appendLE(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
        }
        appendLE(cmd)
        appendLE(arg0)
        appendLE(arg1)
        if let p = payload, !p.isEmpty {
            appendLE(UInt32(p.count))
            var sum: UInt32 = 0
            for b in p { sum &+= UInt32(b) }
            appendLE(sum)
        } else {
            appendLE(0)
            appendLE(0)
        }
        appendLE(~cmd)
        if let p = payload, !p.isEmpty {
            out.append(p)
        }
        return out
    }

    static func syncHeader(id: String, arg: UInt32) -> Data {
        var out = Data(id.utf8.prefix(4))
        var le = arg.littleEndian
        withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
        return out
    }
}

final class AdbStream: @unchecked Sendable {
    let localId: UInt32
    fileprivate var remoteId: UInt32 = 0
    private weak var client: AdbClient?
    private let cond = NSCondition()
    private var buffer = Data()
    private var readOffset = 0
    private var isOpen = false
    private var isClosed = false
    private var canWrite = true

    init(localId: UInt32, client: AdbClient) {
        self.localId = localId
        self.client = client
    }

    fileprivate func markOpened(remoteId: UInt32) {
        cond.lock()
        self.remoteId = remoteId
        self.isOpen = true
        cond.broadcast()
        cond.unlock()
    }

    fileprivate func markWriteReady() {
        cond.lock()
        self.canWrite = true
        cond.broadcast()
        cond.unlock()
    }

    fileprivate func appendIncoming(_ data: Data) {
        cond.lock()
        if !isClosed {
            buffer.append(data)
            cond.broadcast()
        }
        cond.unlock()
    }

    fileprivate func markClosedByRemote() {
        cond.lock()
        isClosed = true
        cond.broadcast()
        cond.unlock()
    }

    func waitForOpen(timeoutSec: TimeInterval = 10) throws {
        let deadline = Date().addingTimeInterval(timeoutSec)
        cond.lock()
        defer { cond.unlock() }
        while !isOpen && !isClosed {
            if !cond.wait(until: deadline) {
                throw SocketError.timeout
            }
        }
        if isClosed && !isOpen {
            throw SocketError.closed
        }
    }

    func write(_ data: Data) throws {
        guard let client else { throw SocketError.closed }
        var offset = 0
        let maxChunk = max(1024, min(Int(AdbProto.connectMaxData), client.maxPayload))
        while offset < data.count {
            let chunkLen = min(maxChunk, data.count - offset)
            let start = data.startIndex + offset
            let chunk = data.subdata(in: start..<(start + chunkLen))
            offset += chunkLen

            cond.lock()
            while !canWrite && !isClosed {
                cond.wait()
            }
            if isClosed {
                cond.unlock()
                throw SocketError.closed
            }
            canWrite = false
            let rId = remoteId
            cond.unlock()

            try client.sendRaw(AdbProto.message(cmd: AdbProto.cmdWrte, arg0: localId, arg1: rId, payload: chunk))
        }
    }

    func readExact(count: Int) throws -> Data {
        if count == 0 { return Data() }
        guard count > 0, count <= 64 * 1024 * 1024 else {
            throw SocketError.readFailed("Invalid ADB stream read count: \(count)")
        }
        cond.lock()
        defer { cond.unlock() }
        while buffer.count - readOffset < count {
            if isClosed {
                throw SocketError.closed
            }
            cond.wait()
        }
        let start = buffer.startIndex + readOffset
        let slice = buffer.subdata(in: start..<(start + count))
        readOffset += count
        if readOffset > 65536 {
            let remStart = buffer.startIndex + readOffset
            if remStart < buffer.endIndex {
                buffer = buffer.subdata(in: remStart..<buffer.endIndex)
            } else {
                buffer.removeAll(keepingCapacity: false)
            }
            readOffset = 0
        }
        return slice
    }

    func readByte() throws -> UInt8 {
        try readExact(count: 1)[0]
    }

    func readInt32BigEndian() throws -> Int32 {
        let d = try readExact(count: 4)
        return d.withUnsafeBytes { $0.loadUnaligned(as: Int32.self).bigEndian }
    }

    func readInt32LittleEndian() throws -> Int32 {
        let d = try readExact(count: 4)
        return d.withUnsafeBytes { $0.loadUnaligned(as: Int32.self).littleEndian }
    }

    func readFrame() throws -> Data {
        let len = Int(try readInt32BigEndian())
        guard len >= 0, len <= 32 * 1024 * 1024 else {
            throw SocketError.readFailed("Invalid ADB frame length: \(len)")
        }
        return try readExact(count: len)
    }

    func readAllUntilClose() -> Data {
        cond.lock()
        defer { cond.unlock() }
        while !isClosed {
            cond.wait()
        }
        let remStart = buffer.startIndex + readOffset
        let rem = remStart < buffer.endIndex ? buffer.subdata(in: remStart..<buffer.endIndex) : Data()
        buffer.removeAll()
        readOffset = 0
        return rem
    }

    func close() {
        cond.lock()
        if isClosed {
            cond.unlock()
            return
        }
        isClosed = true
        let rId = remoteId
        cond.broadcast()
        cond.unlock()
        if rId != 0 {
            try? client?.sendRaw(AdbProto.message(cmd: AdbProto.cmdClse, arg0: localId, arg1: rId))
        }
        client?.removeStream(localId: localId)
    }
}

final class AdbClient: @unchecked Sendable {
    private let socket = TcpSocket()
    private let keyPair: AdbKeyPair
    private let streamsLock = NSLock()
    private var streams: [UInt32: AdbStream] = [:]
    private var nextLocalId: UInt32 = 1
    private var readerThread: Thread?
    private var _isClosed = false
    fileprivate var maxPayload: Int = Int(AdbProto.connectMaxData)

    var isClosed: Bool { socket.isClosed || _isClosed }

    init(host: String, port: Int, keyPair: AdbKeyPair, timeoutMs: Int = 5000) throws {
        self.keyPair = keyPair
        try socket.connect(host: host, port: port, timeoutMs: timeoutMs)
        socket.setTcpNoDelay(true)
        try handshake()
        startReader()
    }

    deinit {
        close()
    }

    private func readAdbMessage() throws -> (cmd: UInt32, arg0: UInt32, arg1: UInt32, payload: Data) {
        let header = try socket.readExact(count: AdbProto.headerLength)
        func le32(_ offset: Int) -> UInt32 {
            header.subdata(in: offset..<(offset + 4)).withUnsafeBytes {
                $0.loadUnaligned(as: UInt32.self).littleEndian
            }
        }
        let cmd = le32(0)
        let arg0 = le32(4)
        let arg1 = le32(8)
        let len = Int(le32(12))
        guard len >= 0, len <= 16 * 1024 * 1024 else {
            throw SocketError.readFailed("Invalid ADB packet len=\(len)")
        }
        let payload = len > 0 ? try socket.readExact(count: len) : Data()
        return (cmd, arg0, arg1, payload)
    }

    private func handshake() throws {
        AppLogger.log("ADB", "Sending CNXN")
        try socket.write(AdbProto.message(
            cmd: AdbProto.cmdCnxn,
            arg0: AdbProto.connectVersion,
            arg1: AdbProto.connectMaxData,
            payload: AdbProto.connectPayload
        ))

        var sentPublicKey = false
        while true {
            let msg = try readAdbMessage()
            AppLogger.log("ADB", "Handshake recv cmd=0x\(String(msg.cmd, radix: 16)) arg0=\(msg.arg0) arg1=\(msg.arg1) len=\(msg.payload.count)")
            if msg.cmd == AdbProto.cmdCnxn {
                if msg.arg1 >= 1024 {
                    self.maxPayload = min(Int(AdbProto.connectMaxData), Int(msg.arg1))
                }
                AppLogger.log("ADB", "Handshake CNXN OK maxPayload=\(self.maxPayload): \(String(data: msg.payload, encoding: .utf8) ?? "")")
                return
            } else if msg.cmd == AdbProto.cmdAuth && msg.arg0 == AdbProto.authTypeToken {
                if !sentPublicKey {
                    let sig = try keyPair.signPayload(msg.payload)
                    AppLogger.log("ADB", "Sending AUTH_SIGNATURE len=\(sig.count)")
                    try socket.write(AdbProto.message(
                        cmd: AdbProto.cmdAuth,
                        arg0: AdbProto.authTypeSignature,
                        arg1: 0,
                        payload: sig
                    ))
                    sentPublicKey = true
                } else {
                    AppLogger.log("ADB", "Sending AUTH_RSA_PUBLIC len=\(keyPair.publicKeyBytes.count)")
                    try socket.write(AdbProto.message(
                        cmd: AdbProto.cmdAuth,
                        arg0: AdbProto.authTypeRsaPublic,
                        arg1: 0,
                        payload: keyPair.publicKeyBytes
                    ))
                }
            } else {
                AppLogger.log("ADB", "Unexpected handshake cmd=0x\(String(msg.cmd, radix: 16))")
                throw SocketError.connectionFailed("Unexpected ADB handshake cmd: \(msg.cmd)")
            }
        }
    }

    private func startReader() {
        let thread = Thread { [weak self] in
            guard let self else { return }
            while !self.isClosed {
                do {
                    let msg = try self.readAdbMessage()
                    self.streamsLock.lock()
                    let stream = self.streams[msg.arg1]
                    self.streamsLock.unlock()

                    switch msg.cmd {
                    case AdbProto.cmdOkay:
                        if let stream {
                            stream.markOpened(remoteId: msg.arg0)
                            stream.markWriteReady()
                        }
                    case AdbProto.cmdWrte:
                        if let stream {
                            stream.appendIncoming(msg.payload)
                            try? self.sendRaw(AdbProto.message(cmd: AdbProto.cmdOkay, arg0: msg.arg1, arg1: msg.arg0))
                        }
                    case AdbProto.cmdClse:
                        stream?.markClosedByRemote()
                        self.removeStream(localId: msg.arg1)
                    default:
                        break
                    }
                } catch {
                    break
                }
            }
            self.close()
        }
        thread.name = "easycontrol_adb_reader"
        thread.start()
        readerThread = thread
    }

    fileprivate func sendRaw(_ data: Data) throws {
        try socket.write(data)
    }

    fileprivate func removeStream(localId: UInt32) {
        streamsLock.lock()
        streams.removeValue(forKey: localId)
        streamsLock.unlock()
    }

    func open(destination: String) throws -> AdbStream {
        streamsLock.lock()
        let localId = nextLocalId
        nextLocalId &+= 1
        let stream = AdbStream(localId: localId, client: self)
        streams[localId] = stream
        streamsLock.unlock()

        var payload = Data(destination.utf8)
        payload.append(0)
        try socket.write(AdbProto.message(cmd: AdbProto.cmdOpen, arg0: localId, arg1: 0, payload: payload))
        try stream.waitForOpen()
        return stream
    }

    func getShell() throws -> AdbStream {
        try open(destination: "shell:")
    }

    func tcpForward(port: Int) throws -> AdbStream {
        try open(destination: "tcp:\(port)")
    }

    func runAdbCmd(_ cmd: String) throws -> String {
        let stream = try open(destination: "shell:\(cmd)")
        let data = stream.readAllUntilClose()
        return String(data: data, encoding: .utf8) ?? ""
    }

    func pushFile(data: Data, remotePath: String, token: TransferToken? = nil, onProgress: ((Double) -> Void)? = nil) throws {
        let stream = try open(destination: "sync:")
        token?.attachCancel { stream.close() }
        defer { stream.close() }

        let sendTarget = "\(remotePath),0777"
        let targetBytes = Data(sendTarget.utf8)
        var req = AdbProto.syncHeader(id: "SEND", arg: UInt32(targetBytes.count))
        req.append(targetBytes)
        try stream.write(req)

        let chunkSize = 15 * 1024
        var offset = 0
        let total = max(1, data.count)
        while offset < data.count {
            if token?.isCancelled == true { throw CancellationError() }
            let count = min(chunkSize, data.count - offset)
            var pkt = AdbProto.syncHeader(id: "DATA", arg: UInt32(count))
            let start = data.startIndex + offset
            pkt.append(data.subdata(in: start..<(start + count)))
            try stream.write(pkt)
            offset += count
            onProgress?(Double(offset) / Double(total))
        }
        if token?.isCancelled == true { throw CancellationError() }

        let mtime = UInt32(Date().timeIntervalSince1970)
        try stream.write(AdbProto.syncHeader(id: "DONE", arg: mtime))

        let statusData = try stream.readExact(count: 8)
        let statusId = String(data: statusData.prefix(4), encoding: .utf8) ?? ""
        if statusId == "FAIL" {
            let errLen = Int(statusData.subdata(in: 4..<8).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).littleEndian })
            let errBytes = errLen > 0 ? (try? stream.readExact(count: errLen)) ?? Data() : Data()
            throw SocketError.writeFailed("ADB push failed: \(String(data: errBytes, encoding: .utf8) ?? "")")
        }
        onProgress?(1.0)
    }

    func listFiles(path: String) throws -> [RemoteEntry] {
        let stream = try open(destination: "sync:")
        defer { stream.close() }

        let pathBytes = Data(path.utf8)
        var req = AdbProto.syncHeader(id: "LIST", arg: UInt32(pathBytes.count))
        req.append(pathBytes)
        try stream.write(req)

        var entries: [RemoteEntry] = []
        while true {
            let idData = try stream.readExact(count: 4)
            let id = String(data: idData, encoding: .utf8) ?? ""
            if id == "DONE" {
                _ = try stream.readExact(count: 16)
                break
            } else if id == "DENT" {
                let mode = UInt32(bitPattern: try stream.readInt32LittleEndian())
                let size = Int64(UInt32(bitPattern: try stream.readInt32LittleEndian()))
                let mtime = UInt32(bitPattern: try stream.readInt32LittleEndian())
                let nameLen = Int(try stream.readInt32LittleEndian())
                let nameData = try stream.readExact(count: nameLen)
                let name = String(data: nameData, encoding: .utf8) ?? ""
                if name != "." && name != ".." {
                    let isDir = (mode & 0o170000) == 0o040000
                    let date = mtime > 0 ? Date(timeIntervalSince1970: TimeInterval(mtime)) : nil
                    entries.append(RemoteEntry(
                        name: name,
                        isDirectory: isDir,
                        size: size,
                        permissions: RemoteEntry.formatUnixMode(mode),
                        modifiedAt: date
                    ))
                }
            } else if id == "FAIL" {
                let errLen = Int(try stream.readInt32LittleEndian())
                let errData = errLen > 0 ? (try? stream.readExact(count: errLen)) ?? Data() : Data()
                throw SocketError.readFailed(String(data: errData, encoding: .utf8) ?? "LIST failed")
            } else {
                break
            }
        }
        return entries
    }

    func pullFile(path: String, limit: Int64 = Int64.max) throws -> Data {
        let stream = try open(destination: "sync:")
        defer { stream.close() }

        let pathBytes = Data(path.utf8)
        var req = AdbProto.syncHeader(id: "RECV", arg: UInt32(pathBytes.count))
        req.append(pathBytes)
        try stream.write(req)

        var result = Data()
        while true {
            let idData = try stream.readExact(count: 4)
            let id = String(data: idData, encoding: .utf8) ?? ""
            if id == "DONE" {
                _ = try stream.readInt32LittleEndian()
                break
            } else if id == "DATA" {
                let len = Int(try stream.readInt32LittleEndian())
                if len < 0 || Int64(result.count + len) > limit {
                    throw SocketError.readFailed("File exceeds size limit")
                }
                let chunk = try stream.readExact(count: len)
                result.append(chunk)
            } else if id == "FAIL" {
                let errLen = Int(try stream.readInt32LittleEndian())
                let errData = errLen > 0 ? (try? stream.readExact(count: errLen)) ?? Data() : Data()
                throw SocketError.readFailed(String(data: errData, encoding: .utf8) ?? "RECV failed")
            } else {
                break
            }
        }
        return result
    }

    func deleteFile(path: String) throws {
        let escaped = path.replacingOccurrences(of: "'", with: "'\\''")
        _ = try runAdbCmd("rm -rf '\(escaped)'")
    }

    func close() {
        _isClosed = true
        socket.close()
        streamsLock.lock()
        let all = Array(streams.values)
        streams.removeAll()
        streamsLock.unlock()
        for s in all {
            s.markClosedByRemote()
        }
    }
}
