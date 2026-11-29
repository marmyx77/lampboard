import Foundation
import LampBoardCore

/// The end of a run: everything it leaves, in one transaction (`Store.end`).
extension TaskExecutor {

    /// A run whose process is gone and whose result is at hand.
    @discardableResult
    func finish(_ run: Engine.Run, _ record: TaskRecord, _ result: TaskResult, interrupted: Bool = false, now: Date, by: String = "exec") -> Bool {
        guard let settling = exited(run, now: now) else { return false }
        WorkFault.reach(.exited)
        // A run its cap stopped did not fail, and did not end by itself.
        let capped = settling.stopRequestedAt == nil && result.outcome != .pass ? stoppedByBudget(run.id) : nil
        let event = Self.event(result, stopped: settling.stopRequestedAt != nil || capped != nil, interrupted: interrupted)
        let effects = self.effects(of: result, record: record, run: run, now: now)
        noteProgress(run, effects, now: now)
        // The task's own words, not what this run was given to read.
        var after = ((try? Store.open(paths).read { try $0.record(record.id) }) ?? nil) ?? record
        after.rotatedFrom = record.rotatedFrom
        after.at = now
        var registro = effects.events
        switch event {
        case .cancel:
            after.status = .suspended
            after.reason = capped ?? "stopped\(settling.stopBy.map { " by \($0)" } ?? "")\(settling.stopReason.map { ": \($0)" } ?? "")"
        case .interrupt:
            after.status = .unknown
            after.reason = "the machine was shutting down"
        default:
            registro += standing(&after, result: result, created: effects.created, state: effects.state, now: now)
            registro += failureEvents(result, record: after, failed: after.status == .failed, state: effects.state, now: now)
        }
        if let evidence = result.run { _ = try? Store.open(paths, now: { now }).write { try $0.save(evidence, run: run.id) } }
        let cancellation = event == .cancel || event == .interrupt ? Self.cancellation(settling, result, interrupted: event == .interrupt, now: now) : nil
        if capped != nil { _ = try? Store.open(paths, now: { now }).write { try BudgetBook($0).carriedByWakes(run.id) } }
        let outcome = end(settling, seen: .settling, event: event, by: by, record: after, result: result, registro: registro, now: now) { row in
            row.outcome = result.outcome
            row.failure = result.failure
            row.errorCode = result.failure?.code?.rawValue
            row.errorFamily = result.failure?.family.rawValue
            row.cause = result.failure?.cause
            row.session = result.session
            row.tokens = result.tokens
            row.costUsd = result.costUsd
            row.items = effects.created
            row.workStarted = row.workStarted ?? (result.session != nil || result.tokens.total > 0 ? true : nil)
            if let capped {
                row.stopRequestedAt = now
                row.stopBy = BudgetBook.stopBy
                row.stopSource = "exec"
                row.stopReason = capped
                row.cause = "asked"
            } else if let by = result.run?.stoppedBy, row.stopRequestedAt == nil {
                // Past its own budget of tokens: said where a Stop says who asked.
                row.stopRequestedAt = now
                row.stopBy = by
                row.stopSource = "exec"
                row.stopReason = result.failure?.detail
            } else if let cancellation {
                // What was asked stays as it was asked.
                if row.stopRequestedAt == nil {
                    row.stopSource = cancellation.source.rawValue
                    row.stopReason = cancellation.reason
                }
                row.cause = cancellation.expected ? "asked" : "unexpected"
            }
        }
        return outcome?.won != nil
    }

    /// Something of the run's that anybody can see: what it answered with, and what
    /// its role wrote in the Registro while it ran (E-W20).
    func noteProgress(_ run: Engine.Run, _ effects: Effects, now: Date) {
        let left = effects.events.filter { if case .relinked = $0.change { return false }; return true }.count
        let wrote = run.role.map { role in
            effects.state.all.contains { entry in
                guard entry.item.owner.project == run.project, let from = run.startedAt else { return false }
                return (entry.item.author == role && entry.openedAt >= from) || (entry.settledBy == role && (entry.settledAt ?? .distantPast) >= from)
                    || (entry.item.owner.role == role && (entry.wroteBackAt ?? .distantPast) >= from)
            }
        } ?? false
        guard left > 0 || wrote else { return }
        _ = try? Store.open(paths, now: { now }).write { tx in
            try tx.note(run: run.id, kind: StoreTransaction.progressKind, sourceEvent: "progress", by: "exec", payload: .object(["left": .number(Double(left))]))
        }
    }

