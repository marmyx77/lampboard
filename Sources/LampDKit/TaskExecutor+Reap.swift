import Foundation
import LampBoardCore

/// Runs given up.
extension TaskExecutor {

    /// The unit's own end: past the run's, with its grace and the time to write.
    static func unitSeconds(_ deadline: TimeInterval) -> Int { deadline > 0 ? Int(deadline.rounded()) + 300 : 0 }

    /// How long a run that says nothing is waited for; a week for one with no end.
    static func lostLimit(_ deadline: TimeInterval) -> TimeInterval { (deadline > 0 ? deadline : 7 * 86_400) + lostAfter }

    /// Runs that never said they ended, long past their deadline: lost, their
    /// task unknown. Never started again by themselves.
    @discardableResult
    public func reap(now: Date) -> [String] {
        (try? ledger.update { snapshot -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: [String]) in
            var tasks: [TaskRecord] = [], runs: [TaskRunRecord] = [], ids: [String] = []
            for record in snapshot.all {
                guard var run = snapshot.lastRun(record.id), run.phase.isLive else { continue }
                let limit = run.phase == .launching ? SystemdRunLauncher.defaultDeadline + 60 : Self.lostLimit(TaskRunner.deadline(record.spec, else: deadline))
                guard now.timeIntervalSince(run.at) > limit else { continue }
                run.phase = .lost
                run.detail = "never said it ended"
                run.at = now
                run = RunCheckpoints(paths: paths).lost(run)
                var after = record
                after.status = .unknown
                after.reason = "its run never said it ended"
                after.at = now
                tasks.append(after)
                runs.append(run)
                ids.append(record.id)
            }
            return (tasks, runs, ids)
        }) ?? []
    }
}
