import Foundation
import LampBoardCore

/// Where the person came in (D267): a login over the network, by the system's own ssh server.
/// Until the phone signs what it asks, a device's word on the command line (`--device`) is
/// taken only through it: the phone speaks over ssh from another machine.
///
/// A fence, not a wall: an agent with the person's ssh key can log in to this machine's own
/// address on the network and come through the same door. The wall is the phone's signature.
extension Caller {

    /// One process above, as `/proc` shows it.
    public struct Hop: Equatable, Sendable {
        public var name: String
        /// Its program is the system's: owned by root, written by nobody else.
        public var systemProgram: Bool
        /// `SSH_CONNECTION`'s client and server, for a shell a login started.
        public var client: String?
        public var server: String?

        public init(name: String, systemProgram: Bool = false, client: String? = nil, server: String? = nil) {
            (self.name, self.systemProgram, self.client, self.server) = (name, systemProgram, client, server)
        }
    }

    public enum Door: Equatable, Sendable {
        /// A login from that address.
        case login(from: String)
        /// No door, and why.
        case none(String)

        public var isOpen: Bool { if case .login = self { return true } else { return false } }
    }

    /// The servers whose login is a door: OpenSSH's, and Tailscale SSH's (its daemon starts the
    /// person's shell, through `login` where there is one).
    static let logins: Set<String> = ["sshd", "sshd-session", "tailscaled", "login"]

    /// - Parameters:
    ///   - me: this process; `above`: those above it, nearest first.
    public static func door(me: Hop, above: [Hop]) -> Door {
        guard let at = above.firstIndex(where: { logins.contains($0.name) && $0.systemProgram }) else {
            return .none("no login of the system's ssh server is above it")
        }
        let below = at > 0 ? above[at - 1] : me
        guard let client = below.client, let server = below.server else { return .none("its login does not say where it came from") }
        if client == server || isLoopback(client) { return .none("it logged in from this machine") }
        return .login(from: client)
    }

    static func isLoopback(_ address: String) -> Bool {
        address.hasPrefix("127.") || address == "::1" || address.hasPrefix("::ffff:127.") || address == "localhost"
    }

    /// This process's door.
    public static func currentDoor(read: (String) -> Data? = { FileManager.default.contents(atPath: $0) },
                                   owner: (String) -> (uid: UInt32, mode: UInt16)? = Caller.owner) -> Door {
        let pid = ProcessInfo.processInfo.processIdentifier
        guard let me = hop(pid, read: read, owner: owner) else { return .none("/proc cannot be read") }
        var above: [Hop] = [], current = pid
        for _ in 0..<64 {
            guard let parent = parent(of: current, read: read), parent > 1, let one = hop(parent, read: read, owner: owner) else { break }
            above.append(one)
            current = parent
        }
        return door(me: me, above: above)
    }

    static func hop(_ pid: Int32, read: (String) -> Data?, owner: (String) -> (uid: UInt32, mode: UInt16)?) -> Hop? {
        guard let stat = read("/proc/\(pid)/stat").map({ String(decoding: $0, as: UTF8.self) }),
              let from = stat.firstIndex(of: "("), let to = stat.lastIndex(of: ")") else { return nil }
        let exe = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/\(pid)/exe")
        let system = exe.flatMap(owner).map { $0.uid == 0 && $0.mode & 0o022 == 0 } ?? false
        let login = read("/proc/\(pid)/environ").flatMap { data in
            data.split(separator: 0).lazy.map { String(decoding: $0, as: UTF8.self) }.first { $0.hasPrefix("SSH_CONNECTION=") }
        }.map { $0.dropFirst("SSH_CONNECTION=".count).split(separator: " ").map(String.init) }
        return Hop(name: String(stat[stat.index(after: from)..<to]), systemProgram: system,
                   client: login?.count == 4 ? login?[0] : nil, server: login?.count == 4 ? login?[2] : nil)
    }

    static func parent(of pid: Int32, read: (String) -> Data?) -> Int32? {
        guard let stat = read("/proc/\(pid)/stat").map({ String(decoding: $0, as: UTF8.self) }), let close = stat.lastIndex(of: ")") else { return nil }
        return stat[stat.index(after: close)...].split(separator: " ").dropFirst().first.flatMap { Int32($0) }
    }

    public static func owner(_ path: String) -> (uid: UInt32, mode: UInt16)? {
        var info = stat()
        return stat(path, &info) == 0 ? (info.st_uid, UInt16(info.st_mode & 0o7777)) : nil
    }
}
