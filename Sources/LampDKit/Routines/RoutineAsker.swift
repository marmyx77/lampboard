import Foundation
import LampBoardCore

/// Who asks `lampd` for something that is the person's: the person, or an agent, and
/// the role whose run it is. Read from the process and the processes above it, never
/// from its words or its variables alone, and closed: what cannot be shown to be the
/// person is not the person (D307). Where lane 2's `Caller` is, it is that (docs:
/// integration).
public enum RoutineAsker: Equatable, Sendable {
    case person
    case role(project: String, role: String)
    case agent

    /// The variables an agent's program gives what it starts: one set is enough to say
    /// it is an agent; none set proves nothing.
    static let variables = ["CLAUDECODE", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_ENTRYPOINT", "LAMPBOARD_RUN_MARK", "CODEX_SANDBOX", "OPENCODE"]
    /// An agent's program anywhere above: a session it started is its own.
    static let programs: Set<String> = ["claude", "codex", "opencode", "agy", "gemini", "aider", "goose", "cursor-agent", "amp", "crush", "qwen"]
    /// Where the person comes in: a login over the network, or at the console. A terminal
    /// window is not: an agent can open one and run in it at once; nor are tmux and zellij,
    /// whose server is anybody's who started it.
    static let doors: Set<String> = ["sshd", "sshd-session", "tailscaled", "login"]

    /// One process above, as `/proc` shows it.
    public struct Link: Equatable, Sendable {
        public static func == (a: Link, b: Link) -> Bool {
            (a.pid, a.name, a.namespace, a.cgroup, a.systemProgram) == (b.pid, b.name, b.namespace, b.cgroup, b.systemProgram) && a.uid == b.uid && a.from?.client == b.from?.client && a.from?.server == b.from?.server
        }
        public var pid: Int32
        public var name: String
        /// The user namespace it is in; nil when it cannot be read.
        public var namespace: String?
        public var cgroup: String
        /// Its program is a file of the system's, owned by root and written by nobody else,
        /// and it is called as that file is: a link named sshd to another program is none.
        public var systemProgram: Bool
        /// Who it runs as; nil when it cannot be read.
        public var uid: UInt32?
        /// Where its login came from and where it came to (`SSH_CONNECTION`'s first and
        /// third words), for the shell a network login started; nil when it says none.
        public var from: (client: String, server: String)?
        public init(pid: Int32, name: String, namespace: String?, cgroup: String, systemProgram: Bool, uid: UInt32? = 0, from: (client: String, server: String)? = nil) {
            (self.pid, self.name, self.namespace, self.cgroup, self.systemProgram, self.uid, self.from) = (pid, name, namespace, cgroup, systemProgram, uid, from)
        }
    }

    /// - Parameters:
    ///   - me: this process.
    ///   - above: the processes above it, nearest first, to the first it could not read or to the start.
    ///   - own: this machine's own addresses: a login from one of them is from here.
    public static func of(environment: [String: String], me: Link, above: [Link], own: Set<String> = [], team: (String) -> TaskRecord.TeamRef?) -> RoutineAsker {
        if let id = task(cgroup: me.cgroup) { return team(id).map { .role(project: $0.project, role: $0.role) } ?? .agent }
        return why(environment: environment, me: me, above: above, own: own) == nil ? .person : .agent
    }

    /// Why it is not the person, or nil when it is.
    public static func why(environment: [String: String], me: Link, above: [Link], own: Set<String> = []) -> String? {
        if let name = variables.first(where: { !(environment[$0] ?? "").isEmpty }) { return "\(name) is set" }
        if let program = above.first(where: { programs.contains($0.name) }) { return "\(program.name) is above it" }
        // The system's own program, running as root: one the account started itself is no door.
        guard let at = above.firstIndex(where: { doors.contains($0.name) && $0.systemProgram && $0.uid == 0 }) else { return "no login of the person's is above it" }
        let door = above[at]
        if door.name != "login" {
            // What the login says of itself, nearest the door: the shell it started.
            guard let from = ([me] + above[..<at]).reversed().lazy.compactMap(\.from).first else { return "its login does not say where it came from" }
            if from.client == from.server || own.contains(from.client) || from.client.hasPrefix("127.") || from.client == "::1" || from.client.hasPrefix("::ffff:127.") { return "it logged in from this machine" }
        }
        // A namespace of its own, or one it cannot show: the person's own login is in theirs.
        let theirs = above[...at].compactMap(\.namespace)
        guard let mine = me.namespace, !theirs.isEmpty, theirs.allSatisfy({ $0 == mine }) else { return "it is in a user namespace of its own" }
        if me.cgroup.trimmingCharacters(in: .whitespacesAndNewlines) == "0::/", door.cgroup.trimmingCharacters(in: .whitespacesAndNewlines) != "0::/" { return "it is in a cgroup namespace of its own" }
        return nil
    }

    /// The task of the executor whose run this process is in.
    public static func task(cgroup: String) -> String? {
        cgroup.split(whereSeparator: { $0 == "/" || $0 == "\n" }).first { $0.hasPrefix(TaskExecutor.unitPrefix) && $0.hasSuffix(".service") }
            .map { String($0.dropFirst(TaskExecutor.unitPrefix.count).dropLast(".service".count)) }
    }
    public static func currentTask() -> String? { task(cgroup: (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8)) ?? "") }

    public static func current(paths: LampDPaths) -> RoutineAsker {
        let tree = ProcessTree()
        let me = tree.link(ProcessInfo.processInfo.processIdentifier)
        return of(environment: ProcessInfo.processInfo.environment, me: me ?? Link(pid: 0, name: "", namespace: nil, cgroup: "", systemProgram: false, uid: nil), above: tree.above(me?.pid ?? 0),
                  own: ProcessTree.addresses(), team: { id in TaskLedger(paths: paths).snapshot().tasks[id]?.team })
    }

