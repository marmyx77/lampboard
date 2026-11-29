import Foundation
import LampBoardCore

/// A start: the row, then the unit (§10).
extension TaskExecutor {

    // MARK: start

    public func start(_ spec: TaskSpec, origin: TaskRecord.Origin, team: TaskRecord.TeamRef? = nil,
                      rotatedFrom: String? = nil, instructionsAtStart: String? = nil, now: Date) -> Outcome {
        if let problem = spec.problem { return .refused(problem) }
        guard Self.validId(spec.id) else { return .refused("a task id is letters, digits, «.», «_» and «-», 80 at most") }
        let record = TaskRecord(id: spec.id, spec: spec, origin: origin, team: team, status: .ready,
                                rotatedFrom: rotatedFrom, instructionsAtStart: instructionsAtStart, at: now)
        return launch(record, now: now) { snapshot in
            guard let known = snapshot.tasks[spec.id] else { return nil }
            switch known.status {
            case .unknown:
                return "\(spec.id): its last start or run was cut short; it is never started again by itself: lampd task resume --id \(spec.id)"
            case .deferred: return "\(spec.id) waits on \(known.waitingOn.joined(separator: ", ")): lampd task resume --id \(spec.id)"
            case .suspended: return "\(spec.id) is suspended (\(known.reason ?? "a cap")): lampd task resume --id \(spec.id)"
            case .ready, .done, .failed: return nil
            }
        }
    }

    /// The row, then the unit. `refusal` is asked under the lock, against the
    /// ledger as it is at that moment.
    func launch(_ proposed: TaskRecord, now: Date, refusal: (TaskLedger.Snapshot) -> String?) -> Outcome {
        let windows = self.windows(proposed.spec)
        let key = Self.accountKey(proposed.spec)
        enum Decision { case refuse(String), park(ExecutorCaps.Park, TaskRecord), capped(BudgetBook.Block, TaskRecord), go(TaskRecord, TaskRunRecord) }
        let decision: Decision
        do {
            decision = try ledger.transact { tx, snapshot -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: Decision) in
                if let last = snapshot.lastRun(proposed.id), last.phase.isLive {
                    return ([], [], .refuse("\(proposed.id) is running (run \(last.run), \(last.phase.rawValue))"))
                }
                if let why = refusal(snapshot) { return ([], [], .refuse(why)) }
                let spent = Self.automaticSpend(snapshot, account: key)
                var record = proposed
                switch ExecutorCaps.admit(settings, windows: windows, spent: spent, automatic: proposed.origin == .auto, now: now) {
                case .park(let park):
                    record.status = .suspended
                    record.reason = park.reason
                    return ([record], [], .park(park, record))
                case .go:
                    let n = (snapshot.lastRun(proposed.id)?.run ?? 0) + 1
                    if let block = try budget(record, run: n, tx: tx) {
                        guard block.incident != nil else { return ([], [], .refuse(block.reason)) }
                        return (try park(&record, block, snapshot: snapshot, tx: tx), [], .capped(block, record))
                    }
                    let run = TaskRunRecord(task: record.id, run: n, unit: Self.unitName(record.id), phase: .launching,
                                            at: now, account: key)
                    return ([record], [run], .go(record, run))
                }
            }
        } catch {
            return .refused("\(error)")
        }
        switch decision {
        case .refuse(let why):
            return .refused(why)
        case .capped(let block, _):
            _ = try? Store.open(paths).flush()
            return .parked(item: budgetItem(block), reason: block.reason)
        case .park(let park, let record):
            let item = (try? writePark(park, record: record, now: now)) ?? "?"
            return .parked(item: item, reason: park.reason)
        case .go(let record, var run):
            let unit = TransientUnit(name: run.unit, command: [selfPath, "task", "exec", "--id", record.id, "--run", String(run.run)],
                                     directory: record.spec.folder, environment: environment,
                                     maxSeconds: Self.unitSeconds(TaskRunner.deadline(record.spec, else: deadline)))
            let outcome = launcher.launch(unit)
            var after = record
            switch outcome {
            case .launched:
                run.phase = .launched
            case .failed(let why):
                run.phase = .launchFailed
                run.detail = why
                after.status = .failed
                after.reason = why
            case .timedOut:
                run.phase = .launchTimedOut
                run.detail = "systemd-run did not answer"
                after.status = .unknown
                after.reason = "its start timed out"
            }
            run.at = now
            after.at = now
            // Only over the row this start wrote: the unit's own `exec` may
            // have moved it on already, and a later line would undo that.
            let id = record.id, number = run.run, written = run, task = after
            try? ledger.update { snapshot -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: Void) in
                guard snapshot.runs[id]?.first(where: { $0.run == number })?.phase == .launching else { return ([], [], ()) }
                return (outcome == .launched ? [] : [task], [written], ())
            }
            switch outcome {
            case .launched: return .launched(run: run.run, unit: run.unit)
            case .failed(let why): return .launchFailed(why)
            case .timedOut: return .launchTimedOut
            }
        }
    }
}
