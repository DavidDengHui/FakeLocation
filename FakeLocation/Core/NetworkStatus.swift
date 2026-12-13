import Foundation
import Network

enum NetworkStatus {
    static let tunnelIP = "10.7.0.1"
    static let tunnelPort: UInt16 = 49152
    // remotepairingd resets pair-verify from on-device sources, and a loopback
    // TCP accept is a false positive; only the VPN-swapped peer path works. The
    // peer route is overridden by iOS on cellular (LocalDevVPN issue #31).
    static let candidateHosts = [tunnelIP]

    private static let pathMonitor: NWPathMonitor = {
        let monitor = NWPathMonitor()
        monitor.start(queue: DispatchQueue(label: "com.ddh.fakelocation.path"))
        return monitor
    }()

    // Cellular data on, no Wi-Fi: the system default route overrides the tunnel
    // routes. With cellular data off (and no Wi-Fi) the tunnel routes apply.
    static var isCellularOnlyWithData: Bool {
        let path = pathMonitor.currentPath
        return path.status == .satisfied
            && path.usesInterfaceType(.cellular)
            && !path.usesInterfaceType(.wifi)
    }

    // The default path never lists the tunnel (its routes are non-default), so
    // a monitor scoped to .other is required to see utun come and go.
    private static let tunnelMonitor: NWPathMonitor = {
        let monitor = NWPathMonitor(requiredInterfaceType: .other)
        monitor.start(queue: DispatchQueue(label: "com.ddh.fakelocation.tunnelpath"))
        return monitor
    }()

    static var hasTunnelInterface: Bool {
        tunnelMonitor.currentPath.status == .satisfied
    }

    static var cellularDataOn: Bool {
        pathMonitor.currentPath.usesInterfaceType(.cellular)
    }

    static var onWiFi: Bool {
        pathMonitor.currentPath.usesInterfaceType(.wifi)
    }

    // Path observation only; never opens a socket. The predicate must hold
    // continuously for `stable` seconds: VPN connect/disconnect emits transient
    // interface-less paths that would otherwise fake a "data off" reading.
    static func waitForPath(timeout: TimeInterval, stable: TimeInterval = 1.0,
                            _ predicate: (NWPath) -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var heldSince: Date?
        while Date() < deadline {
            if predicate(pathMonitor.currentPath) {
                let now = Date()
                if heldSince == nil { heldSince = now }
                if now.timeIntervalSince(heldSince ?? now) >= stable { return true }
            } else {
                heldSince = nil
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return false
    }

    struct ProbeResult: Sendable {
        let reachable: Bool
        let detail: String
        let host: String?
    }

    static var hasWiFiAddress: Bool {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0 else { return false }
        defer { freeifaddrs(addresses) }
        var current = addresses
        while let entry = current {
            let item = entry.pointee
            if String(cString: item.ifa_name) == "en0",
               item.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING),
               let address = item.ifa_addr,
               address.pointee.sa_family == sa_family_t(AF_INET) ||
                address.pointee.sa_family == sa_family_t(AF_INET6) {
                return true
            }
            current = item.ifa_next
        }
        return false
    }

    private static func errorCode(_ error: NWError) -> String {
        switch error {
        case .posix(let code): return "posix=\(code.rawValue)"
        case .dns(let code): return "dns=\(code)"
        case .tls(let code): return "tls=\(code)"
        default: return "unknown"
        }
    }

    static func probe(timeout: TimeInterval = 3) async -> ProbeResult {
        var lastDetail = "tcp=timeout"
        let perHost = max(0.8, timeout / Double(candidateHosts.count))
        for host in candidateHosts {
            let result = await probe(host: host, timeout: perHost)
            if result.reachable {
                return ProbeResult(reachable: true, detail: "\(result.detail) via \(host)", host: host)
            }
            lastDetail = "\(result.detail) via \(host)"
        }
        return ProbeResult(reachable: false, detail: lastDetail, host: nil)
    }

    private static func probe(host: String, timeout: TimeInterval) async -> ProbeResult {
        await withCheckedContinuation { continuation in
            let connection = NWConnection(host: NWEndpoint.Host(host),
                                          port: NWEndpoint.Port(rawValue: tunnelPort)!,
                                          using: .tcp)
            let queue = DispatchQueue(label: "com.ddh.fakelocation.probe")
            var completed = false
            let finish: (Bool, String) -> Void = { reachable, detail in
                guard !completed else { return }
                completed = true
                connection.stateUpdateHandler = nil
                connection.cancel()
                continuation.resume(returning: ProbeResult(reachable: reachable, detail: detail, host: host))
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true, "tcp=ready")
                case .waiting(let error): finish(false, "tcp=waiting(\(errorCode(error)))")
                case .failed(let error): finish(false, "tcp=failed(\(errorCode(error)))")
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(false, "tcp=timeout") }
        }
    }
}
