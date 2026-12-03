import Darwin
import Dispatch
import Foundation
import Network

struct DiscoveredADBTarget: Identifiable, Hashable, Sendable {
    enum Source: String, Sendable {
        case hotspotGateway = "热点/常用网关"
        case lanScan = "局域网 5555 扫描"
        case bonjour = "Bonjour 服务发现"
    }

    let host: String
    let port: UInt16
    let name: String
    let source: Source

    var id: String { "\(host):\(port)" }
}

final class DeviceDiscovery: @unchecked Sendable {
    private var browsers: [NWBrowser] = []
    private let queue = DispatchQueue(label: "app.xuewan.discovery")

    static func currentWiFiIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallback: String?
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
                  let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                addr,
                socklen_t(addr.pointee.sa_len),
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard result == 0 else { continue }
            let ip = String(cString: hostname)
            let name = String(cString: current.pointee.ifa_name)
            if name == "en0" {
                return ip
            }
            if fallback == nil, name.hasPrefix("en") {
                fallback = ip
            }
        }
        return fallback
    }

    /// Starts Bonjour browsing for `_adb._tcp` and `_adb-tls-connect._tcp`.
    func startBonjour(onServiceFound: @escaping @Sendable (String, String) -> Void) {
        stopBonjour()
        for serviceType in ["_adb._tcp", "_adb-tls-connect._tcp"] {
            let browser = NWBrowser(for: .bonjour(type: serviceType, domain: nil), using: .tcp)
            browser.browseResultsChangedHandler = { results, _ in
                for result in results {
                    if case .service(let name, let type, _, _) = result.endpoint {
                        onServiceFound(name, type)
                    }
                }
            }
            browser.start(queue: queue)
            browsers.append(browser)
        }
    }

    func stopBonjour() {
        for browser in browsers {
            browser.cancel()
        }
        browsers.removeAll()
    }

    /// Probes prioritized hotspot/gateway hosts and optionally scans the local /24 subnet on port 5555.
    static func scanPort5555(
        fullSubnet: Bool,
        onFound: @escaping @Sendable (DiscoveredADBTarget) -> Void
    ) async {
        let localIP = currentWiFiIPv4()
        var ordered: [(host: String, source: DiscoveredADBTarget.Source, label: String)] = []
        var seen = Set<String>()

        func enqueue(_ host: String, source: DiscoveredADBTarget.Source, label: String) {
            guard host != localIP, !seen.contains(host) else { return }
            seen.insert(host)
            ordered.append((host, source, label))
        }

        if let localIP {
            let parts = localIP.split(separator: ".")
            if parts.count == 4 {
                let prefix = "\(parts[0]).\(parts[1]).\(parts[2])"
                enqueue("\(prefix).1", source: .hotspotGateway, label: "当前网段网关")
                enqueue("\(prefix).2", source: .hotspotGateway, label: "当前网段 .2")
            }
        }

        // Common car / Android hotspot gateway addresses.
        for gateway in ["192.168.43.1", "192.168.49.1", "192.168.137.1", "172.20.10.1", "192.168.1.1", "192.168.0.1"] {
            enqueue(gateway, source: .hotspotGateway, label: "常见热点网关")
        }

        if fullSubnet, let localIP {
            let parts = localIP.split(separator: ".")
            if parts.count == 4 {
                let prefix = "\(parts[0]).\(parts[1]).\(parts[2])"
                for octet in 1...254 {
                    enqueue("\(prefix).\(octet)", source: .lanScan, label: "局域网主机")
                }
            }
        }

        let maxConcurrent = 24
        await withTaskGroup(of: Void.self) { group in
            var active = 0
            for candidate in ordered {
                if Task.isCancelled { break }
                if active >= maxConcurrent {
                    await group.next()
                    active -= 1
                }
                active += 1
                group.addTask {
                    if await Self.tcpPortOpen(host: candidate.host, port: 5555, timeout: 0.45) {
                        onFound(DiscoveredADBTarget(
                            host: candidate.host,
                            port: 5555,
                            name: candidate.label,
                            source: candidate.source
                        ))
                    }
                }
            }
        }
    }

    private static func tcpPortOpen(host: String, port: UInt16, timeout: TimeInterval) async -> Bool {
        guard let ipv4 = IPv4Address(host), let nwPort = NWEndpoint.Port(rawValue: port) else {
            return false
        }
        return await withCheckedContinuation { continuation in
            let params = NWParameters.tcp
            if !host.hasPrefix("127.") {
                params.prohibitedInterfaceTypes = [.cellular]
            }
            let conn = NWConnection(host: .ipv4(ipv4), port: nwPort, using: params)
            let probeQueue = DispatchQueue(label: "app.xuewan.scan.\(host)")
            var resumed = false

            func complete(_ isOpen: Bool) {
                guard !resumed else { return }
                resumed = true
                conn.stateUpdateHandler = nil
                conn.cancel()
                continuation.resume(returning: isOpen)
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    complete(true)
                case .failed, .cancelled:
                    complete(false)
                default:
                    break
                }
            }
            conn.start(queue: probeQueue)
            probeQueue.asyncAfter(deadline: .now() + timeout) {
                complete(false)
            }
        }
    }
}
