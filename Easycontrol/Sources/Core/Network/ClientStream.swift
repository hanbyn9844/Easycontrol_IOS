import Foundation
import VideoToolbox

final class ClientStream: @unchecked Sendable {
    private static let timeoutSeconds: TimeInterval = 15
    private static let shellConnectTimeoutMs = 350
    private static let shellHeaderTimeoutMs = 1500
    private static let serverName = "/data/local/tmp/easycontrol_server_ios.jar"

    private let device: Device
    private(set) var activeDevice: Device
    private(set) var activeEndpoint: ResolvedEndpoint?
    private let progress: @Sendable (String) -> Void
    private var adb: AdbClient?
    private var shellStream: AdbStream?

    private var mainSocket: TcpSocket?
    private var videoSocket: TcpSocket?
    private var audioSocket: TcpSocket?

    private var mainBufferStream: AdbStream?
    private var videoBufferStream: AdbStream?
    private var audioBufferStream: AdbStream?

    private var mainPrefetch = Data()
    private var videoPrefetch = Data()
    private let prefetchLock = NSLock()

    private(set) var socketTransport = false
    private(set) var opCoreBrand = ""
    private var isClosed = false
    private var connectCancelled = false
    private let writeLock = NSLock()
    private let micWriteLock = NSLock()

