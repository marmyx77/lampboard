import Foundation
import LampBoardCore

/// What a killed process left, put right: on the round, at the service's start,
/// and by any `lampd` that asks. Idempotent: each end is a move from the state seen.
extension TaskExecutor {

    /// A row written and no unit asked for, for longer than any launch takes.
    public static let launchLost: TimeInterval = SystemdRunLauncher.defaultDeadline + 60

    /// The unit's own end: past the run's, with its grace and the time to write.
    static func unitSeconds(_ deadline: TimeInterval) -> Int { deadline > 0 ? Int(deadline.rounded()) + 300 : 0 }

    /// How long a run that says nothing is waited for; a week for one with no end.
    static func lostLimit(_ deadline: TimeInterval) -> TimeInterval { (deadline > 0 ? deadline : 7 * 86_400) + lostAfter }

    /// What it had spent when last seen, for a run that never said it ended (E-E20).
    private func lastSeen(_ run: Engine.Run, _ row: inout Engine.Run) {
        guard let seen = RunCheckpoints(paths: paths).load(run.execution, run.n) else { return }
        row.tokens = seen.tokens
        row.session = row.session ?? seen.session
        row.costUsd = seen.costUsd
    }

    private func keepLastSeen(_ run: Engine.Run, now: Date) {
        var evidence = ((try? Store.open(paths).read { try $0.evidence(run.id) }) ?? nil) ?? RunEvidence()
        if let seen = RunCheckpoints(paths: paths).load(run.execution, run.n) {
            evidence.model = seen.model
            evidence.usageComplete = seen.complete
        }
        // Nobody asked it to stop, and it wrote no end (p-run's word for it).
        if run.state != .stopping {
            evidence.stopReason = .processLost
            if let spec = ((try? Store.open(paths).read { try $0.record(run.execution) }) ?? nil)?.spec {
                evidence.timeout = RunTimeoutPolicy.of(spec, else: deadline, fired: false)
            }
        }
        _ = try? Store.open(paths, now: { now }).write { try $0.save(evidence, run: run.id) }
    }

