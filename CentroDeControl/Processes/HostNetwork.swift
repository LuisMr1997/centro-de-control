import Foundation
import Darwin

/// Network facts of this Mac read from the system: interface addresses and which local ports a device on the LAN
/// can reach. The only place that asks the OS about the network; callers get plain values.
nonisolated enum HostNetwork {
    /// S33: IPv4 of this Mac's network interfaces (en*: Wi-Fi, Ethernet), the order of the interfaces.
    static func lanIPv4() -> [String] {
        var found: [(name: String, ip: String)] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = p.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
                  (p.pointee.ifa_flags & UInt32(IFF_UP)) != 0 else { continue }
            let name = String(cString: p.pointee.ifa_name)
            guard name.hasPrefix("en") else { continue }   // utun = VPN, bridge/awdl = no LAN for a device
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(MemoryLayout<sockaddr_in>.size), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if !ip.isEmpty, !ip.hasPrefix("169.254."), !ip.hasPrefix("127.") { found.append((name, ip)) }
        }
        let num = { (n: String) in Int(n.dropFirst(2)) ?? 99 }
        return found.sorted { num($0.name) < num($1.name) }.map(\.ip)
    }

    /// S37: does an `lsof -iTCP:<port> -sTCP:LISTEN` answer show a listener reachable from the LAN?
    static func listensOnLAN(lsof: String, port: Int) -> Bool {
        lsof.split(whereSeparator: \.isNewline).contains { line in
            guard line.contains("(LISTEN)"), let addr = line.split(separator: " ").first(where: { $0.hasSuffix(":\(port)") }) else { return false }
            let host = addr.dropLast(":\(port)".count)
            return !["127.0.0.1", "[::1]", "localhost"].contains(String(host))
        }
    }

    /// Every IP of this Mac's interfaces (IPv4 + IPv6, no loopback or link-local): «esta Mac» when classifying.
    static func ownIPs() -> Set<String> {
        var out: Set<String> = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return out }
        defer { freeifaddrs(ifaddr) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = p.pointee.ifa_addr else { continue }
            let family = sa.pointee.sa_family
            guard family == UInt8(AF_INET) || family == UInt8(AF_INET6) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let len = socklen_t(family == UInt8(AF_INET) ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size)
            if getnameinfo(sa, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let bytes = host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                let s = String(decoding: bytes, as: UTF8.self).split(separator: "%").first.map(String.init) ?? ""
                if !s.isEmpty, !s.hasPrefix("127."), s != "::1", !s.hasPrefix("fe80") { out.insert(s) }
            }
        }
        return out
    }

    /// S37: adb reverse targets of the connected devices (device port -> this Mac's port) whose Mac port also
    /// listens on the LAN, so «Esta Mac <IP>» can point a device at it directly.
    static func lanPortMap(serials: [String]) -> [Int: Int] {
        var map: [Int: Int] = [:]
        for s in serials { map.merge(Adb.reverseMap(Adb.run(["-s", s, "reverse", "--list"])), uniquingKeysWith: { a, _ in a }) }
        return map.filter { _, mac in
            listensOnLAN(lsof: lsofListen(mac), port: mac)
        }
    }

    private static func lsofListen(_ port: Int) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        p.arguments = ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