    /// Which end a result is. A Stop written before the end is a cancel, whatever the
    /// run said in its last moment: its tokens are kept, its wakes go back.
    static func event(_ result: TaskResult, stopped: Bool, interrupted: Bool) -> RunState.Event {
        if stopped { return .cancel }
        if result.outcome == .pass { return .succeed }
        return interrupted ? .interrupt : .fail
    }

    static func cancellation(_ run: Engine.Run, _ result: TaskResult, interrupted: Bool, now: Date) -> RunCancellation {
        let asked = run.stopRequestedAt.map { at in
            RunCancellation(source: run.stopSource.flatMap(RunCancellation.Source.init) ?? .controlPlane, expected: true,
                            initiator: run.stopSource == RunCancellation.Source.operator.rawValue ? .user : .system,
                            by: run.stopBy, reason: run.stopReason ?? "Stop", at: at)
        }
        return .settle(previous: asked, .init(errorCode: interrupted ? RunCancellation.shutdownCode : nil, detail: result.failure?.detail), at: now)
    }

    // MARK: what it leaves

    struct Effects {
        var events: [RegistroEvent]
        var created: [String]
        /// The Registro as it will be once they are written.
        var state: RegistroState
    }

    /// What the run's answer writes in the Registro, and the items it comes to.
    func effects(of result: TaskResult, record: TaskRecord, run: Engine.Run, now: Date) -> Effects {
        let teams = TeamsConfig.load(paths.teamsFile)
        var state = RegistroStore(paths: paths).state()
        var events = Self.items(result, record: record, run: run.n, teams: teams).map { RegistroEvent(at: now, .created($0)) }
        if let team = record.team, teams.projects[team.project]?.director == team.role {
            events += Self.directorNotes(result.text, project: team.project, state: state).map { RegistroEvent(at: now, $0) }
        }
        if let old = record.rotatedFrom ?? result.run?.replacedSession, let new = result.session, new != old {
            events.append(RegistroEvent(at: now, .relinked(from: old, to: new)))
        }
        events.forEach { state.apply($0) }
        let created: [String] = events.compactMap {
            guard case .created(let item) = $0.change else { return nil }
            if state[item.id] != nil { return item.id }
            return state.all.first { $0.isOpen && $0.item.identityKey != nil && $0.item.identityKey == item.identityKey }?.item.id
        }
        return Effects(events: events, created: created, state: state)
    }

    /// Where the task stands after it, and what a hold writes.
    func standing(_ after: inout TaskRecord, result: TaskResult, created: [String], state: RegistroState, now: Date) -> [RegistroEvent] {
        if let why = ExecutorCaps.over(settings, usd: result.costUsd, tokens: result.tokens.total) {
            after.status = .suspended
            after.reason = why
            return [RegistroEvent(at: now, .created(parkItem(.init(kind: .blocked, reason: why, resumesAt: nil), record: after, now: now)))]
        }
        if let (why, item) = result.failure.flatMap({ hold($0, record: after, now: now) }) {
            after.status = .suspended
            after.reason = why
            return [RegistroEvent(at: now, .created(item))]
        }
        let waits = created.filter { id in
            guard let kind = state[id]?.item.kind else { return false }
            return kind == .question || kind == .onlyYou || kind == .blocked
        }
        if !waits.isEmpty {
            after.status = .deferred
            after.waitingOn = waits
            after.reason = "waits on the person"
        } else {
            after.status = result.outcome == .pass ? .done : .failed
            after.reason = result.failure?.detail
        }
        return []
    }

    // MARK: the one transaction

