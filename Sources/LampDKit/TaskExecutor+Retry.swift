import Foundation
import LampBoardCore

/// Whether a run is tried again, and the retries whose time came (lane A). Nothing of it
/// starts anything while `RetrySwitch` is off (D242).
extension TaskExecutor {

    /// Called by `end`, before it writes: what the plan says of a run that did not end well.
    /// - Parameter refusal: what it ended with, in its own words.
    func planned(after event: RunState.Event, _ result: TaskResult?, run: Engine.Run, record: TaskRecord?, chain: [RetryPlan.Link], refusal: String? = nil, now: Date) -> RetryPlan.Verdict {
        // Its folder is not one to run in: the same start is refused the same way (lane D).
        if event == .launchRefused, folderRefused(run) { return .never("its folder is refused") }
        // A try of a skill ends with its run, well or not: the person tries again (T-S14, the collaudo's red of 02/12).
        if let record, SkillTrials.trial(paths, task: record.id) != nil { return .never("a skill's try ends with its run") }
        let never = run.startedAt == nil || run.workStarted == false
        // A run that ended only because its machine did spends no try of its own; one whose
        // process died on this same boot did fail (E-R12).
        let restart = ProcessLoss.endedByRestart(state: event == .interrupt ? .interrupted : .failed, code: "process_lost", diagnostic: [:], runBoot: run.bootId, boot: bootId)
        return RetryPlan.after(Self.ending(event, result, workNeverStarted: never, restart: restart, now: now), chain: chain, now: now, sample: dice(), notBefore: result?.failure?.resetsAt,
                              refusal: refusal)
    }

    /// Called in the end's own write, once it has won: what was decided, and the successor
    /// looked at again against everything that started meanwhile (E-T4, E-T9).
    func retryEnded(_ tx: StoreTransaction, _ run: Engine.Run, verdict: RetryPlan.Verdict, successor: Engine.Run?, record: TaskRecord?, by: String) throws {
        guard let successor else {
            try tx.note(run: run.id, kind: Self.retryKind(verdict, scheduled: false), by: by, payload: Self.payload(verdict))
            return
        }
        // One successor: whoever has the place already keeps it.
        if let other = try tx.all(Engine.Run.self, where: "predecessor = ? AND id <> ? AND state NOT IN ('cancelled')", [.text(run.id), .text(successor.id)]).first {
            try takeBack(tx, successor, code: "retry_superseded", why: "\(other.id) follows it already", by: by)
            return
        }
        try tx.note(run: run.id, kind: Self.retryKind(verdict, scheduled: true), by: by, payload: Self.payload(verdict))
        guard case .refused(let until, _) = RetryAllowance.underCap(try RetryDesk.starts(tx, like: successor, now: tx.at), now: tx.at),
              until > successor.notBefore ?? .distantPast else { return }
        try tx.query("UPDATE runs SET notBefore = ? WHERE id = ?", [.text(EngineRowCodec.stamp(until)), .text(successor.id)])
        try tx.note(run: successor.id, kind: "retry.capped", by: by, payload: .object(["until": .string(EngineRowCodec.stamp(until))]))
    }

    /// Called at each look, before what is queued is dispatched.
    func dueRetries(_ store: Store, now: Date) {
        finishStops(store, now: now)
        releaseLimits(store, now: now)
        closeLimitCards(store, now: now)
        AttentionDesk(paths: paths).look(store, now: now)
        _ = try? Store.open(paths, now: { now }).write { try RetryDesk.turn($0, now: now) }
        if retriesOn(store) { promote(now: now) } else { unschedule(now: now) }
    }

    /// At each look no more than this (E-T5).
    static let duePerLook = 50

    /// The scheduled runs whose time came, in the order of their times, queued: each once,
    /// and only what may still go (E-T5).
    private func promote(now: Date) {
        let state = RegistroStore(paths: paths).state()
        _ = try? ledger.transact(now: now) { tx in
            for run in try tx.all(Engine.Run.self, where: "state = 'scheduled' AND notBefore <= ?", [.text(EngineRowCodec.stamp(now))],
                                  order: "notBefore, id LIMIT \(Self.duePerLook)") {
                switch try gate(tx, run, state: state, now: now) {
                case .allowed: _ = try tx.move(Engine.Run.self, run.id, seen: .scheduled, event: .due, by: "dispatcher") { $0.queuedAt = tx.at }
                // It passes: queued, it waits for its turn as any other.
                case .refused(let code, _) where code.passes: _ = try tx.move(Engine.Run.self, run.id, seen: .scheduled, event: .due, by: "dispatcher") { $0.queuedAt = tx.at }
                case .refused(let code, let why): try takeBack(tx, run, code: code.rawValue, why: why, by: "dispatcher")
                }
            }
        }
    }

