import Foundation
import LampBoardCore

/// Whether a run is tried again, and the retries whose time came (lane A). Nothing of it
/// starts anything while `RetrySwitch` is off (D242).
extension TaskExecutor {

    /// Called by `end`, before it writes: what the plan says of a run that did not end well.
    func planned(after event: RunState.Event, _ result: TaskResult?, run: Engine.Run, record: TaskRecord?, chain: [RetryPlan.Link], now: Date) -> RetryPlan.Verdict {
        RetryPlan.after(Self.ending(event, result), chain: chain, now: now, sample: dice(), notBefore: result?.failure?.resetsAt)
    }

    /// Called in the end's own write, once it has won: what was planned is written down.
    func retryEnded(_ tx: StoreTransaction, _ run: Engine.Run, verdict: RetryPlan.Verdict, successor: Engine.Run?, record: TaskRecord?, by: String) throws {
        try tx.note(run: run.id, kind: Self.retryKind(verdict, scheduled: successor != nil), by: by, payload: Self.payload(verdict))
    }

    /// What the Registro is told of an end, with what is said of its retry.
    func retryTold(_ events: [RegistroEvent], run: Engine.Run, record: TaskRecord?, result: TaskResult?, verdict: RetryPlan.Verdict?, scheduled: Bool, now: Date) -> [RegistroEvent] { events }

    /// Called in the launch's transaction: why a queued run waits; nil when it may go.
    func startHeld(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord) throws -> String? { nil }

    /// Called at each look, before what is queued is dispatched.
    func dueRetries(_ store: Store, now: Date) {
        if retriesOn(store) { promote(now: now) } else { unschedule(now: now) }
    }

    /// The scheduled runs whose time came, queued: each once.
    private func promote(now: Date) {
        _ = try? ledger.transact(now: now) { tx in
            for run in try tx.all(Engine.Run.self, where: "state = 'scheduled' AND notBefore <= ?", [.text(EngineRowCodec.stamp(now))], order: "notBefore, id") {
                _ = try tx.move(Engine.Run.self, run.id, seen: .scheduled, event: .due, by: "dispatcher") { $0.queuedAt = tx.at }
            }
        }
    }

    func retriesOn(_ store: Store) -> Bool { (try? store.read { RetrySwitch.isOn(word: try $0.setting(RetrySwitch.name), built: brakes) }) ?? false }

    static let retriesOffCode = "retries_off"

    /// Retries switched off: what was scheduled is cancelled, and what it carried
    /// waits for another cause, or the person.
    private func unschedule(now: Date) {
        guard let store = try? Store.open(paths), ((try? store.read { try $0.query("SELECT 1 FROM runs WHERE state = 'scheduled' LIMIT 1") }) ?? []).isEmpty == false else { return }
        _ = try? ledger.transact(now: now) { tx in
            for run in try tx.all(Engine.Run.self, where: "state = 'scheduled'") {
                guard try tx.move(Engine.Run.self, run.id, seen: .scheduled, event: .cancel, by: "dispatcher", change: {
                    $0.errorCode = Self.retriesOffCode
                    $0.endedAt = tx.at
                    $0.workStarted = false
                }).won != nil, var record = try tx.record(run.execution) else { continue }
                record.status = .failed
                record.reason = "retries are off"
                record.at = tx.at
                try tx.put(record)
            }
        }
    }

    static func retryKind(_ verdict: RetryPlan.Verdict, scheduled: Bool) -> String {
        switch verdict {
        case .retry: return scheduled ? "retry.scheduled" : "retry.off"
        case .exhausted: return "retry.exhausted"
        case .never: return "retry.never"
        }
    }

    static func payload(_ verdict: RetryPlan.Verdict) -> Engine.JSON {
        switch verdict {
        case .retry(let lane, let attempt, let max, let at):
            return .object(["lane": .string(lane.rawValue), "attempt": .number(Double(attempt)), "max": max == Int.max ? .null : .number(Double(max)),
                            "at": .string(EngineRowCodec.stamp(at))])
        case .exhausted(let lane, let attempts, let max):
            return .object(["lane": .string(lane.rawValue), "attempts": .number(Double(attempts)), "max": .number(Double(max))])
        case .never(let why): return .object(["why": .string(why)])
        }
    }

    /// How a run ended, for the plan of its retry.
    static func ending(_ event: RunState.Event, _ result: TaskResult?) -> RetryPlan.Ending {
        switch event {
        case .launchRefused: return .neverStarted
        case .provenDead, .interrupt: return .processLost
        case .cancel: return .stopped
        default: break
        }
        guard let failure = result?.failure else { return .other("it ended without saying why") }
        // What the person did not let run waits for their word, never for a clock (D262).
        if failure.cause == TaskExecutor.notAllowed { return .needsAction(failure.detail) }
        switch failure.code {
        case .busy, .connection, .killed: return .transient
        case .couldNotStart: return .neverStarted
        case .quota: return .quota(resetsAt: failure.resetsAt)
        case .maxTurns: return .maxTurns
        case .loginRequired, .accountAction, .quotaAction, .modelQuota, .networkAction, .modelNotFound, .maxBudget, .refusal, .denied, .imageProcessing,
             .invalidRequest, .configuration, .overBudget: return .needsAction(failure.detail)
        case .some: return .other(failure.detail)
        case nil: break
        }
        switch failure.category {
        case .transient: return .transient
        case .quotaExhausted: return .quota(resetsAt: failure.resetsAt)
        case .maxTurns: return .maxTurns
        case .loginRequired, .modelNotFound, .refusal, .imageProcessing: return .needsAction(failure.detail)
        case .unknownSession, .other: return .other(failure.detail)
        }
    }
}

extension StoreTransaction {
    /// The run and those it follows, oldest first.
    func chain(_ run: Engine.Run) throws -> [Engine.Run] {
        var out = [run]
        var seen: Set<String> = [run.id]
        while let before = out.first?.predecessor, seen.insert(before).inserted, let row = try get(Engine.Run.self, before) { out.insert(row, at: 0) }
        return out
    }
}