    /// The end, as one: the run, its task, the session for the next, its wakes, its
    /// successor, and what the Registro is told. The one that lost writes nothing else.
    @discardableResult
    func end(_ run: Engine.Run, seen: RunState, event: RunState.Event, by: String, record: TaskRecord?, result: TaskResult?,
             registro: [RegistroEvent] = [], now: Date, change: (inout Engine.Run) -> Void = { _ in }) -> MoveOutcome<Engine.Run>? {
        guard let store = try? Store.open(paths, now: { now }) else { return nil }
        do {
            let well = event == .succeed
            var out = RunEnd(run: run.id, seen: seen, event: event, by: by)
            let before = try store.read { tx in try Before(tx, run) }
            if let record {
                out.execution = before.execution.map { row in Self.execution(row, as: record, now: now) }
            }
            if let result, let record {
                out.session = Self.session(record, result, succeeded: well, kept: before.session, run: run, now: now)
            }
            out.delivered = well ? before.claimed : []
            out.returned = well ? [] : before.claimed
            if let result, let receipt = RunReceiptReading.result(Data(TaskContract.json(result).utf8), account: try store.read({ try CostAccounts.billing($0, account: run.account) })),
               receipt.complete || (receipt.tokens?.total ?? 0) > 0 || receipt.knownMicroUsd != nil {
                out.costs = RunCosts.forEnd(run: run, execution: before.execution, receipt: receipt, endedAt: now, now: now)
            }
            out.answers = try store.read { try DeliveryDesk.carried($0, wakes: before.claimed, well: well) }
            let verdict = well ? nil : RetryPlan.after(Self.ending(event, result), chain: before.chain, now: now, sample: dice(),
                                                       notBefore: result?.failure?.resetsAt)
            if case .retry(let lane, let attempt, _, let at)? = verdict, RetrySwitch.isOn(word: before.retries, built: brakes) {
                let next = Engine.Run(execution: run.execution, n: before.last + 1, project: run.project, role: run.role, state: .scheduled, lane: lane,
                                      attempt: attempt, notBefore: at, predecessor: run.id, unit: run.unit, account: run.account, at: now)
                out.successor = next
                out.execution?.status = TaskRecord.Status.ready.rawValue
                out.execution?.reason = "tried again at \(EngineRowCodec.stamp(at)): \(result?.failure?.detail ?? run.detail ?? event.rawValue)"
            }
            out.registro = registro + (try store.read { tx in
                try WakeDesk(paths: paths).endings(tx, run: run, session: result?.session, well: well, why: result?.failure?.detail, now: now)
            })
            let decision = out.session.map { Self.decision($0, before: before.session) }
            WorkFault.reach(.ended)
            let outcome = try store.end(out) { row in
                change(&row)
                if let decision { row.sessionDecision = decision }
            }
            if outcome.won != nil, let verdict {
                _ = try? store.write { tx in
                    try tx.note(run: run.id, kind: Self.retryKind(verdict, scheduled: out.successor != nil), by: by, payload: Self.payload(verdict))
                }
            }
            return outcome
        } catch {
            FileHandle.standardError.write(Data("lampd: the end of \(run.id) was not written: \(error)\n".utf8))
            return nil
        }
    }

    /// What the end reads before it writes.
    private struct Before {
        var execution: Engine.Execution?
        var session: Engine.Session?
        var claimed: [String]
        var chain: [RetryPlan.Link]
        var last: Int
        var retries: String?

        init(_ tx: StoreTransaction, _ run: Engine.Run) throws {
            execution = try tx.get(Engine.Execution.self, run.execution)
            session = try execution.flatMap { try tx.get(Engine.Session.self, TaskExecutor.scope($0)) }
            claimed = try tx.all(Engine.Wake.self, where: "run = ? AND state = 'claimed'", [.text(run.id)], order: "requestedAt, id").map(\.id)
            chain = try tx.chain(run).map { RetryPlan.Link(lane: $0.lane, attempt: $0.attempt, at: $0.createdAt) }
            last = try tx.query("SELECT max(n) AS n FROM runs WHERE execution = ?", [.text(run.execution)]).first?["n"]?.int ?? run.n
            retries = try tx.setting(RetrySwitch.name)
        }
    }

    static func execution(_ row: Engine.Execution, as record: TaskRecord, now: Date) -> Engine.Execution {
        var row = row
        row.status = record.status.rawValue
        row.reason = record.reason
        row.waitingOn = record.waitingOn
        row.version += 1
        row.updatedAt = now
        return row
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
