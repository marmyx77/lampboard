import Darwin
import Foundation
import LampBoardNodeLink

/// What kind of network an address is on (§2.4 and §2.5 of the mobile plan).
///
/// At home a machine answers on the LAN, on OpenSSH's own port 22. Over the
/// tailnet it answers on **2222**: the tailnet's port 22 is Tailscale SSH, which
/// lets a tailnet device in without reading `authorized_keys`, so the limits
/// `lampd devices add` writes there (`restrict`, `command=`, `from=`) do not
/// hold on it (M14, Q23).
enum AddressKind: String, Sendable, Equatable {
    case lan, tailnet, other
}

/// An IPv4 network the phone is on: an address and its mask.
struct IPv4Network: Sendable, Equatable {
    let address: UInt32
    let mask: UInt32

    init(address: UInt32, mask: UInt32) {
        self.address = address
        self.mask = mask
    }

    /// `192.168.178.0/24`, for the tests.
    init?(_ cidr: String) {
        let parts = cidr.split(separator: "/")
        guard parts.count == 2, let base = MachineAddressing.ipv4(String(parts[0])),
              let bits = Int(parts[1]), (0...32).contains(bits) else { return nil }
        let mask: UInt32 = bits == 0 ? 0 : ~UInt32(0) << UInt32(32 - bits)
        self.init(address: base & mask, mask: mask)
    }

    func contains(_ ip: UInt32) -> Bool { ip & mask == address & mask }
}

/// Which of a machine's addresses to try first, and what an address is.
enum MachineAddressing {
    /// OpenSSH at home.
    static let lanPort = 22
    /// OpenSSH over the tailnet (M26): 22 there is Tailscale SSH.
    static let tailnetPort = 2222

    static func kind(of host: String) -> AddressKind {
        let host = host.lowercased()
        if host.hasSuffix(".ts.net") { return .tailnet }
        if host.hasPrefix("fd7a:115c:a1e0:") { return .tailnet }
        if host.hasSuffix(".local") { return .lan }
        guard let ip = ipv4(host) else { return .other }
        if IPv4Network(address: 0x6440_0000, mask: 0xFFC0_0000).contains(ip) { return .tailnet }  // the tailnet's CGNAT range, /10
        let privateRanges: [(UInt32, UInt32)] = [(0x0A00_0000, 0xFF00_0000), (0xAC10_0000, 0xFFF0_0000), (0xC0A8_0000, 0xFFFF_0000)]
        for range in privateRanges where IPv4Network(address: range.0, mask: range.1).contains(ip) {
            return .lan
        }
        return .other
    }

    /// Port 22 of a tailnet address: Tailscale SSH, where the read key's limits do not hold.
    static func isTailscaleSSH(host: String, port: Int) -> Bool {
        port == 22 && kind(of: host) == .tailnet
    }

    /// The order to try a machine's addresses in.
    ///
    /// On the home network (the phone has an interface on the network of one of
    /// the machine's LAN addresses) the LAN comes first; away from it, the
    /// tailnet. When that cannot be told (a LAN address that is a name), the
    /// address that worked last comes first. The others follow: one that does
    /// not answer costs only its connect deadline, and the host key decides who
    /// answered, never the address.
    static func order(_ endpoints: [NodeEndpoint], phone networks: [IPv4Network],
                      lastGood: NodeEndpoint?) -> [NodeEndpoint] {
        guard endpoints.count > 1 else { return endpoints }
        let lanIPs = endpoints.filter { kind(of: $0.host) == .lan }.compactMap { ipv4($0.host) }
        let decidable = !lanIPs.isEmpty && lanIPs.count == endpoints.filter { kind(of: $0.host) == .lan }.count
        if decidable {
            let atHome = lanIPs.contains { ip in networks.contains { $0.contains(ip) } }
            let first: AddressKind = atHome ? .lan : .tailnet
            let last: AddressKind = atHome ? .tailnet : .lan
            return endpoints.filter { kind(of: $0.host) == first }
                + endpoints.filter { kind(of: $0.host) == .other }
                + endpoints.filter { kind(of: $0.host) == last }
        }
        if let lastGood, endpoints.contains(lastGood) {
            return [lastGood] + endpoints.filter { $0 != lastGood }
        }
        return endpoints
    }

    /// `a.b.c.d`, or `nil`.
    static func ipv4(_ text: String) -> UInt32? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var value: UInt32 = 0
        for part in parts {
            guard !part.isEmpty, part.count <= 3, part.allSatisfy(\.isNumber), let byte = UInt32(part), byte <= 255 else {
                return nil
            }
            value = value << 8 | byte
        }
        return value
    }
}

/// The IPv4 networks this phone is on now, without loopback and without the
/// tailnet's own interface (its 100.x network says nothing about being home).
enum PhoneNetworks {
    static func current() -> [IPv4Network] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let start = first else { return [] }
        defer { freeifaddrs(first) }
        var networks: [IPv4Network] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = start
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            let flags = Int32(entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  let netmask = entry.pointee.ifa_netmask else { continue }
            let ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let mask = netmask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let network = IPv4Network(address: ip & mask, mask: mask)
            if IPv4Network(address: 0x6440_0000, mask: 0xFFC0_0000).contains(ip) { continue }
            networks.append(network)
        }
        return networks
    }
}
