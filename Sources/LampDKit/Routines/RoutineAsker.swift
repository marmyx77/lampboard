import Foundation
import LampBoardCore

/// Who asks `lampd` for something that is the person's: the person, or an agent, and
/// the role whose run it is (D307). Read as lane 2's `Caller` reads it, and closed: what
/// cannot be shown to be the person is not the person. The person is `Caller`'s person
/// who came in by a door (`Caller.door`): a login of the system's ssh server, run as root,
/// from another machine. A terminal window, tmux and zellij are no door: an agent can open
/// one and run in it at once.
public enum RoutineAsker: Equatable, Sendable {
    case person
    case role(project: String, role: String)
    case agent

    /// - Parameters:
    ///   - caller: who runs this command, as `Caller` reads it.
    ///   - door: how the person came in, as `Caller.door` reads it.
    ///   - cgroup: this process's, where a role's run is its unit.
    public static func of(caller: Caller, door: Caller.Door, cgroup: String, team: (String) -> TaskRecord.TeamRef?) -> RoutineAsker {
        if let id = task(cgroup: cgroup) { return team(id).map { .role(project: $0.project, role: $0.role) } ?? .agent }
        return caller == .person && door.isOpen ? .person : .agent
    }

    /// The task of the executor whose run this process is in.
    public static func task(cgroup: String) -> String? {
        cgroup.split(whereSeparator: { $0 == "/" || $0 == "\n" }).first { $0.hasPrefix(TaskExecutor.unitPrefix) && $0.hasSuffix(".service") }
            .map { String($0.dropFirst(TaskExecutor.unitPrefix.count).dropLast(".service".count)) }
    }
    public static func currentTask() -> String? { task(cgroup: (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8)) ?? "") }

    public static func current(paths: LampDPaths) -> RoutineAsker {
        of(caller: .current(environment: ProcessInfo.processInfo.environment), door: Caller.currentDoor(),
           cgroup: (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8)) ?? "", team: { id in TaskLedger(paths: paths).snapshot().tasks[id]?.team })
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
        guard Self.persons[arguments[0]]?.contains(verb) == true || (isSet && ["team inputs", "routine timer"].contains("\(arguments[0]) \(verb)")) || (arguments[0] == "skill" && verb == "scan" && imports)
                // A try spends: started, stopped, deleted or run again by the person; its list is anybody's (T-S14).
                || (arguments[0] == "skill" && verb == "try" && !arguments.contains("--list")) else { return nil }
        return "only the person does this: \(arguments[0]) \(verb). Run it in a terminal of yours, or answer it in the Inbox"
    }
}
