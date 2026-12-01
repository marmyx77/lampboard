import Foundation
import LampBoardCore

/// Who says a piece of work is done with `lampd item resolve`: the run that has it.
///
/// Paperclip's assignee finishes its own issue (`status: done`, with a comment); another agent
/// may not change it, and while it is in progress only the run that checked it out may
/// (`assertAgentIssueMutationAllowed`, `assertCheckoutOwner`). Here the run is proved by its
/// parents or its token (G2), never by what it is told; whatever is no run's keeps the rule of
/// any item: the person's word last.
public enum WorkCloser {

    /// The run's own piece of work, and whether the person gave it to its role themselves.
    public struct Hold: Sendable, Equatable {
        public let item: String
        public let handedOver: Bool
    }

    public enum Verdict: Sendable, Equatable {
        /// This run has it.
        case holder(Hold)
        /// Somebody else's work: not this run's to say.
        case refused(String)
        /// No work of a role, or no run proved: the rule of any item.
        case unknown
    }

    public static func verdict(_ item: String, scope: RunScope?, paths: LampDPaths) -> Verdict {
        guard let scope, let role = scope.role, let id = scope.run, Store.exists(paths),
              let found = try? Store.open(paths).read({ tx in try verdict(tx, item, project: scope.project, role: role, run: id, paths: paths) }) else { return .unknown }
        return found
    }

    // theirs: server/src/routes/issues.ts#issueRoutes.assertAgentIssueMutationAllowed at dadbc495
    static func verdict(_ tx: StoreTransaction, _ item: String, project: String, role: String, run id: String, paths: LampDPaths) throws -> Verdict {
        guard let work = try tx.get(Engine.Work.self, item), let owner = work.role, work.project == project,
              !work.state.isOver, work.state != .inReview else { return .unknown }
        // Another role's live work: its own run says when it is done. The director keeps the rule of any item.
        guard owner == role else {
            return WakeDesk.isDirector(paths, .init(project: project, role: role)) ? .unknown
                : .refused("it is \(owner)'s work: the run that has it says when it is done")
        }
        let run = try tx.get(Engine.Run.self, id)
        let other = try work.run.flatMap { $0 == id ? nil : try tx.get(Engine.Run.self, $0) }
        if let other, other.state.isLive { return .refused("it is in the hands of \(other.id), another run of \(role)'s: that run says when it is done") }
        let woken = try run.flatMap { try tx.get(Engine.Execution.self, $0.execution)?.item } == item
        // A run of the same role about other work: it takes this one first, as a switch, or leaves it.
        guard work.run == id || woken else { return .refused("it is not this run's work: lampd work take --item \(item) first, or leave it to the run that has it") }
        return .holder(Hold(item: item, handedOver: try tx.fact(item)["assignedBy"]?.text == WorkCaller.person.name))
    }

    /// After its run's word: the work follows the item at once, done, and not at the next look.
    public static func follow(paths: LampDPaths, now: Date) {
        guard Store.exists(paths) else { return }
        let state = RegistroStore(paths: paths).state()
        _ = try? TaskLedger(paths: paths).transact(now: now) { tx in try CheckoutDesk.follow(tx, state) }
    }
}