    /// What is true of a retry whose time came.
    private func gate(_ tx: StoreTransaction, _ run: Engine.Run, state: RegistroState, now: Date) throws -> RetryGate.Answer {
        guard let record = try tx.record(run.execution) else { return .refused(.itemNotFound, "its task's line cannot be read") }
        var facts = RetryGate.Facts(run: run.id, role: run.role ?? run.execution, item: run.execution)
        facts.kind = run.lane == .maxTurns ? .maxTurns : run.lane == .quota ? .accountWait : .other
        // The engine has one run open of an execution: the lock is its own row's.
        facts.enforceLock = false
        facts.status = record.status == .done ? "done" : record.status == .ready ? "in_progress" : "blocked"
        if let project = run.project, let role = run.role, let why = try tx.notInvokable(.init(project: project, role: role)) { return .refused(.notInvokable, why) }
        let wakes = try WakeDesk.wakes(tx, of: run.id, [.queued])
        if !wakes.isEmpty, wakes.allSatisfy({ settled($0, state) }) { facts.status = "done" }
        if run.lane == .quota, case .no(let why) = LimitResume.decide(try resume(tx, run), now: now), why == .budgetUsed || why == .resetStale {
            return .refused(.terminal, "not resumed: \(why.words)")
        }
        return RetryGate.decide(facts)
    }

    /// An item withdrawn or closed while its retry counted down asks for nothing any more.
    private func settled(_ wake: Engine.Wake, _ state: RegistroState) -> Bool {
        guard [.itemBlocked, .problemBroken].contains(WakeDesk.reason(wake)), let entry = wake.item.flatMap({ state[$0] }) else { return false }
        return !entry.isOpen
    }

    private func resume(_ tx: StoreTransaction, _ run: Engine.Run) throws -> LimitResume.Facts {
        let before = try run.predecessor.flatMap { try tx.get(Engine.Run.self, $0) }
        var facts = LimitResume.Facts(resetsAt: run.notBefore, observedAt: before?.endedAt ?? run.createdAt)
        facts.resumes = try tx.chain(run).dropLast().filter { $0.lane == .quota }.count
        return facts
    }

    /// A run that had not started, cancelled; what it carried waits for another cause, or the person.
    private func takeBack(_ tx: StoreTransaction, _ run: Engine.Run, code: String, why: String, by: String) throws {
        let wakes = try WakeDesk.wakes(tx, of: run.id, [.queued])
        guard try tx.move(Engine.Run.self, run.id, seen: .scheduled, event: .cancel, by: by, change: {
            $0.errorCode = code
            $0.detail = why
            $0.endedAt = tx.at
            $0.workStarted = false
        }).won != nil else { return }
        for wake in wakes { try WakeDesk.hold(tx, wake, .retryOff) }
        guard var record = try tx.record(run.execution), record.status == .ready else { return }
        record.status = .failed
        record.reason = why
        record.at = tx.at
        try tx.put(record)
    }

    /// A Stop written by a process that died before it asked the unit: asked again (E-X6).
    private func finishStops(_ store: Store, now: Date) {
        let stopping = (try? store.read { try $0.all(Engine.Run.self, where: "state = 'stopping' AND updatedAt < ?", [.text(EngineRowCodec.stamp(now.addingTimeInterval(-Self.stopAgain)))]) }) ?? []
        for run in stopping where run.unit != Self.externalUnit {
            guard case .active(let there) = control.state(run.unit), run.invocation == nil || there == nil || there == run.invocation else { continue }
            _ = control.stop(run.unit)
        }
    }

    /// Past the grace a unit is given to end by itself.
    static let stopAgain: TimeInterval = TransientUnit.stopSeconds + 30

    /// Called in the launch's own transaction, after every other gate: why a run waits for its turn.
    func startHeld(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord) throws -> String? {
        if let why = Concurrency.full(try RetryDesk.counts(tx, run, record)) { return why }
        // A rate limit that said when it resets holds every run on the account until then, the
        // person's too: started now it would only meet it again. Then it goes (red 3, 2087e03e).
        if let until = try LimitDesk.rateLimit(tx, account: run.account, now: tx.at) { return LimitDesk.rateWords(until) }
        guard try RetryDesk.isAutomatic(tx, run) else { return nil }
        // D329, red 3: the person's word inside it (their answer, decision, assignment, comment): the role
        // goes now. The hour's cap, its spacing and the brake are for what starts by itself alone.
        if try RetryDesk.carriesPersonsWord(tx, run) { return nil }
        if let limit = try LimitDesk.limit(tx, account: run.account, model: record.spec.model, now: tx.at) { return AccountLimit.words(limit) }
        let repair = try RetryDesk.isRepair(tx, run) || RetryDesk.isRepeat(tx, run)
        let card = try RetryDesk.isCardStart(tx, run)
        // D410, red 6: whatever road asked for it (a retry lane, recovery, a card lampd wrote, a limit's
        // reset), a repair of failed work starts only while retries are on, or for the person's word.
        // A role's own card about its failed work is D329's to say (it wakes its role), not a repair of lampd's.
        if try RetryDesk.isOnlyRepair(tx, run), try !RetryDesk.personWaits(tx, run), !RetrySwitch.isOn(word: try tx.setting(RetrySwitch.name), built: brakes) { throw Held.retriesOff }
        // What nothing scheduled is counted here: recovery's, an agent's, a role's cards' (E-T9, D329).
        // The person's word waiting behind it: the role goes now, and the word after it (D329).
        // Below the hour's cap, 2, 4, 8, then 15 minutes after the piece of work's last start by itself (E-R6, red 11).
        if let why = try Self.spaced(tx, run) { return why }
        if repair {
            let since: SQLValue = .text(EngineRowCodec.stamp(tx.at.addingTimeInterval(-60)))
            let minute = try tx.all(Engine.Run.self, where: "launchedAt > ? AND id <> ?", [since, .text(run.id)]).filter { try RetryDesk.isRepair(tx, $0) }.compactMap(\.launchedAt)
            if case .refused(let until, _) = RetryAllowance.machine(minute, now: tx.at) {
                return "\(RetryAllowance.perMinute) repairs started in the last minute: from \(ISO8601DateFormatter().string(from: until))"
            }
        }
        if let why = try RetryDesk.brakeHolds(tx, run) { return why }
        if repair { try tx.note(run: run.id, kind: RetryDesk.repairKind, sourceEvent: RetryDesk.repairKind, by: "dispatcher") }
        if card { try tx.note(run: run.id, kind: RetryDesk.cardKind, sourceEvent: RetryDesk.cardKind, by: "dispatcher") }
        try tx.note(run: run.id, kind: RetryDesk.automaticKind, sourceEvent: RetryDesk.automaticKind, by: "dispatcher")
        return nil
    }

