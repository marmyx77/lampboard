import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The products of an item as they are now (`item product list --live`): asked when somebody
/// asks, written nowhere. A pull request by `gh`, a service by what answers at its own port.
public struct LiveProductReader {

    static let deadline: TimeInterval = 10
    let gh: String
    let details: (LiveProduct.PullRequest) -> LiveProduct.Details?
    let service: (Engine.Product) -> LiveProduct.Service??

    /// - Parameter hosts: the hosts of pull requests the person named, beside github.com.
    public init(gh: String = "gh", hosts: [String] = []) {
        self.gh = gh
        let known = Set(["github.com"] + hosts.map { $0.lowercased() })
        details = { known.contains($0.host) ? Self.details($0, gh: gh) : nil }
        service = { Self.service($0.url) }
    }

    init(details: @escaping (LiveProduct.PullRequest) -> LiveProduct.Details?, service: @escaping (Engine.Product) -> LiveProduct.Service??) {
        gh = ""
        self.details = details
        self.service = service
    }

    /// Each pull request is asked of once a look, whatever names it.
    public func read(_ rows: [Engine.Product]) -> [Engine.Product] {
        var known: [LiveProduct.PullRequest: LiveProduct.Details?] = [:]
        return rows.map { row in
            let refreshed = LiveProduct.refreshed(row) { reference in
                if let told = known[reference] { return told }
                let told = details(reference)
                known[reference] = .some(told)
                return told
            }
            return LiveProduct.reconciled(refreshed, service)
        }
    }

    private static func details(_ reference: LiveProduct.PullRequest, gh: String) -> LiveProduct.Details? {
        let words = [gh, "pr", "view", reference.url, "--json", "state,isDraft,baseRefName,headRefName,additions,deletions,changedFiles"]
        // A host's token goes to that host's pull request alone.
        let withheld: [String: String?] = reference.host == "github.com" ? ["GH_ENTERPRISE_TOKEN": nil, "GITHUB_ENTERPRISE_TOKEN": nil] : ["GH_TOKEN": nil, "GITHUB_TOKEN": nil]
        guard let out = try? Command.run("/usr/bin/env", words, deadline: deadline, capturingStandardError: false, environment: withheld), out.succeeded else { return nil }
        return LiveProduct.Details(gh: Data(out.output.utf8))
    }

    /// Only this machine's own ports: what is elsewhere is not looked at, and stays as it is kept.
    static func service(_ url: String?) -> LiveProduct.Service?? {
        guard let target = target(url), let port = target.port else { return nil }
        guard let status = answer(port: port, path: target.path) else { return .some(nil) }
        return LiveProduct.Service(isRunning: true, isHealthy: (200..<500).contains(status))
    }

    /// Where a HEAD goes: a port of this machine in clear, and the address's own path and query as
    /// they were written; nil for one with a character no request line may carry, written or
    /// percent-encoded, and for https, which is not asked in clear (verifier three on A-W07).
    static func target(_ url: String?) -> (port: UInt16?, path: String)? {
        guard let url, !url.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F }), let parts = URLComponents(string: url),
              parts.scheme?.lowercased() == "http", let host = parts.host, ["127.0.0.1", "localhost", "[::1]", "::1"].contains(host), parts.user == nil else { return nil }
        let path = (parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath) + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
        guard path.hasPrefix("/"), let plain = path.removingPercentEncoding, !plain.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F }) else { return nil }
        return (UInt16(exactly: parts.port ?? 80), path)
    }

    /// The status of a HEAD on a port of this machine; 0 when something is there and says no HTTP.
    private static func answer(port: UInt16, path: String) -> Int? {
        let fd = socket(AF_INET, socketType, 0)
        guard fd >= 0 else { return 0 }
        defer { close(fd) }
        var limit = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard connected == 0 else { return nil }
        let request = Array("HEAD \(path) HTTP/1.0\r\nHost: localhost\r\nConnection: close\r\n\r\n".utf8)
        guard request.withUnsafeBytes({ send(fd, $0.baseAddress, request.count, 0) }) == request.count else { return 0 }
        var buffer = [UInt8](repeating: 0, count: 256)
        let count = buffer.withUnsafeMutableBytes { recv(fd, $0.baseAddress, 256, 0) }
        guard count > 0 else { return 0 }
        let words = String(decoding: buffer.prefix(count), as: UTF8.self).split(separator: " ")
        return words.count > 1 && words[0].hasPrefix("HTTP/") ? Int(words[1]) ?? 0 : 0
    }

    private static var socketType: Int32 {
        #if canImport(Glibc)
        return Int32(SOCK_STREAM.rawValue)
        #else
        return SOCK_STREAM
        #endif
    }
}
