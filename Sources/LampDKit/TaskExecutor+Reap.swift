import Foundation
import LampBoardCore

/// Runs given up.
extension TaskExecutor {

    /// The unit's own end: past the run's, with its grace and the time to write.
    static func unitSeconds(_ deadline: TimeInterval) -> Int { deadline > 0 ? Int(deadline.rounded()) + 300 : 0 }

    /// How long a run that says nothing is waited for; a week for one with no end.
    static func lostLimit(_ deadline: TimeInterval) -> TimeInterval { (deadline > 0 ? deadline : 7 * 86_400) + lostAfter }

    /// Runs that never said they ended: at once when whoever ran them is proven
    /// gone, else long past their deadline. Lost, their task unknown, and said.
    /// Never started again by themselves.
    @discardableResult
    public func reap(now: Date) -> [String] {
        let lost = (try? ledger.update { snapshot -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: [(TaskRecord, TaskRunRecord, Bool)]) in
            var found: [(TaskRecord, TaskRunRecord, Bool)] = []
            for record in snapshot.all {
                guard var run = snapshot.lastRun(record.id), run.phase.isLive else { continue }
                // Not claimed by its exec within a start's own time: it never will be, since
                // a claim of a run that is lost is refused.
                let unclaimed = run.phase != .started
                let limit = unclaimed ? SystemdRunLauncher.defaultDeadline + 60 : Self.lostLimit(TaskRunner.deadline(record.spec, else: deadline))
                let dead = run.phase == .started && RunLock.isFree(paths, record.id, run.run) == true
                guard dead || now.timeIntervalSince(run.at) > limit else { continue }
                run.phase = .lost
                run.detail = dead ? "its process ended and said nothing" : unclaimed ? "it was started and never began" : "never said it ended"
                run.at = now
                run = RunCheckpoints(paths: paths).lost(run)
                var evidence = run.evidence ?? RunEvidence()
                evidence.stopReason = .processLost
                evidence.timeout = RunTimeoutPolicy.of(record.spec, else: deadline, fired: false)
                run.evidence = evidence
                var after = record
                after.status = .unknown
                after.reason = dead ? "its run's process ended and said nothing" : unclaimed ? "its run never began: nothing was done" : "its run never said it ended"
                after.at = now
                found.append((after, run, !unclaimed))
            }
            return (found.map(\.0), found.map(\.1), found)
        }) ?? []
        for (record, run, began) in lost {
            // Killed between the two: whoever proves it dead closes what it opened.
            if began { _ = planEnded(record, run: run.run, session: run.session, at: now) }
            noteLost(record, run, now: now)
            RunCheckpoints(paths: paths).settle(record.id, run.run)
            RunLock.forget(paths, record.id, run.run)
            _ = RunMailbox(paths: paths, task: record.id, run: run.run).settle(paths, owner: Self.mailOwner(record))
        }
        sweepScratch(now: now)
        return lost.map(\.0.id)
    }
}
