import Foundation
import Network

enum NetworkStatus {
    static let tunnelIP = "10.7.0.1"
    static let localHost = "127.0.0.1"
    static let tunnelPort: UInt16 = 49152
    /// 免 VPN 直连使用的 lockdownd 端口（不经过 RemotePairing 49152）。
    static let lockdownPort: UInt16 = 62078

    private static func makeMonitor(_ type: NWInterface.InterfaceType, _ label: String) -> NWPathMonitor {
        let monitor = NWPathMonitor(requiredInterfaceType: type)
        monitor.start(queue: DispatchQueue(label: label))
        return monitor
    }

    private static let cellularMonitor = makeMonitor(.cellular, "com.ddh.blink.path.cell")
    private static let tunnelMonitor = makeMonitor(.other, "com.ddh.blink.path.tunnel")

    static var onWiFi: Bool { hasWiFiAddress }
    static var cellularDataOn: Bool { cellularMonitor.currentPath.status == .satisfied }
    static var hasTunnelInterface: Bool { tunnelMonitor.currentPath.status == .satisfied }

    static var isCellularOnlyWithData: Bool {
        cellularDataOn && !onWiFi
    }

    static func waitForCondition(timeout: TimeInterval, stable: TimeInterval = 1.0,
                                 _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var heldSince: Date?
        while Date() < deadline {
            if condition() {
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

    static func probe(timeout: TimeInterval = 3) async -> ProbeResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = LocalLoopback.probe(port: lockdownPort,
                                                 timeout: min(max(0.6, timeout), 2.0))
                continuation.resume(returning: Self.result(result))
            }
        }
    }

    private static func result(_ result: LocalLoopback.ProbeResult) -> ProbeResult {
        switch result {
        case .connected:
            return ProbeResult(reachable: true, detail: "direct-lockdown=ready", host: localHost)
        case .noInterface:
            return ProbeResult(reachable: false, detail: "direct-lockdown=no-interface", host: nil)
        case .failed(let reason):
            return ProbeResult(reachable: false, detail: "direct-lockdown=\(reason)", host: nil)
        }
    }
}
