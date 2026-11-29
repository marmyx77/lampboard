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
        let lost = (try? ledger.update { snapshot -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: [(TaskRecord, TaskRunRecord)]) in
            var found: [(TaskRecord, TaskRunRecord)] = []
            for record in snapshot.all {
                guard var run = snapshot.lastRun(record.id), run.phase.isLive else { continue }
                let limit = run.phase == .launching ? SystemdRunLauncher.defaultDeadline + 60 : Self.lostLimit(TaskRunner.deadline(record.spec, else: deadline))
                let dead = run.phase == .started && RunLock.isFree(paths, record.id, run.run) == true
                guard dead || now.timeIntervalSince(run.at) > limit else { continue }
                run.phase = .lost
                run.detail = dead ? "its process ended and said nothing" : "never said it ended"
                run.at = now
                run = RunCheckpoints(paths: paths).lost(run)
                var after = record
                after.status = .unknown
                after.reason = dead ? "its run's process ended and said nothing" : "its run never said it ended"
                after.at = now
                found.append((after, run))
            }
            return (found.map(\.0), found.map(\.1), found)
        }) ?? []
        for (record, run) in lost {
            noteLost(record, run, now: now)
            RunCheckpoints(paths: paths).settle(record.id, run.run)
            RunLock.forget(paths, record.id, run.run)
        }
        return lost.map(\.0.id)
    }
}
