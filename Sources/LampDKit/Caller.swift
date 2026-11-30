import Foundation
import LampBoardCore

/// Who runs a command of `lampd`: the person's own hands, or an agent's (D232). Read
/// from what an agent cannot easily shed: the variables its program gives its
/// children, the unit the executor started it in, and the processes above it. Any
/// one of them is enough. It is a fence against an agent that does not set out to
/// break it: a program of the same account can always write the same files.
public enum Caller: Equatable, Sendable {
    case person
    case agent(String)

    /// The variables an agent's program gives what it starts.
    /// lampd's own words to a run count as much as its agent's: a person's shell has none of them.
    static let variables = ["CLAUDECODE", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_ENTRYPOINT", "LAMPBOARD_RUN_MARK", "LAMPBOARD_RUN_ID",
                            "LAMPBOARD_RUN_PROJECT", "LAMPBOARD_RUN_ROLE", "LAMPBOARD_RUN_TOKEN", "CODEX_SANDBOX", "OPENCODE"]
    static let programs: Set<String> = ["claude", "codex", "opencode", "agy"]
    /// Servers whose panes anybody of the account can type in.
    static let multiplexers: Set<String> = ["tmux", "screen", "SCREEN", "zellij", "abduco", "dtach"]

    /// - Parameters:
    ///   - cgroup: this process's cgroup, empty where there is none.
    ///   - ancestors: the names of the programs above it, nearest first.
    ///   - apart: it is in a user namespace of its own making (`isApart`).
    ///   - parentCgroup: the cgroup of the process above it, when it can be read.
    ///   - unreadable: there is a `/proc`, and what it says of this process could not be read.
    ///
    /// Fail closed (D267): what cannot be shown to be the person's own hands is an agent's. Not
    /// seen as a run is never the person.
    ///   - orphaned: its chain of parents ends at the machine's first process or the user's manager
    ///     (`setsid -f`, a server's child), so who started it cannot be read above it.
    ///   - login: a login of the system's own (root's sshd, login, tailscaled) is above it.
    public static func of(environment: [String: String], cgroup: String, ancestors: [String], apart: Bool = false,
                          parentCgroup: String? = nil, unreadable: Bool = false, orphaned: Bool = false, login: Bool = false, unknown: Bool = false) -> Caller {
        if let name = variables.first(where: { !(environment[$0] ?? "").isEmpty }) { return .agent("run from an agent's session: \(name) is set") }
        if cgroup.contains(TaskExecutor.unitPrefix) { return .agent("run inside a role's run") }
        if let program = ancestors.first(where: programs.contains) { return .agent("run by \(program)") }
        if let unit = foreignUnit(cgroup) { return .agent("run by \(unit), a unit of the user's manager") }
        // A pane of a terminal server is anybody's who can write to it: a run of the person's tmux
        // types there as well as they do (verify6, E-X3).
        if let server = ancestors.first(where: { name in multiplexers.contains { name == $0 || name.hasPrefix($0 + ":") } }) {
            return .agent("run in a pane of \(server): who typed in it cannot be told; the person's own words come from a login of theirs, the Inbox or the Mac")
        }
        if unknown { return .agent("its parents cannot all be read, or are too many to read: who started it cannot be told") }
        if orphaned, !login { return .agent("its parents reach the machine's or the user's manager with no login of the person's on the way: who started it cannot be told") }
        if apart { return .agent("run in a user namespace of its own") }
        if unreadable { return .agent("what /proc says of it cannot be read") }
        let root = "0::/"
        if cgroup.trimmingCharacters(in: .whitespacesAndNewlines) == root, let parentCgroup,
           parentCgroup.trimmingCharacters(in: .whitespacesAndNewlines) != root { return .agent("its cgroup is hidden from it, and not from the process above") }
        return .person
    }

    /// The unit of the user's manager it runs in, when that unit is a service, or a transient one
    /// `systemd-run` made (verify2, V/rg.sh: a run wrote evil.service and started it). lampd's own
    /// service is one too: what lampd does it does inside itself, never by its command line, and
    /// a unit by that name, or a drop-in of it, can be anybody's (verify2, V/rc.sh, rc2.sh). The
    /// person's terminals and logins are scopes of their own (`session-3.scope`, `vte-spawn-….scope`,
    /// `tmux-spawn-….scope`), never a service.
    static func foreignUnit(_ cgroup: String) -> String? {
        for line in cgroup.split(separator: "\n") {
            let parts = line.split(separator: "/").map(String.init)
            guard let manager = parts.firstIndex(where: { $0.hasPrefix("user@") && $0.hasSuffix(".service") }), let leaf = parts.last,
                  parts.count > manager + 1 else { continue }
            if leaf.hasSuffix(".service") || (leaf.hasPrefix("run-") && leaf.hasSuffix(".scope")) { return leaf }
        }
        return nil
    }

