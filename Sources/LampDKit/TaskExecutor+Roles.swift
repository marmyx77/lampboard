import Foundation
import LampBoardCore

/// The runs of a role that may have none any more (T-C03, T-L15): it is over, or it
/// answers to nobody. Looked at at every look, and asked once; asked again while a
/// process of it stands.
extension TaskExecutor {

    static let askAgainAfter: TimeInterval = 60

    /// - Returns: the runs asked to stop now.
    @discardableResult
    func endBroken(now: Date) -> [String] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [] }
        let live = ((try? store.read { tx in
            try tx.all(Engine.Run.self, where: "project IS NOT NULL AND role IS NOT NULL AND state IN (\(RunState.live.map { "'\($0.rawValue)'" }.joined(separator: ", ")))")
        }) ?? []).filter { $0.unit != Self.externalUnit }
        guard !live.isEmpty else { return [] }
        var asked: [String] = []
        for (project, runs) in Dictionary(grouping: live, by: { $0.project ?? "" }) {
            let members = RoleMembers.live(project, paths: paths)
            for run in runs {
                let eligibility = RoleEligibility.of(run.role ?? "", among: members)
                guard eligibility.endsRuns else { continue }
                let why = eligibility.waking == .terminated ? "the role is over" : eligibility.health.repair ?? "the role answers to nobody"
                if run.stopRequestedAt == nil {
                    let request = RunCancellation(source: .controlPlane, expected: true, initiator: .system, by: RoleDriverLive.stopBy, reason: why, at: now)
                    guard ((try? ledger.transact(now: now) { try Self.askStop($0, run: run, request) }) ?? nil) != nil else { continue }
                } else if now.timeIntervalSince(run.updatedAt) < Self.askAgainAfter { continue }
                // Asked, not waited for: the others are looked at too.
                _ = control.ask(run.unit)
                asked.append(run.id)
            }
        }
        return asked
    }
}

/// T-H09: who proposed a role is told what the person said of it, once, by a wake of its own.
extension TaskExecutor {

    /// One wake for each answer the person gave to a proposal of a role's, in the last window;
    /// its key makes it one however often it is looked at, and a crash between the answer and
    /// the wake is mended by the next look. Born kept while nothing starts by itself.
    @discardableResult
    func proposersTold(now: Date) -> Int {
        guard Store.exists(paths), let store = try? Store.open(paths, now: { now }) else { return 0 }
        let since = now.addingTimeInterval(-RegistroState.answerWindow)
        let answered = RegistroStore(paths: paths).state().all.filter { entry in
            guard entry.item.proposal != nil, entry.item.owner.role != nil, let closed = entry.closed, closed.reason == .answered else { return false }
            return closed.at > since
        }
        guard !answered.isEmpty else { return 0 }
        return ((try? store.write { tx -> Int in
            let automatic = RetrySwitch.isOn(word: try tx.setting(RetrySwitch.name), built: brakes)
            var made = 0
            for entry in answered {
                guard let proposer = entry.item.owner.role else { continue }
                let outcome = entry.answer == RoleProposal.add ? "yes" : entry.answer == RoleProposal.notNow ? "no" : "changes"
                let wake = WakeDesk.make(.init(project: entry.item.owner.project, role: proposer), .decisionResolved, source: .automation,
                                         item: entry.item.id, by: .lampd, "roles", key: WakeKey.decision(entry.item.id, outcome: outcome), at: tx.at)
                if try WakeRound.ask(tx, wake, automatic: automatic) { made += 1 }
            }
            return made
        }) ?? 0)
    }
}
