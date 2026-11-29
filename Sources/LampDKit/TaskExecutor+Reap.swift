import Foundation
import LampBoardCore

/// Runs given up.
extension TaskExecutor {

    /// Runs that never said they ended, long past their deadline: lost, their
    /// task unknown. Never started again by themselves.
    @discardableResult
    public func reap(now: Date) -> [String] {
        (try? ledger.update { snapshot -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: [String]) in
            var tasks: [TaskRecord] = [], runs: [TaskRunRecord] = [], ids: [String] = []
            for record in snapshot.all {
                guard var run = snapshot.lastRun(record.id), run.phase.isLive else { continue }
                let limit = run.phase == .launching ? SystemdRunLauncher.defaultDeadline + 60 : deadline + Self.lostAfter
                guard now.timeIntervalSince(run.at) > limit else { continue }
                run.phase = .lost
                run.detail = "never said it ended"
                run.at = now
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
