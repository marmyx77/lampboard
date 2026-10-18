import Foundation
import LampBoardNodeLink

/// A machine the person added in Settings: where to reach it over ssh, and the
/// host key they confirmed the first time (TOFU, made explicit). Saved on the
/// device. The key decides who the machine is, never the address.
struct Machine: Identifiable, Codable, Sendable, Equatable {
    var id: UUID = UUID()
    var name: String
    var host: String
    var port: Int = 22
    var user: String
    /// The pinned host key, `<algorithm> <base64>`; `nil` until confirmed.
    var hostKey: String?
    /// Its address over the tailnet, when it has one besides `host`: OpenSSH on
    /// 2222 there, since the tailnet's 22 is Tailscale SSH (§2.4). `nil` for a
    /// machine saved before there were two.
    var tailnetHost: String?
    var tailnetPort: Int?
    /// A Mac paired from its QR code (W5, §2.4): its own ssh server inside
    /// LampBoard, on the port the code gave, as `MacBridge.user`. `nil` for a
    /// machine added by address (a node, or a machine saved before W5).
    var kind: Kind?
    /// A Mac's other addresses from its QR code (LAN, tailnet), on the same port.
    var extraHosts: [String]?
    /// The id the Mac gave this device when it said yes: what Forget names there.
    var device: String?

    enum Kind: String, Codable, Sendable, Equatable {
        case mac
    }

    var isMac: Bool { kind == .mac }

    /// The address as added: at home, usually.
    var endpoint: NodeEndpoint { NodeEndpoint(host: host, port: port, user: user) }

    /// The first eight characters of the host key's fingerprint, as a Mac's
    /// Bonjour TXT record carries them (`fp=`): enough to know which found Mac
    /// this is, never enough to trust it.
    var shortFingerprint: String? {
        fingerprint.map { String($0.dropFirst("SHA256:".count).prefix(8)) }
    }

    /// Every address it answers on, as saved; `MachineAddressing.order` picks
    /// which comes first. The same host key on each: the key decides who answers.
    var endpoints: [NodeEndpoint] {
        var all = [endpoint]
        for other in extraHosts ?? [] where !other.isEmpty {
            let more = NodeEndpoint(host: other, port: port, user: user)
            if !all.contains(more) { all.append(more) }
        }
        if let tailnetHost, !tailnetHost.isEmpty {
            let other = NodeEndpoint(host: tailnetHost, port: tailnetPort ?? MachineAddressing.tailnetPort, user: user)
            if other != endpoint { all.append(other) }
        }
        return all
    }

    /// ``dev@build.tail1234.ts.net:2222``, or `nil` when it has no tailnet address.
    var tailnetAddress: String? {
        guard let tailnetHost, !tailnetHost.isEmpty else { return nil }
        return "\(user)@\(tailnetHost):\(tailnetPort ?? MachineAddressing.tailnetPort)"
    }

    /// An address the read key's limits do not hold on (Tailscale SSH), if one is saved.
    var tailscaleSSHAddress: NodeEndpoint? {
        endpoints.first { MachineAddressing.isTailscaleSSH(host: $0.host, port: $0.port) }
    }

    /// `SHA256:…`, as `ssh-keygen -l` prints it.
    var fingerprint: String? { hostKey.flatMap { try? NodeHostKey(openSSH: $0) }?.fingerprint }

    /// What is wrong with the entry, in words, or an empty list.
    static func problems(name: String, host: String, port: String, user: String) -> [String] {
        var problems = addressProblems(host: host, port: port)
        let user = user.trimmingCharacters(in: .whitespaces)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        if user.isEmpty {
            problems.append("The user is empty.")
        } else if user.unicodeScalars.contains(where: { !allowed.contains($0) }) || user.hasPrefix("-") {
            problems.append("The user has letters, digits, dots, dashes and underscores only.")
        }
        if name.trimmingCharacters(in: .whitespaces).count > 40 {
            problems.append("The name is at most 40 characters.")
        }
        return problems
    }

    /// What is wrong with a host and a port, in words.
    static func addressProblems(host: String, port: String, what: String = "The host") -> [String] {
        var problems: [String] = []
        let host = host.trimmingCharacters(in: .whitespaces)
        if host.isEmpty {
            problems.append("\(what) is empty.")
        } else if host.contains(where: { $0.isWhitespace || $0 == "/" || $0 == "@" }) || host.hasPrefix("-") {
            problems.append("\(what) is a name or an address, without spaces, slashes or @.")
        }
        if let number = Int(port.trimmingCharacters(in: .whitespaces)) {
            if !(1...65_535).contains(number) { problems.append("The port is a number from 1 to 65535.") }
        } else {
            problems.append("The port is a number from 1 to 65535.")
        }
        return problems
    }

    /// The tailnet address is optional: problems only when a host is given.
    static func tailnetProblems(host: String, port: String) -> [String] {
        host.trimmingCharacters(in: .whitespaces).isEmpty ? [] : addressProblems(host: host, port: port, what: "The tailnet host")
    }

    /// The same machine at other addresses, if they have no problem; an empty
    /// tailnet host removes the tailnet address.
    func withAddresses(host: String, port: String, tailnetHost: String, tailnetPort: String) -> Machine? {
        guard Self.addressProblems(host: host, port: port).isEmpty,
              Self.tailnetProblems(host: tailnetHost, port: tailnetPort).isEmpty,
              let number = Int(port.trimmingCharacters(in: .whitespaces)) else { return nil }
        var changed = self
        changed.host = host.trimmingCharacters(in: .whitespaces)
        changed.port = number
        let other = tailnetHost.trimmingCharacters(in: .whitespaces)
        changed.tailnetHost = other.isEmpty ? nil : other
        changed.tailnetPort = other.isEmpty ? nil : Int(tailnetPort.trimmingCharacters(in: .whitespaces))
        return changed
    }

    /// The entry, if it has no problem; the name defaults to the host.
    static func make(name: String, host: String, port: String, user: String) -> Machine? {
        guard problems(name: name, host: host, port: port, user: user).isEmpty,
              let number = Int(port.trimmingCharacters(in: .whitespaces)) else { return nil }
        let trimmedHost = host.trimmingCharacters(in: .whitespaces)
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        return Machine(name: trimmedName.isEmpty ? trimmedHost : trimmedName, host: trimmedHost,
                       port: number, user: user.trimmingCharacters(in: .whitespaces))
    }

    var address: String {
        if isMac { return "\(host):\(port)" }
        return port == 22 ? "\(user)@\(host)" : "\(user)@\(host):\(port)"
    }
}
