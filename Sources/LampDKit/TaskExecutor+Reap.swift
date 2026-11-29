import Foundation
import LampBoardCore

/// What a killed process left, put right: on the round, at the service's start,
/// and by any `lampd` that asks. Idempotent: each end is a move from the state seen.
extension TaskExecutor {

    /// A row written and no unit asked for, for longer than any launch takes.
    public static let launchLost: TimeInterval = SystemdRunLauncher.defaultDeadline + 60

    /// The runs whose process is gone, ended with proof; the ones past any end and
    /// with no proof, given up: their task is unknown, and the person is asked.
    /// - Returns: the tasks it ended or gave up.
    @discardableResult
    public func reap(now: Date) -> [String] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [] }
        let live = (try? store.read { tx in
            try tx.all(Engine.Run.self, where: "state IN (\(RunState.live.map { "'\($0.rawValue)'" }.joined(separator: ", ")))", order: "createdAt, n")
        }) ?? []
        return live.compactMap { settle(live: $0, now: now) ? $0.execution : nil }
    }

    /// One live run looked at. True when it was ended or given up.
    func settle(live run: Engine.Run, now: Date) -> Bool {
        guard run.unit != Self.externalUnit else { return false }
        // Being launched now, by somebody.
        if run.state == .launching, now.timeIntervalSince(run.updatedAt) <= Self.launchLost { return false }
        switch proof(run) {
        case .dead(let why): return endDead(run, why: why, now: now)
        case .alive: return false
        case .none:
            let limit = run.state == .launching ? Self.launchLost : deadline + Self.lostAfter
            return now.timeIntervalSince(run.updatedAt) > limit && giveUp(run, now: now)
        }
    }

    enum Proof: Equatable { case dead(String), alive, none }

    /// Whether anything of a run can still be alive. Another boot, or a unit systemd
    /// does not have, is proof that nothing is; a unit that became another run's too.
    func proof(_ run: Engine.Run) -> Proof {
        if let boot = run.bootId, let bootId, boot != bootId { return .dead("the machine was restarted") }
        switch control.state(run.unit) {
        case .inactive: return spawnedAlive(run) ? .alive : .dead("its process ended and said nothing")
        case .active(let now):
            if let mine = run.invocation, let now, mine != now { return .dead("its unit is another run's") }
            return .alive
        case .unknown: return .none
        }
    }

    /// The end of a run whose process is proven gone: from the result it kept, when
    /// it had one, or as lost.
    private func endDead(_ run: Engine.Run, why: String, now: Date) -> Bool {
        guard let record = (try? Store.open(paths).read { try $0.record(run.execution) }) ?? nil else { return false }
        if run.state == .running || run.state == .stopping || run.state == .settling, let result = kept(run) {
            return finish(run, record, result, now: now, by: "sweep")
        }
        let claimed = run.startedAt != nil
        var after = record
        after.at = now
        if run.state == .stopping {
            after.status = .suspended
            after.reason = "stopped\(run.stopBy.map { " by \($0)" } ?? "")"
        } else {
            // A task started again for its answers, and never started, waits for them still.
            after.status = claimed ? .failed : !record.waitingOn.isEmpty ? .deferred : record.team == nil ? .failed : .ready
            after.reason = claimed ? "its run was cut short: \(why)" : "it never started: \(why)"
        }
        let outcome = end(run, seen: run.state, event: .provenDead, by: "sweep", record: after, result: nil, now: now) {
            $0.errorCode = claimed ? "process_lost" : "never_started"
            $0.detail = why
            // Nothing is spawned before the claim.
            if !claimed { $0.workStarted = false }
        }
        return outcome?.won != nil
    }

    /// No proof either way: said, and left to the person.
    private func giveUp(_ run: Engine.Run, now: Date) -> Bool {
        ((try? ledger.transact(now: now) { tx -> Bool in
            let moved = try tx.move(Engine.Run.self, run.id, seen: run.state, event: .unsure, by: "sweep") { $0.detail = "never said it ended" }
            guard let won = moved.won else { return false }
            try tx.tell(won)
            guard var after = try tx.record(run.execution) else { return true }
            after.status = .unknown
            after.reason = "its run never said it ended"
            after.at = tx.at
            try tx.put(after)
            return true
        }) ?? false)
    }
}