    var name: String {
        switch self {
        case .person: return "you"
        case .role(let project, let role): return "\(project)/\(role)"
        case .agent: return "an agent"
        }
    }

    var isPerson: Bool { self == .person }

    /// What only the person does, however it is written on the line (D226, D300, D307).
    /// `routine tick` is not: with the clock off it does nothing, and on it does what the clock does.
    static let persons: [String: Set<String>] = [
        "routine": ["new", "schedule", "reschedule", "on", "resume", "restore", "run", "clock", "hook", "rehook", "rotate", "test", "send-test", "live", "duplicate", "accept", "decline", "bring-back", "resume-all"],
        "interview": ["open", "dismiss", "start", "answer", "skip", "say", "choose", "change", "no", "later"], "grant": ["set", "revoke"], "task": ["say"], "folder": ["set", "remove"], "skill": ["add", "update", "reset", "remove", "rename", "fork", "edit", "new", "assign"],
    ]

    public func refusal(_ arguments: [String]) -> String? {
        guard !isPerson, arguments.count > 1 else { return nil }
        let verb = arguments[1], isSet = arguments.contains { $0.hasPrefix("--set") }, imports = arguments.contains { $0.hasPrefix("--import") }
        guard Self.persons[arguments[0]]?.contains(verb) == true || (isSet && ["team inputs", "routine timer"].contains("\(arguments[0]) \(verb)")) || (arguments[0] == "skill" && verb == "scan" && imports) else { return nil }
        return "only the person does this: \(arguments[0]) \(verb). Run it in a terminal of yours, or answer it in the Inbox"
    }
}

/// `/proc` read for `RoutineAsker`: a process's name, namespace, cgroup, program and
/// the login it came from. What cannot be read is said by a nil, never guessed.
public struct ProcessTree {
    var read: (String) -> Data?
    var readLink: (String) -> String?
    /// The owner and mode of a file, following a link: the program it runs.
    var owner: (String) -> (uid: UInt32, mode: UInt16)?

    public init(read: @escaping (String) -> Data? = { FileManager.default.contents(atPath: $0) },
                readLink: @escaping (String) -> String? = { try? FileManager.default.destinationOfSymbolicLink(atPath: $0) },
                owner: @escaping (String) -> (uid: UInt32, mode: UInt16)? = { path in
                    var info = stat()
                    return stat(path, &info) == 0 ? (info.st_uid, UInt16(info.st_mode & 0o7777)) : nil
                }) {
        (self.read, self.readLink, self.owner) = (read, readLink, owner)
    }

    func text(_ path: String) -> String? { read(path).map { String(decoding: $0, as: UTF8.self) } }

    public func link(_ pid: Int32) -> RoutineAsker.Link? {
        guard let stat = text("/proc/\(pid)/stat"), let from = stat.firstIndex(of: "("), let to = stat.lastIndex(of: ")") else { return nil }
        let exe = readLink("/proc/\(pid)/exe"), name = String(stat[stat.index(after: from)..<to])
        // Called as its file is: the kernel's name is the file's, cut at fifteen letters.
        let called = exe.map { String(($0 as NSString).lastPathComponent.prefix(15)) == name } ?? false
        let system = called && (exe.flatMap(owner).map { $0.uid == 0 && $0.mode & 0o022 == 0 } ?? false)
        let uid = text("/proc/\(pid)/status")?.split(separator: "\n").first { $0.hasPrefix("Uid:") }?.split(whereSeparator: \.isWhitespace).dropFirst().first.flatMap { UInt32($0) }
        let login = read("/proc/\(pid)/environ").flatMap { data in
            data.split(separator: 0).lazy.map { String(decoding: $0, as: UTF8.self) }.first { $0.hasPrefix("SSH_CONNECTION=") }
        }.flatMap { line -> (client: String, server: String)? in
            let words = line.dropFirst("SSH_CONNECTION=".count).split(separator: " ").map(String.init)
            return words.count == 4 ? (words[0], words[2]) : nil
        }
        return RoutineAsker.Link(pid: pid, name: name, namespace: readLink("/proc/\(pid)/ns/user"), cgroup: text("/proc/\(pid)/cgroup") ?? "",
                                 systemProgram: system, uid: uid, from: login)
    }

    func parent(_ pid: Int32) -> Int32? {
        guard let stat = text("/proc/\(pid)/stat"), let close = stat.lastIndex(of: ")") else { return nil }
        return stat[stat.index(after: close)...].split(separator: " ").dropFirst().first.flatMap { Int32($0) }
    }

    /// This machine's own addresses, as a login would name them.
    public static func addresses() -> Set<String> {
        var out: Set<String> = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return out }
        defer { freeifaddrs(list) }
        for item in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let address = item.pointee.ifa_addr else { continue }
            let family = Int32(address.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let size = socklen_t(family == AF_INET ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size)
            if getnameinfo(address, size, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                out.insert(String(String(cString: host).split(separator: "%").first ?? ""))
            }
        }
        return out
    }

    /// Nearest first, to pid 1 or to the first that cannot be read.
    public func above(_ pid: Int32) -> [RoutineAsker.Link] {
        var out: [RoutineAsker.Link] = [], at = pid
        for _ in 0..<128 {
            guard let up = parent(at), up > 0, let one = link(up) else { break }
            out.append(one)
            if up == 1 { break }
            at = up
        }
        return out
    }
}
