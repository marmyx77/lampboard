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

    var endpoint: NodeEndpoint { NodeEndpoint(host: host, port: port, user: user) }

    /// `SHA256:…`, as `ssh-keygen -l` prints it.
    var fingerprint: String? { hostKey.flatMap { try? NodeHostKey(openSSH: $0) }?.fingerprint }

    /// What is wrong with the entry, in words, or an empty list.
    static func problems(name: String, host: String, port: String, user: String) -> [String] {
        var problems: [String] = []
        let host = host.trimmingCharacters(in: .whitespaces)
        if host.isEmpty {
            problems.append("The host is empty.")
        } else if host.contains(where: { $0.isWhitespace || $0 == "/" || $0 == "@" }) || host.hasPrefix("-") {
            problems.append("The host is a name or an address, without spaces, slashes or @.")
        }
        if let number = Int(port.trimmingCharacters(in: .whitespaces)) {
            if !(1...65_535).contains(number) { problems.append("The port is a number from 1 to 65535.") }
        } else {
            problems.append("The port is a number from 1 to 65535.")
        }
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

    /// The entry, if it has no problem; the name defaults to the host.
    static func make(name: String, host: String, port: String, user: String) -> Machine? {
        guard problems(name: name, host: host, port: port, user: user).isEmpty,
              let number = Int(port.trimmingCharacters(in: .whitespaces)) else { return nil }
        let trimmedHost = host.trimmingCharacters(in: .whitespaces)
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        return Machine(name: trimmedName.isEmpty ? trimmedHost : trimmedName, host: trimmedHost,
                       port: number, user: user.trimmingCharacters(in: .whitespaces))
    }

    var address: String { port == 22 ? "\(user)@\(host)" : "\(user)@\(host):\(port)" }
}
