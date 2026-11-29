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
    static let variables = ["CLAUDECODE", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_ENTRYPOINT", "LAMPBOARD_RUN_MARK", "CODEX_SANDBOX", "OPENCODE"]
    static let programs: Set<String> = ["claude", "codex", "opencode", "agy"]

    /// - Parameters:
    ///   - cgroup: this process's cgroup, empty where there is none.
    ///   - ancestors: the names of the programs above it, nearest first.
    public static func of(environment: [String: String], cgroup: String, ancestors: [String]) -> Caller {
        if let name = variables.first(where: { !(environment[$0] ?? "").isEmpty }) { return .agent("run from an agent's session: \(name) is set") }
        if cgroup.contains(TaskExecutor.unitPrefix) { return .agent("run inside a role's run") }
        if let program = ancestors.first(where: programs.contains) { return .agent("run by \(program)") }
        return .person
    }

    /// This process's.
    public static func current(environment: [String: String] = ProcessInfo.processInfo.environment) -> Caller {
        let cgroup = (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8)) ?? ""
        return of(environment: environment, cgroup: cgroup, ancestors: ancestors(of: ProcessInfo.processInfo.processIdentifier))
    }

    /// The programs above a process, from `/proc`; none where there is no `/proc`.
    static func ancestors(of pid: Int32, read: (String) -> String? = { try? String(contentsOfFile: $0, encoding: .utf8) }) -> [String] {
        var out: [String] = []
        var current = pid
        for _ in 0..<64 {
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
