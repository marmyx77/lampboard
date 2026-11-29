import Foundation
import LampBoardCore

/// Whether a role may be started now (D230): asked by whatever starts one, and by
/// the budgets to put and take away their hold. STOP and the project's stop are
/// read first, from their own files, before the store is looked at: a store that
/// does not open cannot hide them.
public struct RoleGate {
    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    public func switches(_ project: String) -> Set<RoleHold> {
        let files = RegistroSwitches(paths: paths)
        var out: Set<RoleHold> = []
        if files.stopped { out.insert(.stop) }
        if files.projectStopped(project) { out.insert(.projectStop) }
        return out
    }

    public enum Answer: Equatable, Sendable {
        case go
        /// Kept still, and it goes on when the holds are gone.
        case held([RoleHold])
        /// Not standing yet, or not any more: in a person's words.
        case no(String)
        public var goes: Bool { self == .go }
        public var words: String {
            switch self {
            case .go: return "it may be started"
            case .held(let holds): return RoleHold.sentence(holds) ?? "Paused"
            case .no(let why): return why
            }
        }
    }

    /// Why not, or `go`. What cannot be read is not a yes.
    public func ask(_ project: String, _ role: String) -> Answer {
        let stops = switches(project)
        guard stops.isEmpty else { return .held(RoleHold.allCases.filter(stops.contains)) }
        guard Store.exists(paths) else { return .go }
        do {
            guard let standing = try EngineRoleStore(Store.open(paths)).standing("\(project)/\(role)") else { return .go }
            return Self.answer(standing)
        } catch {
            return .no("the engine's store does not open: \(error)")
        }
    }

    /// A wake of it may wait for it to go on: false for a role that is over, or that
    /// cannot be read.
    public func mayWait(_ project: String, _ role: String) -> Bool {
        guard Store.exists(paths) else { return true }
        guard let found = try? EngineRoleStore(Store.open(paths)).standing("\(project)/\(role)") else {
            return (try? Store.open(paths)) != nil
        }
        return !found.state.isEnding
    }

    static func answer(_ s: RoleStanding) -> Answer {
        let holds = s.holds(with: [])
        switch s.state {
        case .ready: return holds.isEmpty ? .go : .held(holds)
        case .pausing, .paused, .resuming: return holds.isEmpty ? .no("\(s.role) is not standing again yet") : .held(holds)
        case .pendingApproval: return .no("\(s.role) waits for your yes")
        case .preparing, .verifying: return .no(s.error ?? "\(s.role) is not ready yet")
        case .terminating, .cleaningUp, .terminated, .rejected: return .no("\(s.role) is no longer a role")
        }
    }

    /// Why this change of a team may not be applied by who asks it, or nil: a role more
    /// in a team that is there is the person's yes, not an agent's (T-H02). A team made
    /// new, and a change of the roles there are, are not a hire.
    public static func applyRefusal(paths: LampDPaths, folder: String, files: [String: String]?, caller: Caller) -> String? {
        guard case .agent(let why) = caller else { return nil }
        let project = (folder as NSString).lastPathComponent
        guard let known = TeamsConfig.load(paths.teamsFile).projects[project]?.roles else { return nil }
        let team = files.map { TeamFormat.check(files: $0, folder: project).team } ?? TeamFolder.check(folder: folder).team
        let new = (team?.roles.map(\.slug) ?? []).filter { !known.contains($0) }
        guard !new.isEmpty else { return nil }
        return "\(new.joined(separator: ", ")): a new role is the person's to add (\(why)): propose it (lampd item new --kind role_proposal)"
    }

    /// The budgets' hold, put or taken away in the transaction of the cost that spent
    /// it, or of the raise (T-L02). A role that keeps no life yet begins one with it.
    /// Nil when nothing changed.
    @discardableResult
    public static func budget(_ spent: Bool, project: String, role: String, in tx: StoreTransaction) throws -> RoleStanding? {
        let id = "\(project)/\(role)"
        return try EngineRoleStore.update(tx, id) { found in
            let standing = found ?? RoleStanding.legacy(id, at: tx.at)
            if found == nil, !spent { return nil }
            let others = standing.holds.filter { $0 != .budget }
            return standing.changed(.reconcile, .init(operationId: UUID().uuidString), policy: spent ? others + [.budget] : others, now: tx.at).standing
        }
    }
}
