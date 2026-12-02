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
            if SkillTrials.trial(paths, task: record.id) != nil {
                // A try of a skill ends with its run (T-S14): what it met is the try's own, never a card, a hold or a wake.
                after.status = result.outcome == .pass ? .done : .failed
                after.reason = result.failure?.detail
            } else {
                registro += standing(&after, result: result, created: effects.created, state: effects.state, now: now)
                registro += failureEvents(result, record: after, failed: after.status == .failed, state: effects.state, now: now)
            }
        }
        // Why it ended, what it moved, and how long it was given (E-E19, E-E26).
        // What it put on its items is what it did, though it said nothing (A-W15).
        let made = (try? Store.open(paths, now: { now }).read { try ProductDesk.made(by: run.id, $0).count }) ?? 0
        var evidence = ended(result, record: after, waits: after.status == .deferred, items: effects.created.count, made: made,
                             stopBy: settling.stopRequestedAt != nil ? settling.stopBy ?? "?" : capped != nil ? RunEvidence.budget : nil)
        // A Stop somebody asked for by name: the row knows who.
        if let by = settling.stopBy, evidence.stoppedBy == nil { evidence.stopReason = RunStopReason.infer(outcome: result.outcome, code: result.failure?.code, stopBy: by) }
        if !evidence.isEmpty { _ = try? Store.open(paths, now: { now }).write { try $0.save(evidence, run: run.id) } }
        let cancellation = event == .cancel || event == .interrupt ? Self.cancellation(settling, result, interrupted: event == .interrupt, now: now) : nil
        if SkillTrials.trial(paths, task: record.id) != nil {
            SkillTrials(paths: paths, executor: { nil }, now: { now }).ended(task: record.id, result: result, stopped: event == .cancel)
        }
        if capped != nil { _ = try? Store.open(paths, now: { now }).write { try BudgetBook($0).carriedByWakes(run.id) } }
        let outcome = end(settling, seen: .settling, event: event, by: by, record: after, result: result, registro: registro, now: now) { row in
            row.outcome = result.outcome
            row.failure = result.failure
            // The machine's shutdown: its stamp, which no failure of the run's own overrides (E-R12).
            row.errorCode = event == .interrupt ? RunCancellation.shutdownCode : result.failure?.code?.rawValue
            row.errorFamily = result.failure?.family.rawValue
            row.cause = result.failure?.cause
            row.session = result.session
            row.tokens = result.tokens
            row.costUsd = result.costUsd
            row.items = effects.created
            row.liveness = evidence.liveness?.state.rawValue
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
        // The role, as Paperclip settles its agent after a run: in error, or idle again (T-L20).
        if outcome?.won != nil, let team = record.team, SkillTrials.trial(paths, task: record.id) == nil { settleRole(team, result, event: event, now: now) }
        return outcome?.won != nil
    }

    /// Something of the run's that anybody can see: what it answered with, and what
    /// its role wrote in the Registro while it ran (E-W20).
    func noteProgress(_ run: Engine.Run, _ effects: Effects, now: Date) {
        let left = effects.events.filter { if case .relinked = $0.change { return false }; return true }.count
        let wrote = run.role.map { role in
            effects.state.all.contains { entry in
                // From its launch: a quick run writes before lampd has marked it started, and the run
                // in hand here may be the one read before its start was written.
                guard entry.item.owner.project == run.project else { return false }
                let from = run.launchedAt ?? run.startedAt ?? run.createdAt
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
        // A try of a skill (T-S14) writes nothing in the Registro: what it said is the try's own.
        let hidden = SkillTrials.trial(paths, task: record.id) != nil
        var events = hidden ? [] : Self.items(result, record: record, run: run.n, teams: teams).map { RegistroEvent(at: now, .created($0)) }
        if let team = record.team, let config = teams.projects[team.project] {
            // The director's word, as before; a manager's on what was passed up to it (T-C15).
            let line = Escalations(paths: paths, teams: teams)
            let notes = Self.directorNotes(result.text, project: team.project, state: state)
                .filter { change in config.director == team.role || (Self.noted(change).flatMap { state[$0] }.map { line.isFor(team.role, $0, now: now) } ?? false) }
            events += notes.map { RegistroEvent(at: now, $0) }
        }
        if let old = record.rotatedFrom ?? result.run?.replacedSession, let new = result.session, new != old {
            events.append(RegistroEvent(at: now, .relinked(from: old, to: new)))
        }
        events.forEach { state.apply($0) }
        let created: [String] = events.compactMap {
            guard case .created(let item) = $0.change else { return nil }
            if state[item.id] != nil { return item.id }
            // The net read this turn first, and the person may have answered it since.
            if let key = item.idempotencyKey, let written = state.written(under: key) { return written.entry.item.id }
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
        // What it leaves in its folder is read while it is still its own.
        folderLeft(run, now: now)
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
            // The words its agent's start was refused with (E-R7). A launcher that refused it (systemd)
            // is the machine's passing fault, and keeps the preparation's pace (E-T12).
            let verdict = well ? nil : planned(after: event, result, run: run, record: record, chain: before.chain, refusal: result?.failure?.detail, now: now)
            if case .retry(let lane, let attempt, _, let at)? = verdict, RetrySwitch.isOn(word: before.retries, built: brakes) {
                let next = Engine.Run(execution: run.execution, n: before.last + 1, project: run.project, role: run.role, state: .scheduled, lane: lane,
                                      attempt: attempt, notBefore: at, predecessor: run.id, unit: run.unit, account: run.account, at: now)
                out.successor = next
                out.execution?.status = TaskRecord.Status.ready.rawValue
                out.execution?.reason = "tried again at \(EngineRowCodec.stamp(at)): \(result?.failure?.detail ?? run.detail ?? event.rawValue)"
            }
            out.registro = retryTold(registro + (try store.read { tx in
                try WakeDesk(paths: paths).endings(tx, run: run, session: result?.session, well: well, why: result?.failure?.detail, now: now)
            }), run: run, record: record, result: result, verdict: verdict, scheduled: out.successor != nil, now: now)
            let decision = out.session.map { Self.decision($0, before: before.session) }
            WorkFault.reach(.ended)
            let outcome = try store.end(out, change: { row in
                change(&row)
                if let decision { row.sessionDecision = decision }
            }, also: { tx, row in
                try CheckoutDesk(paths: paths).ended(tx, row, well: well)
                if let verdict { try retryEnded(tx, row, verdict: verdict, successor: out.successor, record: record, by: by) }
            })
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
            chain = try tx.chain(run).map { RetryPlan.Link(lane: $0.lane, attempt: $0.attempt, at: $0.createdAt, refusal: $0.failure?.detail) }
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

}
