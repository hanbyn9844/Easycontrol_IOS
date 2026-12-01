import Foundation

enum ResolvedRouteKind: Sendable {
    case lan
    case wan

    var label: String {
        switch self {
        case .lan: return L("内网", "LAN")
        case .wan: return L("外网", "WAN")
        }
    }
}

struct ResolvedEndpoint: Sendable {
    let kind: ResolvedRouteKind
    let host: String
    let serverPort: Int
    let adbPort: Int

    func displayPort(usesOpCore: Bool) -> Int {
        usesOpCore ? serverPort : adbPort
    }

    func applying(to device: Device) -> Device {
        device.applyingEndpoint(
            host: host,
            serverPort: serverPort,
            adbPort: adbPort,
            forcedMode: kind == .lan ? .lan : .wan
        )
    }
}

final class EndpointResolver: @unchecked Sendable {
    static let shared = EndpointResolver()

    private static let cacheTTL: CFAbsoluteTime = 20
    private static let probeTimeoutMs: Int = 550

    private let lock = NSLock()
    private var routeCache: [String: (kind: ResolvedRouteKind, timestamp: CFAbsoluteTime)] = [:]

    private init() {}

    func candidates(
        for device: Device,
        globalRoute: GlobalNetworkRoute = AppSettings.currentNetworkRoute,
        forceFreshProbe: Bool,
        progress: ((String) -> Void)? = nil
    ) throws -> [ResolvedEndpoint] {
        let lanEndpoint: ResolvedEndpoint? = device.hasLan
            ? ResolvedEndpoint(kind: .lan, host: device.trimmedLanAddress, serverPort: device.lanServerPort, adbPort: device.lanAdbPort)
            : nil
        let wanEndpoint: ResolvedEndpoint? = device.hasWan
            ? ResolvedEndpoint(kind: .wan, host: device.trimmedWanAddress, serverPort: device.serverPort, adbPort: device.adbPort)
            : nil

        let strategy = device.resolvedRouteStrategy(global: globalRoute)
        switch strategy {
        case .lan:
            if let lanEndpoint { return [lanEndpoint] }
            throw SocketError.invalidAddress(L("该设备未配置内网地址", "LAN address not configured"))
        case .wan:
            if let wanEndpoint { return [wanEndpoint] }
            throw SocketError.invalidAddress(L("该设备未配置外网地址", "WAN address not configured"))
        case .auto:
            if let lanEndpoint, let wanEndpoint {
                if !forceFreshProbe, let cached = cachedRoute(for: device.uuid) {
                    return cached == .lan ? [lanEndpoint, wanEndpoint] : [wanEndpoint, lanEndpoint]
                }
                let probePort = lanEndpoint.displayPort(usesOpCore: device.usesOpCore)
                progress?(L("正在探测内网…", "Probing LAN…"))
                AppLogger.log("Route", "Probing LAN \(lanEndpoint.host):\(probePort) (timeout=\(Self.probeTimeoutMs)ms)")
                if isReachable(host: lanEndpoint.host, port: probePort, timeoutMs: Self.probeTimeoutMs) {
                    AppLogger.log("Route", "LAN probe succeeded for \(device.name)")
                    recordSuccess(uuid: device.uuid, kind: .lan)
                    return [lanEndpoint, wanEndpoint]
                } else {
                    AppLogger.log("Route", "LAN unreachable, using WAN \(wanEndpoint.host)")
                    recordSuccess(uuid: device.uuid, kind: .wan)
                    return [wanEndpoint]
                }
            } else if let lanEndpoint {
                return [lanEndpoint]
            } else if let wanEndpoint {
                return [wanEndpoint]
            } else {
                throw SocketError.invalidAddress(L("请先配置设备地址", "Please configure a device address"))
            }
        }
    }

    func recordSuccess(uuid: String, kind: ResolvedRouteKind) {
        lock.lock()
        routeCache[uuid] = (kind, CFAbsoluteTimeGetCurrent())
        lock.unlock()
    }

    func invalidate(uuid: String) {
        lock.lock()
        routeCache.removeValue(forKey: uuid)
        lock.unlock()
    }

    func invalidateAll() {
        lock.lock()
        routeCache.removeAll()
        lock.unlock()
    }

    private func cachedRoute(for uuid: String) -> ResolvedRouteKind? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = routeCache[uuid] else { return nil }
        if CFAbsoluteTimeGetCurrent() - entry.timestamp > Self.cacheTTL {
            routeCache.removeValue(forKey: uuid)
            return nil
        }
        return entry.kind
    }

    private func isReachable(host: String, port: Int, timeoutMs: Int) -> Bool {
        let probe = TcpSocket()
        defer { probe.close() }
        do {
            try probe.connect(host: host, port: port, timeoutMs: timeoutMs)
            return true
        } catch {
            return false
        }
    }
}
