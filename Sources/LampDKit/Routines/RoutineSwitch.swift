import Foundation
import LampBoardCore

/// Whether anything of a routine starts by itself on this machine: a clock, or a
/// call from outside. Off until the person turns it on, and nobody else does: it
/// is in lampd's own state, never in a file of a project (D300).
public struct RoutineSwitch: Sendable, Equatable {
    public var isOn: Bool
    public var by: String?
    public var at: Date?

    static let name = "clock"

    static func read(_ tx: StoreTransaction) throws -> RoutineSwitch {
        guard let row = try tx.query("SELECT * FROM routineSwitches WHERE name = ?", [.text(name)]).first else { return RoutineSwitch(isOn: false) }
        return RoutineSwitch(isOn: row["isOn"]?.int == 1, by: row["by"]?.text, at: RoutineDesk.date(row["at"]))
    }

    static func set(_ tx: StoreTransaction, _ on: Bool, by: String) throws {
        _ = try tx.query("INSERT OR REPLACE INTO routineSwitches (name, isOn, \"by\", at) VALUES (?, ?, ?, ?)", [.text(name), .int(on ? 1 : 0), .text(by), .text(EngineRowCodec.stamp(tx.at))])
    }
}

/// Who asks `lampd routine` for something: the person, or an agent, and the role
/// whose run it is. Read from the process, never from its words; where lane 2's
/// `WakeAsker` is, it is that (docs: integration).
public enum RoutineAsker: Equatable, Sendable {
    case person
    case role(project: String, role: String)
    case agent

    static let variables = ["CLAUDECODE", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_ENTRYPOINT", "LAMPBOARD_RUN_MARK", "CODEX_SANDBOX", "OPENCODE"]

    public static func of(environment: [String: String], cgroup: String, team: (String) -> TaskRecord.TeamRef?) -> RoutineAsker {
        if let id = task(cgroup: cgroup) {
            return team(id).map { .role(project: $0.project, role: $0.role) } ?? .agent
        }
        return variables.contains { !(environment[$0] ?? "").isEmpty } ? .agent : .person
    }

    /// The task of the executor whose run this process is in.
    public static func task(cgroup: String) -> String? {
        cgroup.split(whereSeparator: { $0 == "/" || $0 == "\n" }).first { $0.hasPrefix(TaskExecutor.unitPrefix) && $0.hasSuffix(".service") }
            .map { String($0.dropFirst(TaskExecutor.unitPrefix.count).dropLast(".service".count)) }
    }
    public static func currentTask() -> String? { task(cgroup: (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8)) ?? "") }

    public static func current(paths: LampDPaths) -> RoutineAsker {
        of(environment: ProcessInfo.processInfo.environment, cgroup: (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8)) ?? "",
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

    /// What only the person does, however it is written on the line (D226, D300).
    static let persons: [String: Set<String>] = [
        "routine": ["new", "schedule", "reschedule", "on", "resume", "restore", "run", "tick", "clock", "hook", "rehook", "rotate", "test", "send-test", "live", "duplicate", "accept", "decline", "bring-back", "resume-all"],
        "interview": ["open", "dismiss"], "skill": ["add", "update", "reset", "remove", "rename", "fork", "edit", "new", "assign"],
    ]

    public func refusal(_ arguments: [String]) -> String? {
        guard !isPerson, arguments.count > 1 else { return nil }
        let verb = arguments[1], isSet = arguments.contains { $0.hasPrefix("--set") }, imports = arguments.contains { $0.hasPrefix("--import") }
        guard Self.persons[arguments[0]]?.contains(verb) == true || (isSet && ["team inputs", "routine timer"].contains("\(arguments[0]) \(verb)")) || (arguments[0] == "skill" && verb == "scan" && imports) else { return nil }
        return "only the person does this: \(arguments[0]) \(verb)"
    }
}
