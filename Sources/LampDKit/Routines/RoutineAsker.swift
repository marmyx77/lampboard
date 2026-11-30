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
    /// Where the person comes in: their terminal, or a login over the network. tmux and
    /// zellij are not: a server of theirs is anybody's who started it.
    static let doors: Set<String> = ["sshd", "sshd-session", "login", "gnome-terminal-", "gnome-terminal-server", "kitty", "wezterm-gui", "alacritty", "ghostty", "konsole", "xterm",
                                     "foot", "code", "Terminal", "iTerm2"]

    /// One process above, as `/proc` shows it.
    public struct Link: Equatable, Sendable {
        public static func == (a: Link, b: Link) -> Bool {
            (a.pid, a.name, a.namespace, a.cgroup, a.systemProgram) == (b.pid, b.name, b.namespace, b.cgroup, b.systemProgram) && a.from?.client == b.from?.client && a.from?.server == b.from?.server
        }
        public var pid: Int32
        public var name: String
        /// The user namespace it is in; nil when it cannot be read.
        public var namespace: String?
        public var cgroup: String
        /// Its program is a file of the system's: owned by root, written by nobody else.
        public var systemProgram: Bool
        /// Where its login came from and where it came to (`SSH_CONNECTION`'s first and
        /// third words), for the shell a network login started; nil when it says none.
        public var from: (client: String, server: String)?
        public init(pid: Int32, name: String, namespace: String?, cgroup: String, systemProgram: Bool, from: (client: String, server: String)? = nil) {
            (self.pid, self.name, self.namespace, self.cgroup, self.systemProgram, self.from) = (pid, name, namespace, cgroup, systemProgram, from)
        }
    }

    /// - Parameters:
    ///   - me: this process.
    ///   - above: the processes above it, nearest first, to the first it could not read or to the start.
    public static func of(environment: [String: String], me: Link, above: [Link], team: (String) -> TaskRecord.TeamRef?) -> RoutineAsker {
        if let id = task(cgroup: me.cgroup) { return team(id).map { .role(project: $0.project, role: $0.role) } ?? .agent }
        return why(environment: environment, me: me, above: above) == nil ? .person : .agent
    }

    /// Why it is not the person, or nil when it is.
    public static func why(environment: [String: String], me: Link, above: [Link]) -> String? {
        if let name = variables.first(where: { !(environment[$0] ?? "").isEmpty }) { return "\(name) is set" }
        if let program = above.first(where: { programs.contains($0.name) }) { return "\(program.name) is above it" }
        guard let at = above.firstIndex(where: { doors.contains($0.name) && $0.systemProgram }) else { return "no terminal or login of the person's is above it" }
        let door = above[at], below = at > 0 ? above[at - 1] : me
        if door.name.hasPrefix("sshd") {
            guard let from = below.from else { return "its login does not say where it came from" }
            if from.client == from.server || from.client.hasPrefix("127.") || from.client == "::1" || from.client.hasPrefix("::ffff:127.") { return "it logged in from this machine" }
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
        return of(environment: ProcessInfo.processInfo.environment, me: me ?? Link(pid: 0, name: "", namespace: nil, cgroup: "", systemProgram: false), above: tree.above(me?.pid ?? 0),
                  team: { id in TaskLedger(paths: paths).snapshot().tasks[id]?.team })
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
        "interview": ["open", "dismiss", "start", "answer", "skip", "say", "choose", "change", "no", "later"], "grant": ["set", "revoke"], "task": ["say"], "skill": ["add", "update", "reset", "remove", "rename", "fork", "edit", "new", "assign"],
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
        let exe = readLink("/proc/\(pid)/exe")
        let system = exe.flatMap(owner).map { $0.uid == 0 && $0.mode & 0o022 == 0 } ?? false
        let login = read("/proc/\(pid)/environ").flatMap { data in
            data.split(separator: 0).lazy.map { String(decoding: $0, as: UTF8.self) }.first { $0.hasPrefix("SSH_CONNECTION=") }
        }.flatMap { line -> (client: String, server: String)? in
            let words = line.dropFirst("SSH_CONNECTION=".count).split(separator: " ").map(String.init)
            return words.count == 4 ? (words[0], words[2]) : nil
        }
        return RoutineAsker.Link(pid: pid, name: String(stat[stat.index(after: from)..<to]), namespace: readLink("/proc/\(pid)/ns/user"), cgroup: text("/proc/\(pid)/cgroup") ?? "",
                                 systemProgram: system, from: login)
    }

    func parent(_ pid: Int32) -> Int32? {
        guard let stat = text("/proc/\(pid)/stat"), let close = stat.lastIndex(of: ")") else { return nil }
        return stat[stat.index(after: close)...].split(separator: " ").dropFirst().first.flatMap { Int32($0) }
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
