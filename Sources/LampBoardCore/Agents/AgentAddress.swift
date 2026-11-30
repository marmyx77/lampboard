// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/remote-http-endpoint-guard.ts and
// server/src/adapters/http/remote-fetch.ts at dadbc495
// (`isPrivateOrReservedIp`, `isAlwaysDeniedLinkLocalIp`, `normalizeIpAddress`,
// `httpAdapterPrivateEndpointAllowlist`, `resolveApprovedRemoteHttpAddresses`).
// MIT, Copyright (c) 2025 Paperclip AI. Changed: addresses read as bytes and not as
// text, so that a spelling of one is no way around; a user in the address refused;
// one address is dialled, of those approved. See Ported/PAPERCLIP.md.
import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// Where an agent may be asked over the network (E-P2, D265): public addresses, and
/// the private ones the person named, by their whole origin. Never a link-local one:
/// that is where a machine's own cloud keeps its credentials.
public enum AgentAddress {

    public enum Refusal: String, Error, Sendable {
        case missing = "the address is missing"
        case invalid = "the address is no http or https address"
        case privateNetwork = "the address is on a private or reserved network, and its origin is not among those allowed"
        case unresolved = "the address's name could not be resolved"
    }

    /// An address read: what is asked, by what name, at which port.
    public struct Endpoint: Equatable, Sendable {
        public var scheme: String
        public var host: String
        public var port: Int
        public var path: String
        public var isIPv6: Bool

        var isDefaultPort: Bool { port == (scheme == "https" ? 443 : 80) }
        var authority: String { (isIPv6 ? "[\(host)]" : host) + (isDefaultPort ? "" : ":\(port)") }
        public var origin: String { "\(scheme)://\(authority)" }
        public var url: String { origin + path }
    }