    /// This process's.
    public static func current(environment: [String: String] = ProcessInfo.processInfo.environment) -> Caller {
        let hasProc = FileManager.default.fileExists(atPath: "/proc/self")
        let cgroup = (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8))
        let parent = getppid()
        // One reading of the parents for every answer, then a look that it still holds.
        let chain = Self.chain(of: ProcessInfo.processInfo.processIdentifier)
        let decided = of(environment: environment, cgroup: cgroup ?? "", ancestors: hasProc ? chain.names : [],
                         apart: hasProc && isApart(map: try? String(contentsOfFile: "/proc/self/uid_map", encoding: .utf8),
                                                   own: link("/proc/self/ns/user"), first: link("/proc/1/ns/user")),
                         parentCgroup: parent > 1 ? try? String(contentsOfFile: "/proc/\(parent)/cgroup", encoding: .utf8) : nil,
                         unreadable: hasProc && cgroup == nil, orphaned: chain.orphaned, login: chain.login, unknown: hasProc && chain.unknown)
        if hasProc, decided == .person, !chain.intact() {
            return .agent("its parents changed while they were read: who started it cannot be told")
        }
        return decided
    }

    private static func link(_ path: String) -> String? { try? FileManager.default.destinationOfSymbolicLink(atPath: path) }

    /// Not the machine's own user namespace, nor the one its first process is in (a container's):
    /// one an unprivileged process made itself, where its cgroup and its ancestors can be hidden.
    static func isApart(map: String?, own: String?, first: String?) -> Bool {
        guard let map else { return false }
        if map.split(whereSeparator: \.isWhitespace).map(String.init) == ["0", "0", "4294967295"] { return false }
        // Any other map is a namespace somebody made; its own /proc can show a first process in it
        // (verify3: unshare -Upf --mount-proc), so the map alone says it.
        _ = (own, first)
        return true
    }

    /// The conversation this process is in (T-C09): what its agent's program gave the program
    /// it started, read below the outermost agent above, where a command that cleans or
    /// changes its own variables does not reach. With no agent above that can be read, what
    /// this process was given.
    /// - Parameter above: the processes above, nearest first, with their variables.
    static func session(environment: [String: String], above: [(name: String, variables: [String: String])]) -> String? {
        let mine = environment[sessionVariable]?.nilIfEmpty
        guard let agent = above.lastIndex(where: { programs.contains($0.name) }) else { return mine }
        return above[..<agent].reversed().lazy.compactMap { $0.variables[sessionVariable]?.nilIfEmpty }.first ?? mine
    }
    static let sessionVariable = "CLAUDE_CODE_SESSION_ID"

    public static func session(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        session(environment: environment, above: above(ProcessInfo.processInfo.processIdentifier))
    }

    /// The processes above one with the variables they were started with, from `/proc`.
    static func above(_ pid: Int32, read: (String) -> Data? = { FileManager.default.contents(atPath: $0) }) -> [(name: String, variables: [String: String])] {
        var out: [(String, [String: String])] = [], current = pid
        func stat(_ pid: Int32) -> (name: String, parent: Int32)? {
            guard let text = read("/proc/\(pid)/stat").map({ String(decoding: $0, as: UTF8.self) }), let open = text.firstIndex(of: "("), let close = text.lastIndex(of: ")"),
                  let parent = text[text.index(after: close)...].split(separator: " ").dropFirst().first.flatMap({ Int32($0) }) else { return nil }
            return (String(text[text.index(after: open)..<close]), parent)
        }
        for _ in 0..<64 {
            guard let parent = stat(current)?.parent, parent > 1 else { return out }
            var variables: [String: String] = [:]
            for pair in (read("/proc/\(parent)/environ") ?? Data()).split(separator: 0) {
                let text = String(decoding: pair, as: UTF8.self)
                if let equals = text.firstIndex(of: "=") { variables[String(text[..<equals])] = String(text[text.index(after: equals)...]) }
            }
            out.append((stat(parent)?.name ?? "", variables))
            current = parent
        }
        return out
    }

    /// The programs above a process, from `/proc`; none where there is no `/proc`.
    static func ancestors(of pid: Int32, read: (String) -> String? = { try? String(contentsOfFile: $0, encoding: .utf8) }) -> [String] {
        var out: [String] = []
        var current = pid
        for _ in 0..<originLimit {
            guard let stat = read("/proc/\(current)/stat"), let close = stat.lastIndex(of: ")"),
                  let parent = stat[stat.index(after: close)...].split(separator: " ").dropFirst().first.flatMap({ Int32($0) }), parent > 1 else { return out }
            if let open = read("/proc/\(parent)/stat"), let from = open.firstIndex(of: "("), let to = open.lastIndex(of: ")") {
                out.append(String(open[open.index(after: from)..<to]))
            }
            current = parent
        }
        return out
    }
}
