import Foundation
import Darwin

enum SocketError: LocalizedError {
    case invalidAddress(String)
    case connectionFailed(String)
    case timeout
    case closed
    case readFailed(String)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidAddress(let host): return "Invalid address: \(host)"
        case .connectionFailed(let msg): return "Connection failed: \(msg)"
        case .timeout: return "Connection timed out"
        case .closed: return "Socket closed"
        case .readFailed(let msg): return "Read failed: \(msg)"
        case .writeFailed(let msg): return "Write failed: \(msg)"
        }
    }
}

final class TcpSocket: @unchecked Sendable {
    private var fd: Int32 = -1
    private var endpointLabel: String = ""
    private let stateLock = NSLock()
    private let writeLock = NSLock()
    private var _isClosed = false

    var isClosed: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isClosed || fd < 0
    }

    private var isMarkedClosed: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isClosed
    }

    init() {}

    deinit {
        close()
    }

    func connect(host: String, port: Int, timeoutMs: Int = 5000) throws {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        self.endpointLabel = "\(cleanHost):\(port)"
        AppLogger.log("Socket", "Connecting to \(endpointLabel) (timeout=\(timeoutMs)ms)")
        guard !cleanHost.isEmpty, port > 0, port <= 65535 else {
            throw SocketError.invalidAddress("\(host):\(port)")
        }

        var hints = addrinfo(
            ai_flags: 0,
            ai_family: AF_UNSPEC,
            ai_socktype: SOCK_STREAM,
            ai_protocol: IPPROTO_TCP,
            ai_addrlen: 0,
            ai_canonname: nil,
            ai_addr: nil,
            ai_next: nil
        )
        var res: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(cleanHost, String(port), &hints, &res)
        guard status == 0, let firstAddr = res else {
            let gaiErr = String(cString: gai_strerror(status))
            AppLogger.log("Socket", "DNS failed for \(endpointLabel): \(gaiErr)")
            throw SocketError.invalidAddress("\(cleanHost):\(port) (\(gaiErr))")
        }
        defer { freeaddrinfo(res) }

        var lastError: Error = SocketError.connectionFailed("No reachable address")
        var ptr: UnsafeMutablePointer<addrinfo>? = firstAddr

        while let info = ptr {
            if isMarkedClosed { throw SocketError.closed }
            let sock = Darwin.socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
            if sock < 0 {
                ptr = info.pointee.ai_next
                continue
            }

            var noSigPipe: Int32 = 1
            setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

            // Non-blocking connect with poll timeout
            let flags = fcntl(sock, F_GETFL, 0)
            if flags >= 0 {
                _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)
            }

            let rc = Darwin.connect(sock, info.pointee.ai_addr, info.pointee.ai_addrlen)
            if rc == 0 {
                if flags >= 0 { _ = fcntl(sock, F_SETFL, flags) }
                attach(sock)
                AppLogger.log("Socket", "Connected immediately to \(endpointLabel)")
                return
            }

            if errno == EINPROGRESS {
                var pfd = pollfd(fd: sock, events: Int16(POLLOUT), revents: 0)
                let pollRc = Darwin.poll(&pfd, 1, Int32(timeoutMs))
                if pollRc > 0 {
                    var soError: Int32 = 0
                    var len = socklen_t(MemoryLayout<Int32>.size)
                    getsockopt(sock, SOL_SOCKET, SO_ERROR, &soError, &len)
                    if soError == 0 {
                        if flags >= 0 { _ = fcntl(sock, F_SETFL, flags) }
                        attach(sock)
                        AppLogger.log("Socket", "Connected to \(endpointLabel)")
                        return
                    } else {
                        let msg = String(cString: strerror(soError))
                        AppLogger.log("Socket", "Connect failed \(endpointLabel): \(msg)")
                        lastError = SocketError.connectionFailed(msg)
                    }
                } else if pollRc == 0 {
                    AppLogger.log("Socket", "Connect timeout \(endpointLabel)")
                    lastError = SocketError.timeout
                } else {
                    let msg = String(cString: strerror(errno))
                    AppLogger.log("Socket", "Poll error \(endpointLabel): \(msg)")
                    lastError = SocketError.connectionFailed(msg)
                }
            } else {
                let msg = String(cString: strerror(errno))
                AppLogger.log("Socket", "Connect errno \(endpointLabel): \(msg)")
                lastError = SocketError.connectionFailed(msg)
            }

            Darwin.close(sock)
            ptr = info.pointee.ai_next
        }

        throw lastError
    }

    private func attach(_ sock: Int32) {
        stateLock.lock()
        if _isClosed {
            stateLock.unlock()
            Darwin.close(sock)
            return
        }
        self.fd = sock
        stateLock.unlock()
    }

    func setTcpNoDelay(_ enabled: Bool) {
        stateLock.lock()
        let sock = fd
        stateLock.unlock()
        guard sock >= 0 else { return }
        var val: Int32 = enabled ? 1 : 0
        setsockopt(sock, IPPROTO_TCP, TCP_NODELAY, &val, socklen_t(MemoryLayout<Int32>.size))
    }

    func setSendBufferSize(_ size: Int32) {
        stateLock.lock()
        let sock = fd
        stateLock.unlock()
        guard sock >= 0 else { return }
        var val = size
        setsockopt(sock, SOL_SOCKET, SO_SNDBUF, &val, socklen_t(MemoryLayout<Int32>.size))
    }

    func setReadTimeout(ms: Int) {
        stateLock.lock()
        let sock = fd
        stateLock.unlock()
        guard sock >= 0 else { return }
        var tv = timeval(tv_sec: ms / 1000, tv_usec: Int32((ms % 1000) * 1000))
        setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    func write(_ data: Data) throws {
        guard !data.isEmpty else { return }
        writeLock.lock()
        defer { writeLock.unlock() }

        stateLock.lock()
        let sock = fd
        let closed = _isClosed
        stateLock.unlock()
        guard sock >= 0, !closed else { throw SocketError.closed }

        try data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var totalSent = 0
            while totalSent < data.count {
                let sent = Darwin.send(sock, base.advanced(by: totalSent), data.count - totalSent, 0)
                if sent < 0 {
                    if errno == EINTR { continue }
                    throw SocketError.writeFailed(String(cString: strerror(errno)))
                }
                if sent == 0 {
                    throw SocketError.closed
                }
                totalSent += sent
            }
        }
    }

    func readExact(count: Int) throws -> Data {
        if count == 0 { return Data() }
        guard count > 0, count <= 64 * 1024 * 1024 else {
            throw SocketError.readFailed("Invalid read count: \(count)")
        }
        var buffer = Data(count: count)
        var totalRead = 0

        try buffer.withUnsafeMutableBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            while totalRead < count {
                stateLock.lock()
                let sock = fd
                let closed = _isClosed
                stateLock.unlock()
                guard sock >= 0, !closed else { throw SocketError.closed }

                let n = Darwin.recv(sock, base.advanced(by: totalRead), count - totalRead, 0)
                if n < 0 {
                    if errno == EINTR { continue }
                    let errMsg = String(cString: strerror(errno))
                    AppLogger.log("Socket", "recv error on \(endpointLabel): \(errMsg)")
                    throw SocketError.readFailed("\(endpointLabel): \(errMsg)")
                }
                if n == 0 {
                    AppLogger.log("Socket", "EOF (peer closed) on \(endpointLabel) while reading \(count)B (got \(totalRead)B)")
                    throw SocketError.closed
                }
                totalRead += n
            }
        }
        return buffer
    }

    func readByte() throws -> UInt8 {
        let data = try readExact(count: 1)
        return data[0]
    }

    func readInt32BigEndian() throws -> Int32 {
        let data = try readExact(count: 4)
        return data.withUnsafeBytes { $0.loadUnaligned(as: Int32.self).bigEndian }
    }

    func readInt32LittleEndian() throws -> Int32 {
        let data = try readExact(count: 4)
        return data.withUnsafeBytes { $0.loadUnaligned(as: Int32.self).littleEndian }
    }

    func readFrame() throws -> Data {
        let len = Int(try readInt32BigEndian())
        guard len >= 0, len <= 32 * 1024 * 1024 else {
            throw SocketError.readFailed("Invalid frame length: \(len)")
        }
        return try readExact(count: len)
    }

    func close() {
        stateLock.lock()
        if _isClosed {
            stateLock.unlock()
            return
        }
        _isClosed = true
        let sock = fd
        fd = -1
        stateLock.unlock()
        if sock >= 0 {
            Darwin.shutdown(sock, SHUT_RDWR)
            Darwin.close(sock)
        }
    }
}
