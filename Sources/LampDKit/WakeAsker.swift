import Foundation
import LampBoardCore

/// Who asks for a role to be woken (D232, D239): the person, or an agent, and of which
/// run. Read from the process that asks, never from the words it asks with.
public enum WakeAsker: Equatable, Sendable {
    case person
    /// Inside a run of this role.
    case role(project: String, role: String)
    /// An agent that is no role's run.
    case agent

    public static func of(_ caller: Caller, cgroup: String, environment: [String: String], paths: LampDPaths) -> WakeAsker {
        guard case .agent = caller else { return .person }
        // The unit of a run says whose it is; what is in it may say anything.
        if let id = unit(in: cgroup), let team = (try? Store.open(paths).read { try $0.record(id)?.team }) ?? nil {
            return .role(project: team.project, role: team.role)
        }
        return .agent
    }

    public static func current(environment: [String: String], paths: LampDPaths) -> WakeAsker {
        // The process that asks says whose run it is in, before anything written does.
        if case .run(_, let project, let role) = WorkCaller.current(environment: environment, paths: paths) { return .role(project: project, role: role) }
        return of(.current(environment: environment), cgroup: (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8)) ?? "", environment: environment, paths: paths)
    }

    static func unit(in cgroup: String) -> String? {
        cgroup.split(whereSeparator: { $0 == "/" || $0 == "\n" }).first { $0.hasPrefix(TaskExecutor.unitPrefix) && $0.hasSuffix(".service") }
            .map { String($0.dropFirst(TaskExecutor.unitPrefix.count).dropLast(".service".count)) }
    }

    /// A role wakes itself alone.
    func refusal(project: String, role: String) -> String? {
        guard case .role(let p, let r) = self, p != project || r != role else { return nil }
        return "\(r) of \(p) may wake itself alone"
    }

    func reason(_ trigger: WakeBrake.Trigger) -> WakeReason {
        if self == .person || trigger == .timer { return WakeReason(trigger: trigger) }
        return .roleAsked
    }

    func actor(_ trigger: WakeBrake.Trigger) -> RewakeThrottle.Actor {
        switch self {
        case .person: return trigger == .message ? .person : .adapter
        case .role, .agent: return .role
        }
    }

    var name: String {
        switch self {
        case .person: return "lampd team wake"
        case .role(let project, let role): return "\(project)/\(role)"
        case .agent: return "an agent"
        }
    }
}
