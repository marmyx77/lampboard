import Foundation

/// An address as bytes, however it was written: 4 for IPv4, 16 for IPv6.
public enum HostBytes {

    /// nil when the host is a name. A host that ends in a number, or has a colon,
    /// is an address or nothing: what cannot be read is `[]`, and is refused.
    public static func read(_ raw: String) -> [UInt8]? {
        var host = raw.lowercased()
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host.contains(":") { return v6(host) ?? [] }
        while host.hasSuffix(".") { host.removeLast() }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard let last = parts.last, number(last) != nil || last.allSatisfy({ $0.isASCII && $0.isNumber }) && !last.isEmpty || last.hasPrefix("0x") else { return nil }
        return v4(parts) ?? []
    }

    /// Decimal, octal after a 0, hexadecimal after 0x: as a resolver reads it.
    private static func number(_ s: String) -> UInt64? {
        if s.hasPrefix("0x") { return s.count == 2 ? 0 : UInt64(s.dropFirst(2), radix: 16) }
        if s.hasPrefix("0"), s.count > 1 { return UInt64(s, radix: 8) }
        return s.allSatisfy({ $0.isASCII && $0.isNumber }) ? UInt64(s) : nil
    }

    private static func v4(_ parts: [String]) -> [UInt8]? {
        guard (1...4).contains(parts.count) else { return nil }
        var numbers: [UInt64] = []
        for part in parts {
            guard let n = number(part) else { return nil }
            numbers.append(n)
        }
        // The last one fills what is left: 127.1 is 127.0.0.1.
        let left = 5 - numbers.count
        guard numbers.dropLast().allSatisfy({ $0 < 256 }), numbers.last! < UInt64(1) << UInt64(8 * left) else { return nil }
        var out = numbers.dropLast().map { UInt8($0) }
        for i in (0..<left).reversed() { out.append(UInt8(numbers.last! >> UInt64(8 * i) & 0xFF)) }
        return out
    }

    private static func v6(_ host: String) -> [UInt8]? {
        // A zone (`%`) is of a machine's own network, and no letter of an address.
        guard host.allSatisfy({ $0.isHexDigit && $0.isASCII || $0 == ":" || $0 == "." }) else { return nil }
        let halves = host.components(separatedBy: "::")
        guard halves.count <= 2 else { return nil }
        func groups(_ s: String) -> [UInt8]? {
            if s.isEmpty { return [] }
            var out: [UInt8] = []
            let all = s.components(separatedBy: ":")
            for (i, g) in all.enumerated() {
                if g.contains(".") {
                    let four = g.components(separatedBy: ".")
                    guard i == all.count - 1, four.count == 4 else { return nil }
                    for d in four {
                        guard let n = UInt8(d) else { return nil }
                        out.append(n)
                    }
                } else {
                    guard (1...4).contains(g.count), let n = UInt16(g, radix: 16) else { return nil }
                    out += [UInt8(n >> 8), UInt8(n & 0xFF)]
                }
            }
            return out
        }
        guard let head = groups(halves[0]), let tail = halves.count == 2 ? groups(halves[1]) : [] else { return nil }
        if halves.count == 1 { return head.count == 16 ? head : nil }
        guard head.count + tail.count <= 14 else { return nil }
        return head + [UInt8](repeating: 0, count: 16 - head.count - tail.count) + tail
    }
}

/// Whether a host is one anybody on the internet has: nothing is ever asked of
/// this machine, of its network or of a name only they know because a file or a
/// pasted line said so.
public enum PublicHost {

    /// Ranges that are nobody's on the internet: the first bytes, and how many bits of them count.
    private static let special4: [([UInt8], Int)] = [
        ([0], 8), ([10], 8), ([100, 64], 10), ([127], 8), ([169, 254], 16), ([172, 16], 12), ([192, 0, 0], 24), ([192, 0, 2], 24), ([192, 88, 99], 24),
        ([192, 168], 16), ([198, 18], 15), ([198, 51, 100], 24), ([203, 0, 113], 24), ([224], 4), ([240], 4),
    ]
    /// Of 2000::/3, which is all that is given out: what carries another address, or is for documents.
    private static let special6: [([UInt8], Int)] = [
        ([0x20, 0x01, 0x00], 23), ([0x20, 0x01, 0x0D, 0xB8], 32), ([0x20, 0x02], 16), ([0x3F, 0xFF, 0x00], 20),
    ]

    /// Names that are a network's own, or that nobody may register.
    private static let privateEnds: Set<String> = [
        "local", "localhost", "localdomain", "internal", "intranet", "private", "corp", "home", "lan", "arpa", "test", "invalid", "example", "onion", "alt", "host", "domain", "workgroup",
        "fritz.box", "ts.net", "tailscale.net", "beta.tailscale.net", "nip.io", "sslip.io", "xip.io", "lvh.me", "localtest.me", "vcap.me", "lacolhost.com",
    ]

    public static func isPublic(bytes: [UInt8]) -> Bool {
        switch bytes.count {
        case 4: return !special4.contains { within(bytes, $0.0, $0.1) }
        case 16:
            // An IPv4 inside an IPv6 is judged as what it is.
            if bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF { return isPublic(bytes: Array(bytes[12...])) }
            return within(bytes, [0x20], 3) && !special6.contains { within(bytes, $0.0, $0.1) }
        default: return false
        }
    }

    private static func within(_ bytes: [UInt8], _ prefix: [UInt8], _ bits: Int) -> Bool {
        (0..<bits).allSatisfy { bit in
            let mask = UInt8(0x80) >> UInt8(bit % 8), at = bit / 8
            return bytes[at] & mask == (at < prefix.count ? prefix[at] : 0) & mask
        }
    }

    /// A host as it is written. A name is judged by its words here, and by what it
    /// resolves to by whoever asks it anything.
    public static func matches(_ raw: String) -> Bool {
        if let bytes = HostBytes.read(raw) { return isPublic(bytes: bytes) }
        var host = raw.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard labels.count >= 2, host.utf8.count <= 253,
              labels.allSatisfy({ $0.range(of: #"^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\z"#, options: .regularExpression) != nil }),
              labels.last!.range(of: #"^([a-z]{2,}|xn--[a-z0-9-]+)\z"#, options: .regularExpression) != nil else { return false }
        return !(0..<labels.count).contains { privateEnds.contains(labels[$0...].joined(separator: ".")) }
    }
}