    // theirs: server/src/services/remote-http-endpoint-guard.ts#parseRemoteHttpEndpoint at dadbc495
    public static func endpoint(_ text: String?) -> Result<Endpoint, Refusal> {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return .failure(.missing) }
        // What two readers of an address may read two ways is not read at all.
        guard text.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 0x20 && $0.value != 0x7F && !"\\\"<>^`{|}".unicodeScalars.contains($0) }),
              let parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              parts.user == nil, parts.password == nil, let raw = parts.host?.lowercased(), !raw.isEmpty, !raw.contains("%"),
              parts.port.map({ (1...65535).contains($0) }) ?? true else { return .failure(.invalid) }
        let host = raw.hasPrefix("[") && raw.hasSuffix("]") ? String(raw.dropFirst().dropLast()) : raw
        let six = host.contains(":")
        // As it is written, before anything is decoded of it.
        let written = text.components(separatedBy: "://").dropFirst().joined().prefix { !"/?#".contains($0) }
        guard !written.contains("%"), written.hasPrefix("[") == six else { return .failure(.invalid) }
        guard six ? isIPv6(host) : host.range(of: "^[a-z0-9._-]+$", options: .regularExpression) != nil else { return .failure(.invalid) }
        let path = (parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath) + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
        return .success(Endpoint(scheme: scheme, host: host, port: parts.port ?? (scheme == "https" ? 443 : 80), path: path, isIPv6: six))
    }

    // theirs: server/src/adapters/http/remote-fetch.ts#httpAdapterPrivateEndpointAllowlist at dadbc495
    /// Exact http and https origins, as the person writes them; what is not one is left out.
    public static func origins(_ given: [String]) -> Set<String> {
        Set(given.compactMap { text in
            guard case .success(let e) = endpoint(text), e.path == "/" , !text.contains("?"), !text.contains("#") else { return nil }
            return e.origin
        })
    }

    // theirs: server/src/services/remote-http-endpoint-guard.ts#resolveApprovedRemoteHttpAddresses at dadbc495
    /// The addresses that may be dialled, as the name resolved once: none of them may
    /// be one it must not reach, or none is dialled.
    public static func approved(_ endpoint: Endpoint, allowed: Set<String>, resolve: (String) -> [String]) -> Result<[String], Refusal> {
        let open = allowed.contains(endpoint.origin)
        if !open, endpoint.host == "localhost" || endpoint.host.hasSuffix(".localhost") { return .failure(.privateNetwork) }
        let addresses = bytes(endpoint.host) != nil ? [endpoint.host] : resolve(endpoint.host)
        guard !addresses.isEmpty else { return .failure(.unresolved) }
        for address in addresses where isLinkLocal(address) || (!open && isPrivate(address)) { return .failure(.privateNetwork) }
        return .success(addresses)
    }

    /// A name, and no address: it is resolved.
    public static func isName(_ host: String) -> Bool { bytes(host) == nil }

    /// The same address, however each is written.
    public static func same(_ a: String, _ b: String) -> Bool {
        guard let a = bytes(a), let b = bytes(b) else { return false }
        return a == b
    }

    // MARK: addresses

    // theirs: server/src/services/remote-http-endpoint-guard.ts#normalizeIpAddress at dadbc495
    /// Four bytes or sixteen; an IPv4 address written as an IPv6 one is its four.
    static func bytes(_ address: String) -> [UInt8]? {
        let text = address.split(separator: "%", maxSplits: 1).first.map(String.init) ?? ""
        var four = in_addr()
        if inet_pton(AF_INET, text, &four) == 1 { return withUnsafeBytes(of: &four) { Array($0) } }
        var six = in6_addr()
        guard inet_pton(AF_INET6, text, &six) == 1 else { return nil }
        let all = withUnsafeBytes(of: &six) { Array($0) }
        return all.prefix(10).allSatisfy({ $0 == 0 }) && all[10] == 0xFF && all[11] == 0xFF ? Array(all.suffix(4)) : all
    }

    private static func isIPv6(_ text: String) -> Bool {
        var six = in6_addr()
        return inet_pton(AF_INET6, text, &six) == 1
    }

    /// Where clouds that use no link-local address keep a machine's credentials.
    static let metadata = ["fd00:ec2::254", "100.100." + "100.200", "192.0.0.192"].compactMap(bytes)

    // theirs: server/src/services/remote-http-endpoint-guard.ts#isAlwaysDeniedLinkLocalIp at dadbc495
    static func isLinkLocal(_ address: String) -> Bool {
        guard let b = bytes(address) else { return true }
        if metadata.contains(b) { return true }
        return b.count == 4 ? b[0] == 169 && b[1] == 254 : b[0] == 0xFE && b[1] & 0xC0 == 0x80
    }

    // theirs: server/src/services/remote-http-endpoint-guard.ts#isPrivateOrReservedIp at dadbc495
    /// Private, reserved, or no address at all.
    static func isPrivate(_ address: String) -> Bool {
        guard let b = bytes(address) else { return true }
        if b.count == 4 { return isPrivate4(b[0], b[1], b[2]) }
        if b.prefix(15).allSatisfy({ $0 == 0 }) { return true }
        // An IPv4 address kept inside: compatible, translated, 6to4.
        if b.prefix(12).allSatisfy({ $0 == 0 }) || b.starts(with: [0x00, 0x64, 0xFF, 0x9B]) || (b[0] == 0x20 && b[1] == 0x02) { return true }
        if b[0] & 0xFE == 0xFC || b[0] == 0xFF || (b[0] == 0xFE && b[1] & 0xC0 == 0x80) || (b[0] == 0xFE && b[1] & 0xC0 == 0xC0) { return true }
        if b[0] == 0x01, b[1] == 0x00 { return true }
        // 2001::/23 and 2001:db8::/32.
        return b[0] == 0x20 && b[1] == 0x01 && (b[2] < 0x02 || (b[2] == 0x0D && b[3] == 0xB8))
    }

    // theirs: server/src/services/remote-http-endpoint-guard.ts#isPrivateOrReservedIpv4 at dadbc495
    private static func isPrivate4(_ a: UInt8, _ b: UInt8, _ c: UInt8) -> Bool {
        switch a {
        case 0, 10, 127: return true
        case 100: return (64...127).contains(b)
        case 169: return b == 254
        case 172: return (16...31).contains(b)
        case 192: return b == 168 || (b == 0 && (c == 0 || c == 2)) || (b == 88 && c == 99)
        case 198: return b == 18 || b == 19 || (b == 51 && c == 100)
        case 203: return b == 0 && c == 113
        default: return a >= 224
        }
    }
}