    /// The runs whose process is gone, ended with proof; the ones past any end and
    /// with no proof, given up: their task is unknown, and the person is asked.
    /// - Returns: the tasks it ended or gave up.
    @discardableResult
    public func reap(now: Date) -> [String] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [] }
        let live = (try? store.read { tx in
            try tx.all(Engine.Run.self, where: "state IN (\(RunState.live.map { "'\($0.rawValue)'" }.joined(separator: ", ")))", order: "createdAt, n")
        }) ?? []
        let ended = live.compactMap { settle(live: $0, now: now) ? $0.execution : nil }
        sweepScratch(now: now)
        // What a crash left of a project's setup: stopped, its ports given back, each said red (D411).
        let going = Set(live.filter { $0.state.isLive && !ended.contains($0.execution) }.map(\.id))
        WorkspaceSweep.sweep(paths, live: { going.contains($0) }, now: now)
        return ended
    }

    /// One live run looked at. True when it was ended or given up.
    func settle(live run: Engine.Run, now: Date) -> Bool {
        guard run.unit != Self.externalUnit else { return false }
        // Being launched now, by somebody.
        if run.state == .launching, now.timeIntervalSince(run.updatedAt) <= Self.launchLost { return false }
        switch proof(run) {
        case .dead(let why): return endDead(run, why: why, now: now)
        case .alive: return false
        // Started and never claimed within a start's own time: it never will be, since a claim
        // of a run that ended is refused (E-E14).
        case .none where run.state == .launched && run.startedAt == nil:
            return now.timeIntervalSince(run.updatedAt) > Self.launchLost && giveUp(run, why: "it was started and never began", now: now)
        case .none:
            let spec = ((try? Store.open(paths).read { try $0.record(run.execution) }) ?? nil)?.spec
            // Not claimed by its exec within a start's own time: it never will be, since a claim of
            // a run that is given up is refused.
            let limit = run.startedAt == nil ? Self.launchLost : Self.lostLimit(spec.map { TaskRunner.deadline($0, else: deadline) } ?? deadline)
            return now.timeIntervalSince(run.updatedAt) > limit && giveUp(run, why: run.startedAt == nil ? "it was started and never began" : "never said it ended", now: now)
        }
    }

    static let neverStartedCode = "never_started"

    enum Proof: Equatable { case dead(String), alive, none }

    /// Whether anything of a run can still be alive. Another boot, or a unit systemd
    /// does not have, is proof that nothing is; a unit that became another run's too.
    func proof(_ run: Engine.Run) -> Proof {
        if let boot = run.bootId, let bootId, boot != bootId { return .dead("the machine was restarted") }
        switch control.state(run.unit) {
        case .inactive:
            switch spawned(run) {
            case .alive: return .alive
            // Its process may live where this one cannot look (another PID namespace).
            case .unsure: return .none
            case .dead, nil: return .dead("its process ended and said nothing")
            }
        case .active(let now):
            if let mine = run.invocation, let now, mine != now { return .dead("its unit is another run's") }
            return .alive
        // Nobody to ask of the unit: the lock of who ran it, let go by the kernel, is proof
        // that nobody will write its end; what it spawned is asked too.
        case .unknown:
            guard [.running, .stopping, .settling].contains(run.state), RunLock.isFree(paths, run.execution, run.n) == true, [.dead, nil].contains(spawned(run)) else { return .none }
            return .dead("its process ended and said nothing")
        }
    }

    /// The end of a run whose process is proven gone: from the result it kept, when
    /// it had one, or as lost.
    private func endDead(_ run: Engine.Run, why: String, now: Date) -> Bool {
        guard let record = (try? Store.open(paths).read { try $0.record(run.execution) }) ?? nil else { return false }
        if run.state == .running || run.state == .stopping || run.state == .settling, let result = kept(run) {
            let done = finish(run, record, result, now: now, by: "sweep")
            if done { forget(run) }
            return done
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
            // What a raise was letting go on, and never started, is put back: the claim is still owed.
            if !claimed, let owed = (try? Store.open(paths).read({ try BudgetBook($0).stops("execution = ? AND claim = 'pending'", [.text(record.id)]).last })) ?? nil {
                after.status = .suspended
                after.reason = owed.reason
            }
        }
        keepLastSeen(run, now: now)
        let outcome = end(run, seen: run.state, event: .provenDead, by: "sweep", record: after, result: nil,
                          registro: claimed && run.state != .stopping ? [lostEvent(record, run, why: why, now: now)] : [], now: now) {
            $0.errorCode = claimed ? "process_lost" : Self.neverStartedCode
            $0.detail = why
            lastSeen(run, &$0)
            if claimed { $0.outcome = .cantTell }
            // Nothing is spawned before the claim.
            if !claimed { $0.workStarted = false }
        }
        if outcome?.won != nil {
            lost(run, record, claimed: claimed, now: now)
            forget(run)
        }
        return outcome?.won != nil
    }

    /// Killed between the two: whoever proves it gone closes what it opened, and says
    /// why it ended (E-E26): its process was lost, with the time it was given.
    private func lost(_ run: Engine.Run, _ record: TaskRecord, claimed: Bool, now: Date) {
        if claimed { _ = planEnded(record, run: run.n, session: run.session ?? RunCheckpoints(paths: paths).load(run.execution, run.n)?.session, at: now) }
        _ = RunMailbox(paths: paths, task: record.id, run: run.n).settle(paths, owner: Self.mailOwner(record))
        _ = try? Store.open(paths, now: { now }).write { tx in
            var evidence = try tx.evidence(run.id) ?? RunEvidence()
            evidence.stopReason = run.state == .stopping ? .cancelled : .processLost
            evidence.timeout = RunTimeoutPolicy.of(record.spec, else: deadline, fired: false)
            try tx.save(evidence, run: run.id)
        }
    }

    private func forget(_ run: Engine.Run) {
        settleCosts(run: run.id)
        RunCheckpoints(paths: paths).settle(run.execution, run.n)
        RunLock.forget(paths, run.execution, run.n)
    }

    /// No proof either way: said, and left to the person.
    private func giveUp(_ run: Engine.Run, why: String, now: Date) -> Bool {
        keepLastSeen(run, now: now)
        return ((try? ledger.transact(now: now) { tx -> Bool in
            let moved = try tx.move(Engine.Run.self, run.id, seen: run.state, event: .unsure, by: "sweep") {
                $0.detail = why
                lastSeen(run, &$0)
            }
            guard let won = moved.won else { return false }
            try tx.tell(won)
            guard var after = try tx.record(run.execution) else { return true }
            after.status = .unknown
            after.reason = run.startedAt == nil ? "its run never began: nothing was done" : "its run never said it ended"
            after.at = tx.at
            try tx.put(after)
            // Not silent: the person is told, with what it had spent.
            try tx.post(lostEvent(after, won, why: run.startedAt == nil ? "It was started and never began" : "It never said it ended", now: now))
            return true
        }) ?? false) && { () -> Bool in
            if let record = (try? Store.open(paths).read { try $0.record(run.execution) }) ?? nil { lost(run, record, claimed: run.startedAt != nil, now: now) }
            return true
        }()
    }
}
