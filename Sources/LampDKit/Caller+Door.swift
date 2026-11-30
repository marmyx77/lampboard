import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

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
        /// It runs as root, real and effective (`/proc/<pid>/status`): no unprivileged program can be.
        public var root: Bool
        /// The program it runs, by its path.
        public var exe: String?

        public init(name: String, systemProgram: Bool = false, client: String? = nil, server: String? = nil, root: Bool = false, exe: String? = nil) {
            (self.name, self.systemProgram, self.client, self.server, self.root, self.exe) = (name, systemProgram, client, server, root, exe)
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
    /// Their programs, by path: a link named sshd to another program of root's is none of them.
    static let loginPrograms: Set<String> = ["/usr/sbin/sshd", "/usr/sbin/sshd-session", "/usr/lib/openssh/sshd-session", "/usr/libexec/sshd-session",
                                        "/usr/libexec/openssh/sshd-session", "/usr/bin/login", "/bin/login", "/usr/sbin/tailscaled", "/usr/bin/tailscaled"]

    /// - Parameters:
    ///   - me: this process; `above`: those above it, nearest first.
    ///   - own: this machine's own addresses, every interface's: a login from one of them is from here.
    public static func door(me: Hop, above: [Hop], own: Set<String> = []) -> Door {
        // A login server that runs as root, as the system's program: its privileged half (verify3:
        // a link named sshd to root's python, run by the person's account, is none).
        guard let at = above.firstIndex(where: { isLogin($0) }) else {
            return .none("no login of the system's ssh server is above it")
        }
        // Where it came from is what the shell it started was told.
        guard let said = ([me] + above.prefix(at)).first(where: { $0.client != nil && $0.server != nil }), let client = said.client, let server = said.server else {
            return .none("its login does not say where it came from")
        }
        if client == server || isLoopback(client) || own.contains(client) { return .none("it logged in from this machine") }
        return .login(from: client)
    }

    /// Where a process's chain of parents ends: at the machine's first process or the user's
    /// manager (orphaned), and whether a login of the system's own is on the way.
    static func origin(of pid: Int32, read: @escaping (String) -> Data? = { FileManager.default.contents(atPath: $0) },
                       owner: (String) -> (uid: UInt32, mode: UInt16)? = Caller.owner) -> (orphaned: Bool, login: Bool, unknown: Bool) {
        let c = chain(of: pid, read: read, owner: owner)
        return (c.orphaned, c.login, c.unknown)
    }

    /// One reading of a process's parents, for every answer `Caller` gives, each hop pinned by when
    /// it started (verify3: two readings at two moments, a parent killed between them).
    struct Chain {
        var names: [String] = []
        var pinned: [(pid: Int32, start: String)] = []
        var orphaned = false, login = false, unknown = false

        /// Every hop still there with the start it had, and still this process's parent first: one
        /// that changed while it was read says nothing.
        func intact(parent: Int32 = getppid(), read: (String) -> Data? = { FileManager.default.contents(atPath: $0) }) -> Bool {
            if let first = pinned.first, first.pid != parent { return false }
            return pinned.allSatisfy { hop in Caller.started(hop.pid, read: read) == hop.start }
        }
    }

    /// A process's start, in clock ticks since boot: a pid used again is another process.
    static func started(_ pid: Int32, read: (String) -> Data?) -> String? {
        guard let stat = read("/proc/\(pid)/stat").map({ String(decoding: $0, as: UTF8.self) }), let close = stat.lastIndex(of: ")") else { return nil }
        let fields = stat[stat.index(after: close)...].split(separator: " ")
        return fields.count > 19 ? String(fields[19]) : nil
    }

    static func chain(of pid: Int32, read: @escaping (String) -> Data? = { FileManager.default.contents(atPath: $0) },
                      owner: (String) -> (uid: UInt32, mode: UInt16)? = Caller.owner) -> Chain {
        var out = Chain(), current = pid
        // A walk that runs out of hops, or meets one it cannot read, says nothing: unknown (verify3: seventy waiting shells).
        for _ in 0..<originLimit {
            guard let up = parent(of: current, read: read) else { out.unknown = true; return out }
            if up == 0 { return out }
            if up == 1 { out.orphaned = true; return out }
            guard let hop = hop(up, read: read, owner: owner), let start = started(up, read: read) else { out.unknown = true; return out }
            out.names.append(hop.name)
            out.pinned.append((up, start))
            if isLogin(hop) { out.login = true }
            if hop.name == "systemd" { out.orphaned = true; return out }
            current = up
        }
        out.unknown = true
        return out
    }

    static let originLimit = 512

    /// A login server of the system's: by its name, its path, root's, run as root.
    static func isLogin(_ hop: Hop, owner: (String) -> (uid: UInt32, mode: UInt16)? = Caller.owner) -> Bool {
        guard logins.contains(hop.name), hop.root else { return false }
        if let exe = hop.exe { return hop.systemProgram && loginPrograms.contains(exe) }
        // Root's program cannot be read by its link from an unprivileged process (verify3: OpenSSH 9.6):
        // a process that runs as root under that name, and the system's file by that name is root's.
        return loginPrograms.contains { path in
            (path as NSString).lastPathComponent == hop.name && owner(path).map { $0.uid == 0 && $0.mode & 0o022 == 0 } == true
        }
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
        return door(me: me, above: above, own: localAddresses())
    }

    /// Every address of this machine's interfaces, docker's and tailscale's included.
    public static func localAddresses() -> Set<String> {
        var out: Set<String> = [], list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return out }
        defer { freeifaddrs(list) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let one = cursor {
            if let address = one.pointee.ifa_addr {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                // A UInt8 on the Mac, a UInt16 on Linux.
                let family = Int32(address.pointee.sa_family)
                let size = family == AF_INET6 ? socklen_t(MemoryLayout<sockaddr_in6>.size) : socklen_t(MemoryLayout<sockaddr_in>.size)
                if family == AF_INET || family == AF_INET6,
                   getnameinfo(address, size, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let text = String(cString: host)
                    out.insert(String(text.split(separator: "%").first ?? Substring(text)))
                }
            }
            cursor = one.pointee.ifa_next
        }
        return out
    }

    static func hop(_ pid: Int32, read: (String) -> Data?, owner: (String) -> (uid: UInt32, mode: UInt16)?) -> Hop? {
        guard let stat = read("/proc/\(pid)/stat").map({ String(decoding: $0, as: UTF8.self) }),
              let from = stat.firstIndex(of: "("), let to = stat.lastIndex(of: ")") else { return nil }
        let exe = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/\(pid)/exe")
        let system = exe.flatMap(owner).map { $0.uid == 0 && $0.mode & 0o022 == 0 } ?? false
        let login = read("/proc/\(pid)/environ").flatMap { data in
            data.split(separator: 0).lazy.map { String(decoding: $0, as: UTF8.self) }.first { $0.hasPrefix("SSH_CONNECTION=") }
        }.map { $0.dropFirst("SSH_CONNECTION=".count).split(separator: " ").map(String.init) }
        // Uid: real, effective, saved, filesystem.
        let uids = read("/proc/\(pid)/status").map { String(decoding: $0, as: UTF8.self) }?
            .split(separator: "\n").first { $0.hasPrefix("Uid:") }?.split(whereSeparator: \.isWhitespace).dropFirst().map(String.init) ?? []
        return Hop(name: String(stat[stat.index(after: from)..<to]), systemProgram: system,
                   client: login?.count == 4 ? login?[0] : nil, server: login?.count == 4 ? login?[2] : nil,
                   root: uids.count >= 2 && uids[0] == "0" && uids[1] == "0", exe: exe)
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