    private static let supportH265: Bool = VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)
    private static let supportOpus: Bool = false

    private enum ShellConnection {
        case connected
        case refused
        case unreachable
        case partial
    }

    init(device: Device, progress: @escaping @Sendable (String) -> Void) {
        self.device = device
        self.activeDevice = device
        self.progress = progress
    }

    var isOpCoreServer: Bool {
        socketTransport && activeDevice.usesOpCore
    }

    var activeRouteLabel: String {
        guard let ep = activeEndpoint else { return "" }
        return "\(ep.kind.label) · \(ep.host):\(ep.displayPort(usesOpCore: activeDevice.usesOpCore))"
    }

    func connect() throws {
        if connectCancelled { throw SocketError.closed }
        let candidates = try EndpointResolver.shared.candidates(for: device, forceFreshProbe: true) { [progress] msg in
            progress(msg)
        }
        var lastError: Error = SocketError.connectionFailed("Connection failed")

        for (index, candidate) in candidates.enumerated() {
            try checkCancelled()
            let target = candidate.applying(to: device)
            self.activeDevice = target
            self.activeEndpoint = candidate
            if index > 0 {
                progress(L("正在切换\(candidate.kind.label)连接…", "Switching to \(candidate.kind.label)…"))
            } else {
                progress(L("正在连接\(candidate.kind.label)…", "Connecting via \(candidate.kind.label)…"))
            }
            AppLogger.log("Stream", "connect() route=\(candidate.kind.label) mode=\(target.usesOpCore ? "OpCore" : "ADB") host=\(target.address) serverPort=\(target.serverPort) adbPort=\(target.adbPort)")
            do {
                if target.usesOpCore {
                    try connectOpCore(target: target)
                } else {
                    try connectAdbSession(target: target)
                }
                EndpointResolver.shared.recordSuccess(uuid: device.uuid, kind: candidate.kind)
                return
            } catch {
                lastError = error
                closeSockets()
                adb?.close()
                adb = nil
            }
        }
        EndpointResolver.shared.invalidate(uuid: device.uuid)
        throw lastError
    }

    func cancelConnect() {
        connectCancelled = true
        closeSockets()
        adb?.close()
    }

    private func checkCancelled() throws {
        if connectCancelled || isClosed {
            throw SocketError.closed
        }
    }

    // MARK: - OpCore Direct Connection
    private func connectOpCore(target: Device) throws {
        let start = CFAbsoluteTimeGetCurrent()
        var lastError: Error = SocketError.connectionFailed("OpCore stream connection failed")

        for attempt in 0..<4 {
            try checkCancelled()
            do {
                let sid = Int32.random(in: 1..<Int32.max)
                let main = TcpSocket()
                let video = TcpSocket()
                let audio = TcpSocket()
                self.mainSocket = main
                self.videoSocket = video
                self.audioSocket = audio

                try main.connect(host: target.address, port: target.serverPort, timeoutMs: 7500)
                try main.write(sessionHeader(type: 0, sid: sid))
                AppLogger.log("OpCore", "main connected sid=\(sid)")

                try video.connect(host: target.address, port: target.serverPort, timeoutMs: 7500)
                try video.write(sessionHeader(type: 1, sid: sid))
                AppLogger.log("OpCore", "video connected sid=\(sid)")

                try audio.connect(host: target.address, port: target.serverPort, timeoutMs: 7500)
                try audio.write(sessionHeader(type: 2, sid: sid))
                AppLogger.log("OpCore", "audio connected sid=\(sid)")

                main.setTcpNoDelay(true)
                video.setTcpNoDelay(true)
                audio.setTcpNoDelay(true)
                main.setSendBufferSize(64 * 1024)

                try configureOpCoreSession(main: main, target: target)
                AppLogger.log("OpCore", "configureOpCoreSession sent")
                socketTransport = true
                return
            } catch {
                AppLogger.log("OpCore", "attempt \(attempt) failed: \(error.localizedDescription)")
                lastError = error
                closeSockets()
                if CFAbsoluteTimeGetCurrent() - start >= 1.5 { break }
                if attempt < 3 { Thread.sleep(forTimeInterval: 0.375) }
            }
        }
        throw lastError
    }

    private func sessionHeader(type: UInt8, sid: Int32) -> Data {
        var data = Data([UInt8]("OCR2".utf8))
        data.append(type)
        var sidBE = sid.bigEndian
        withUnsafeBytes(of: &sidBE) { data.append(contentsOf: $0) }
        return data
    }

    private func configureOpCoreSession(main: TcpSocket, target: Device) throws {
        var fps = Data([12])
        var maxFpsBE = Int32(target.maxFps).bigEndian
        withUnsafeBytes(of: &maxFpsBE) { fps.append(contentsOf: $0) }
        try main.write(fps)

        var cfg = Data([13])
        func appendBE(_ v: Int32) {
            var be = v.bigEndian
            withUnsafeBytes(of: &be) { cfg.append(contentsOf: $0) }
        }
        appendBE(Int32(target.maxSize))
        appendBE(Int32(target.maxVideoBit * 1_000_000))

        var flags: UInt8 = 0
        if target.isAudio { flags |= 1 }
        if target.useH265 && Self.supportH265 { flags |= 1 << 1 }
        if Self.supportOpus { flags |= 1 << 2 }
        if target.listenClip { flags |= 1 << 3 }
        if target.fluentMode { flags |= 1 << 4 }
        if target.keepWakeOnRunning { flags |= 1 << 5 }
        if target.isMicrophoneRelayEnabled { flags |= 1 << 6 }
        if target.isCameraRelayEnabled { flags |= 1 << 7 }
        cfg.append(flags)

        let startAppData = Data(target.startApp.utf8)
        appendBE(Int32(startAppData.count))
        cfg.append(startAppData)
        try main.write(cfg)
        AppLogger.log("OpCore", "CMD_CONFIG flags=0x\(String(format: "%02x", flags)) mic=\(target.isMicrophoneRelayEnabled) cam=\(target.isCameraRelayEnabled)")
    }

    // MARK: - ADB + Direct ADB Forward Port Connection
    private func connectAdbSession(target: Device) throws {
        AppLogger.log("ADB", "Trying direct shell sockets on \(target.address):\(Device.adbForwardPort)")
        progress("正在直连服务端口…")
        let directResult = tryShellSockets(host: target.address, port: Device.adbForwardPort)
        AppLogger.log("ADB", "tryShellSockets result=\(directResult)")
        if directResult == .connected {
            return
        }

        progress("正在连接 ADB…")
        let keyPair = try AdbKeyPair.loadOrGenerate()
        AppLogger.log("ADB", "Opening ADB TCP \(target.address):\(target.adbPort)")
        let client = try AdbClient(host: target.address, port: target.adbPort, keyPair: keyPair, timeoutMs: 8000)
        self.adb = client
        try checkCancelled()

        try startServer(adb: client)
        try connectStartedServer(adb: client, host: target.address, retryDirect: directResult == .refused)
    }

    private func tryShellSockets(host: String, port: Int) -> ShellConnection {
        var acceptedMain = false
        let main = TcpSocket()
        let video = TcpSocket()
        let audio = TcpSocket()
        self.mainSocket = main
        self.videoSocket = video
        self.audioSocket = audio

        do {
            try checkCancelled()
            try main.connect(host: host, port: port, timeoutMs: Self.shellConnectTimeoutMs)
            acceptedMain = true

            try checkCancelled()
            try video.connect(host: host, port: port, timeoutMs: Self.shellConnectTimeoutMs)

            try checkCancelled()
            try audio.connect(host: host, port: port, timeoutMs: Self.shellConnectTimeoutMs)

            try readShellHeaders(main: main, video: video)
            main.setTcpNoDelay(true)
            socketTransport = true
            return .connected
        } catch {
            closeSockets()
            if acceptedMain { return .partial }
            if case SocketError.connectionFailed(let msg) = error, msg.localizedCaseInsensitiveContains("refused") {
                return .refused
            }
            return .unreachable
        }
    }

    private func readShellHeaders(main: TcpSocket, video: TcpSocket) throws {
        main.setReadTimeout(ms: Self.shellHeaderTimeoutMs)
        video.setReadTimeout(ms: Self.shellHeaderTimeoutMs)

        let hasAudio = try main.readByte()
        var mainBytes = Data([hasAudio])
        if hasAudio > 1 {
            throw SocketError.readFailed("Invalid main header")
        }
        if hasAudio == 1 {
            let useOpus = try main.readByte()
            if useOpus > 1 { throw SocketError.readFailed("Invalid opus flag") }
            mainBytes.append(useOpus)
        }

        let videoHeader = try video.readExact(count: 9)
        let useH265 = videoHeader[0]
        let w = videoHeader.subdata(in: 1..<5).withUnsafeBytes { $0.loadUnaligned(as: Int32.self).bigEndian }
        let h = videoHeader.subdata(in: 5..<9).withUnsafeBytes { $0.loadUnaligned(as: Int32.self).bigEndian }
        if useH265 > 1 || w <= 0 || h <= 0 {
            throw SocketError.readFailed("Invalid video header")
        }

        prefetchLock.lock()
        mainPrefetch = mainBytes
        videoPrefetch = videoHeader
        prefetchLock.unlock()

        main.setReadTimeout(ms: 0)
        video.setReadTimeout(ms: 0)
    }

    private func startServer(adb: AdbClient) throws {
        progress("正在部署服务端…")
        let portHex = String(format: "%04X", Device.adbForwardPort)
        let online = (try? adb.runAdbCmd("grep -E '^[ ]*[0-9]+: [0-9A-F]+:\(portHex) [0-9A-F]+:[0-9A-F]+ 01 ' /proc/net/tcp /proc/net/tcp6 2>/dev/null")) ?? ""
        if online.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            _ = try? adb.runAdbCmd("pkill -f top.saymzx.easycontrol.server.Server || true")
        }

        try checkCancelled()
        let lsOut = (try? adb.runAdbCmd("ls /data/local/tmp/easycontrol_*")) ?? ""
        AppLogger.log("ADB", "Server jar check contains=\(lsOut.contains(Self.serverName))")
        if !lsOut.contains(Self.serverName) {
            _ = try? adb.runAdbCmd("rm -f /data/local/tmp/easycontrol_*")
            guard let jarURL = Bundle.main.url(forResource: "easycontrol_server", withExtension: "jar"),
                  let jarData = try? Data(contentsOf: jarURL) else {
                throw SocketError.readFailed("Missing bundled easycontrol_server.jar")
            }
            AppLogger.log("ADB", "Pushing easycontrol_server.jar bytes=\(jarData.count)")
            try adb.pushFile(data: jarData, remotePath: Self.serverName)
            AppLogger.log("ADB", "Push server jar complete")
        }
        try launchServer(adb: adb)
    }

    private func launchServer(adb: AdbClient) throws {
        try checkCancelled()
        progress("正在启动服务端…")
        AppLogger.log("ADB", "Opening shell to launch Server")
        let shell = try adb.getShell()
        self.shellStream = shell
        let cmd = "exec app_process -Djava.class.path=\(Self.serverName) / top.saymzx.easycontrol.server.Server"
            + " serverPort=\(Device.adbForwardPort)"
            + " listenClip=\(activeDevice.listenClip ? 1 : 0)"
            + " isAudio=\(activeDevice.isAudio ? 1 : 0)"
            + " maxSize=\(activeDevice.maxSize)"
            + " maxFps=\(activeDevice.maxFps)"
            + " maxVideoBit=\(activeDevice.maxVideoBit)"
            + " fluentMode=\(activeDevice.fluentMode ? 1 : 0)"
            + " keepAwake=\(activeDevice.keepWakeOnRunning ? 1 : 0)"
            + " supportH265=\((activeDevice.useH265 && Self.supportH265) ? 1 : 0)"
            + " supportOpus=\(Self.supportOpus ? 1 : 0)"
            + " startApp=\(activeDevice.startApp) \n"
        AppLogger.log("ADB", "Launching: \(cmd.trimmingCharacters(in: .whitespacesAndNewlines))")
        try shell.write(Data(cmd.utf8))
    }

    private func connectStartedServer(adb: AdbClient, host: String, retryDirect: Bool) throws {
        Thread.sleep(forTimeInterval: 0.05)
        progress("正在连接被控端服务…")
        var tryDirect = retryDirect
        for _ in 0..<40 {
            try checkCancelled()
            if tryDirect {
                let res = tryShellSockets(host: host, port: Device.adbForwardPort)
                if res == .connected { return }
                if res == .partial {
                    shellStream?.close()
                    try launchServer(adb: adb)
                }
                if res != .refused { tryDirect = false }
            }
            do {
                if mainBufferStream == nil {
                    mainBufferStream = try adb.tcpForward(port: Device.adbForwardPort)
                    tryDirect = false
                }
                if videoBufferStream == nil {
                    videoBufferStream = try adb.tcpForward(port: Device.adbForwardPort)
                }
                if audioBufferStream == nil {
                    audioBufferStream = try adb.tcpForward(port: Device.adbForwardPort)
                }
                return
            } catch {
                Thread.sleep(forTimeInterval: 0.35)
            }
        }
        throw SocketError.connectionFailed("连接被控端失败")
    }

    // MARK: - Stream Read / Write
    func readDeviceBrand() -> String {
        if activeDevice.usesOpCore {
            let b = (try? DeviceOperations(device: activeDevice).readOpCoreBrand()) ?? opCoreBrand
            AppLogger.log("Brand", "OpCore resolved brand='\(b)'")
            return b
        }
        guard let adb else { return "" }
        let b = DeviceOperations.resolveBrandFromAdb(adb)
        AppLogger.log("Brand", "ADB resolved brand='\(b)'")
        return b
    }

    func runShell(_ cmd: String) throws -> String {
        guard let adb else { throw SocketError.connectionFailed("ADB unavailable") }
        return try adb.runAdbCmd(cmd)
    }

    func readByteFromMain() throws -> UInt8 {
        prefetchLock.lock()
        if !mainPrefetch.isEmpty {
            let b = mainPrefetch.removeFirst()
            prefetchLock.unlock()
            return b
        }
        prefetchLock.unlock()
        if socketTransport, let mainSocket { return try mainSocket.readByte() }
        if let mainBufferStream { return try mainBufferStream.readByte() }
        throw SocketError.closed
    }

    func readByteFromVideo() throws -> UInt8 {
        prefetchLock.lock()
        if !videoPrefetch.isEmpty {
            let b = videoPrefetch.removeFirst()
            prefetchLock.unlock()
            return b
        }
        prefetchLock.unlock()
        if socketTransport, let videoSocket { return try videoSocket.readByte() }
        if let videoBufferStream { return try videoBufferStream.readByte() }
        throw SocketError.closed
    }

    func readInt32FromMain() throws -> Int32 {
        if socketTransport, let mainSocket { return try mainSocket.readInt32BigEndian() }
        if let mainBufferStream { return try mainBufferStream.readInt32BigEndian() }
        throw SocketError.closed
    }

    func readInt32FromVideo() throws -> Int32 {
        prefetchLock.lock()
        if videoPrefetch.count >= 4 {
            let d = videoPrefetch.prefix(4)
            videoPrefetch.removeFirst(4)
            prefetchLock.unlock()
            return d.withUnsafeBytes { $0.loadUnaligned(as: Int32.self).bigEndian }
        }
        prefetchLock.unlock()
        if socketTransport, let videoSocket { return try videoSocket.readInt32BigEndian() }
        if let videoBufferStream { return try videoBufferStream.readInt32BigEndian() }
        throw SocketError.closed
    }

    func readExactFromMain(count: Int) throws -> Data {
        if socketTransport, let mainSocket { return try mainSocket.readExact(count: count) }
        if let mainBufferStream { return try mainBufferStream.readExact(count: count) }
        throw SocketError.closed
    }

    func readFrameFromVideo() throws -> Data {
        if socketTransport, let videoSocket { return try videoSocket.readFrame() }
        if let videoBufferStream { return try videoBufferStream.readFrame() }
        throw SocketError.closed
    }

    func readFrameFromAudio() throws -> Data {
        if socketTransport, let audioSocket { return try audioSocket.readFrame() }
        if let audioBufferStream { return try audioBufferStream.readFrame() }
        throw SocketError.closed
    }

    func writeToMain(_ data: Data) throws {
        writeLock.lock()
        defer { writeLock.unlock() }
        if socketTransport, let mainSocket {
            try mainSocket.write(data)
        } else if let mainBufferStream {
            try mainBufferStream.write(data)
        } else {
            throw SocketError.closed
        }
    }

    func writeMicrophoneFrame(_ pcm: Data) throws {
        guard isOpCoreServer, let audioSocket else {
            throw SocketError.writeFailed("Microphone relay requires OpCore")
        }
        micWriteLock.lock()
        defer { micWriteLock.unlock() }
        var pkt = Data(capacity: 4 + pcm.count)
        var lenBE = Int32(pcm.count).bigEndian
        withUnsafeBytes(of: &lenBE) { pkt.append(contentsOf: $0) }
        if !pcm.isEmpty { pkt.append(pcm) }
        try audioSocket.write(pkt)
    }

    private func closeSockets() {
        mainSocket?.close()
        videoSocket?.close()
        audioSocket?.close()
        mainSocket = nil
        videoSocket = nil
        audioSocket = nil
    }

    func close() {
        if isClosed { return }
        isClosed = true
        shellStream?.close()
        closeSockets()
        mainBufferStream?.close()
        videoBufferStream?.close()
        audioBufferStream?.close()
        adb?.close()
    }
}
