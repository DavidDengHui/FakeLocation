import Foundation
import Network

enum NetworkStatus {
    static let tunnelIP = "10.7.0.1"
    static let loopbackIP = "127.0.0.1"
    static let tunnelPort: UInt16 = 49152
    // remotepairingd accepts the pairing TCP on loopback, but the CDTunnel
    // listener it creates only answers on the device's real interfaces, so own
    // interface addresses come first. The VPN peer route is overridden by iOS on
    // cellular (LocalDevVPN issue #31), making the tunnel a Wi-Fi-only fallback.
    static var candidateHosts: [String] {
        localInterfaceHosts() + [tunnelIP, loopbackIP]
    }

    static func localInterfaceHosts() -> [String] {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0 else { return [] }
        defer { freeifaddrs(addresses) }
        var found: [(priority: Int, host: String)] = []
        var current = addresses
        while let entry = current {
            let item = entry.pointee
            current = item.ifa_next
            let name = String(cString: item.ifa_name)
            let priority: Int
            if name == "en0" { priority = 0 }
            else if name.hasPrefix("pdp_ip") { priority = 1 }
            else if name.hasPrefix("utun") { priority = 2 }
            else { continue }
            guard item.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING),
                  let address = item.ifa_addr,
                  address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            let text: String? = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { pointer in
                guard inet_ntop(AF_INET, &pointer.pointee.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else {
                    return nil
                }
                return String(cString: buffer)
            }
            guard let text, !text.hasPrefix("127."), !text.hasPrefix("169.254."),
                  !found.contains(where: { $0.host == text }) else { continue }
            found.append((priority, text))
        }
        return found.sorted { $0.priority < $1.priority }.map(\.host)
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