    /// A run that starts by itself, a repair or a card's, refused now by the spacing or the hour's cap: why.
    /// Their word inside it lets it go (D329); so does their word waiting behind it, unless `alone`: asked
    /// whether it holds the role's slot, it is braked whatever waits, since what waits gets a run of its own.
    static func spaced(_ tx: StoreTransaction, _ run: Engine.Run, alone: Bool = false) throws -> String? {
        guard try RetryDesk.isAutomatic(tx, run), try !RetryDesk.carriesPersonsWord(tx, run) else { return nil }
        let repair = try RetryDesk.isRepair(tx, run) || RetryDesk.isRepeat(tx, run)
        let card = try RetryDesk.isCardStart(tx, run)
        guard repair || card, run.lane == nil, try alone || !RetryDesk.personWaits(tx, run),
              case .refused(let until, let capped) = allowance(repair: try repair && !RetryDesk.isLadder(tx, run), try RetryDesk.starts(tx, like: run, now: tx.at), now: tx.at)
        else { return nil }
        let at = ISO8601DateFormatter().string(from: until)
        return capped ? "started by itself \(RetryAllowance.cap) times in an hour: again from \(at)" : "started by itself a moment ago: again from \(at), later each time"
    }

    /// A repair of failed work is spaced, 2, 4, 8, 15 minutes (theirs' continuation); a card's start only counted under the cap.
    static func allowance(repair: Bool, _ starts: [Date], now: Date) -> RetryAllowance.Answer {
        repair ? RetryAllowance.continuation(starts, now: now) : RetryAllowance.underCap(starts, now: now)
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

    /// A full disk, a start too long for the machine, a disk that is read only.
    /// What a disk that cannot hold a run says: errno's names and their words, SQLite's.
    static let storage = ["ENOSPC", "No space left on device", "EROFS", "Read-only file system", "EDQUOT", "Disk quota exceeded", "database or disk is full"]
    static let noUse = ["ENOSPC", "No space left on device", "E2BIG", "Argument list too long", "EROFS", "EDQUOT"]

    /// How a run ended, for the plan of its retry.
    /// - Parameter restart: the machine was started again under it (`ProcessLoss.endedByRestart`):
    ///   its continuation is the restart lane's; else a process lost is a failure, and charged.
    static func ending(_ event: RunState.Event, _ result: TaskResult?, workNeverStarted: Bool = false, restart: Bool = true, now: Date = Date()) -> RetryPlan.Ending {
        switch event {
        case .launchRefused: return .neverStarted
        case .interrupt: return .processLost
        case .provenDead: return restart ? .processLost : .transient
        case .cancel: return .stopped
        default: break
        }
        guard let failure = result?.failure else { return .other("it ended without saying why") }
        // What the person did not let run waits for their word, never for a clock (D262).
        if failure.cause == TaskExecutor.notAllowed { return .needsAction(failure.detail) }
        // The machine's disk, full or read-only: a wait of its own, never a failure nor a start retried as one (E-T18).
        if storage.contains(where: { failure.detail.contains($0) || failure.cause == $0 }) { return .storage }
        // Nothing to wait for: the same start fails the same way (E-T7).
        if failure.code == .couldNotStart, let no = noUse.first(where: { failure.detail.contains($0) || failure.cause == $0 }) { return .needsAction("\(failure.detail) (\(no))") }
        // A window that nobody said the reset of comes back all the same (E-L3).
        if case .resets(let at, _) = AccountLimit.read(failure, observedAt: now) { return .quota(resetsAt: at.addingTimeInterval(AccountLimit.afterReset)) }
        switch failure.code {
        // Nothing was asked of the provider: it spends no failure.
        case .connection where workNeverStarted: return .neverStarted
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
