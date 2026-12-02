// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495:
// server/src/modules/wake-queue, the release of a run with nothing promoted behind it
// (`decideReleaseRecovery`, `ReleasePolicy` here); server/src/services/recovery/
// run-liveness-continuations.ts and the missing-comment retry of server/src/services/
// heartbeat/run-lifecycle.ts, their callers. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: looked at once after the end, in a transaction of its own that a killed process
// leaves undone whole. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// What a run's end asks for, each run once (E-W12, E-R10, E-R15, E-R17).
extension RecoveryDesk {

    struct Ended {
        var run: Engine.Run
        var record: TaskRecord
        var wakes: [Engine.Wake]
        var successor: Bool
    }

    /// The ended runs nobody looked at yet, oldest first.
    private func unlooked(_ store: Store, now: Date) -> [Ended] {
        (try? store.read { tx in
            try tx.all(Engine.Run.self, where: "state IN ('succeeded', 'failed', 'timed_out', 'interrupted', 'cancelled') AND endedAt > ? AND unit <> ? AND NOT EXISTS (SELECT 1 FROM recoveryRuns l WHERE l.run = runs.id)",
                       [.text(EngineRowCodec.stamp(now.addingTimeInterval(-Self.endsWindow))), .text(TaskExecutor.externalUnit)], order: "endedAt, id").compactMap { run in
                guard let record = try tx.record(run.execution) else { return nil }
                let successor = try !tx.query("SELECT 1 FROM runs WHERE predecessor = ? LIMIT 1", [.text(run.id)]).isEmpty
                return Ended(run: run, record: record, wakes: try Self.read(by: run, tx), successor: successor)
            }
        }) ?? []
    }

    func ends(executor: TaskExecutor, enabled: Set<String>, teams: TeamsConfig, on: Bool, now: Date) {
        guard let store = try? Store.open(paths) else { return }
        let ended = unlooked(store, now: now)
        guard !ended.isEmpty else { return }
        let state = RegistroStore(paths: paths).state()
        for one in ended {
            let team = one.record.team.flatMap { teams.projects[$0.project] }
            let mine = one.record.team.map { enabled.contains($0.project) } ?? true
            let asked = judge(one, executor: executor, team: team, state: state, on: on && mine, now: now)
            RecoveryFault.reach(.recoveryJudged)
            guard asked else { continue }
            if let ref = one.record.team, let team { admit(project: ref.project, role: ref.role, team: team, executor: executor, now: now) }
            else if one.record.team == nil { _ = executor.wakeTask(one.record, scope: .task(one.record), asked: [], now: now) }
        }
    }

    /// The brake holds what this look would start: the look is undone, and made again later.
    private struct HeldBack: Error {}

    private enum Judged { case later, nothing(String), wake(Engine.Wake, String, after: Date? = nil), card(RecoveryAction.Cause, why: String?, attempts: Int, verdict: String) }

    /// - Returns: whether a wake was asked for.
    private func judge(_ one: Ended, executor: TaskExecutor, team: TeamsConfig.Team?, state: RegistroState, on: Bool, now: Date) -> Bool {
        let budget = one.record.team.map { TaskExecutor.budgetBlocks(paths, project: $0.project, role: $0.role, account: TaskExecutor.accountKey(one.record.spec)) != nil } ?? false
        let stopped = RegistroSwitches(paths: paths).stopped(project: TaskExecutor.project(one.record))
        let gone = gone(one.run.id, executor)
        let item = one.wakes.compactMap(\.item).first ?? one.record.id
        let note = on && one.run.state != .succeeded && !one.successor ? cutNote(run: one.run.id, state: state) : nil
        return (try? TaskLedger(paths: paths).transact(now: now) { tx -> Bool in
            guard try tx.query("SELECT 1 FROM recoveryRuns WHERE run = ?", [.text(one.run.id)]).isEmpty else { return false }
            if one.run.errorCode == "process_lost" { try noteLoss(tx, one, executor: executor) }
            let judged = try decide(tx, one, state: state, budget: budget, stopped: stopped, note: note, gone: gone)
            // Over every road that starts something, the same brake: what it holds back is looked at
            // again, and nothing of this look is kept. A verdict that starts nothing (a card, nothing
            // to do) is not held: an exhausted liveness continuation is said at once (E-R15), as
            // Paperclip says it when the run ends.
            // An ask of the repair ladder keeps the ladder's own pace, held on its wake (E-R18): theirs spaces
            // only the sweep's continuations (continuationAllowance); the hour's cap still holds it at launch.
            if on, case .wake(let wake, _, let after) = judged, after == nil || !RetryDesk.ladderAsk(wake),
               try Self.allowance(tx, TaskExecutor.project(one.record), item) != nil { throw HeldBack() }
            var verdict = "", wakeId: String?, asked = false
            switch judged {
            // Kept still: looked at again when it stands.
            case .later: return false
            case .nothing(let why): verdict = why
            case .wake(let wake, let why, let after):
                let runs = try Self.runs(tx, paths, .init(project: wake.project, role: wake.role))
                verdict = !on ? "off: \(why)" : runs ? why : "\(Self.notRun): \(why)"
                if on, runs {
                    let made = try WakeDesk.request(tx, wake)
                    wakeId = made.wake.id
                    asked = made.made
                    // On the repair ladder: it waits its step (E-R18).
                    if made.made, let after, after > tx.at { try WakeDesk.hold(tx, made.wake, .cooldown, until: after); asked = false }
                }
            case .card(let cause, let why, let attempts, let words):
                verdict = on ? words : "off: \(words)"
                if on { try card(tx, one, cause: cause, why: why, attempts: attempts) }
            }
            try tx.query("INSERT INTO recoveryRuns (run, verdict, wake, at) VALUES (?, ?, ?, ?)", [.text(one.run.id), .text(verdict), wakeId.map(SQLValue.text) ?? .null, .text(EngineRowCodec.stamp(tx.at))])
            return asked
        }) ?? false
    }

    private func decide(_ tx: StoreTransaction, _ one: Ended, state: RegistroState, budget: Bool, stopped: Bool, note: String?, gone: Bool) throws -> Judged {
        let run = one.run
        let scope = WakeDesk.Scope.of(one.record)
        let reasons = one.wakes.map(WakeDesk.reason)
        let item = one.wakes.compactMap(\.item).first ?? run.execution
        if run.state == .succeeded {
            let role = one.record.team?.role
            var live = LivenessContinuation.Facts(item: item, run: run.id, state: run.liveness, attempt: Self.attempt(one.wakes, "livenessAttempt"))
            let entry = state[item]
            live.status = entry.map { $0.isOpen ? .inProgress : .done } ?? .inProgress
            // A director is woken about what is another's.
            // Still the run's role's: whose the work is now, never who made it (Paperclip:
            // issue.assigneeAgentId === run.agentId).
            let assignee = try Self.assignee(tx, item, entry)
            live.sameRole = role != nil && WakeDesk.isDirector(paths, scope) || role == nil || assignee == role || (entry != nil && assignee == nil) || entry == nil
            live.budgetStop = budget
            live.notInvokable = try tx.notInvokable(scope) ?? tx.pause(of: scope) ?? (stopped ? "STOP is on" : nil)
            live.wakeExists = try !tx.query("SELECT 1 FROM wakes WHERE idempotencyKey = ?", [.text(LivenessContinuation.key(item: item, run: run.id, state: run.liveness ?? "", attempt: live.attempt + 1))]).isEmpty
            switch LivenessContinuation.decide(live) {
            case .enqueue(let attempt, let id, let words):
                return .wake(WakeDesk.make(scope, .livenessContinuation, source: .automation, item: entry?.item.id, payload: .object(["text": .string(words), "livenessAttempt": .number(Double(attempt)), "previousRun": .string(run.id)]),
                                           by: .lampd, Self.actor, key: id, at: tx.at), "liveness \(attempt)")
            case .exhausted(let attempts, let note): return .card(.livenessExhausted, why: note.split(separator: "\n").first { $0.hasPrefix("- Reason: ") }.map { String($0.dropFirst(10)) }, attempts: attempts, verdict: "liveness exhausted")
            case .skip: break
            }
            let left = try tx.moved(run) || !run.items.isEmpty
            switch MissingWord.decide(run: run.id, reasons: reasons, succeeded: true, left: left, wasAsking: reasons.contains(.missingComment)) {
            case .ask(let id):
                // A role that may not run now is not asked; a word of nobody's role is the task's own answer.
                guard one.record.team != nil, live.notInvokable == nil, !budget else { return .nothing("no word, and it may not be asked") }
                return .wake(WakeDesk.make(scope, .missingComment, source: .automation, item: one.wakes.compactMap(\.item).first, payload: .object(["text": .string(MissingWord.instruction), "previousRun": .string(run.id)]),
                                           by: .lampd, Self.actor, key: id, at: tx.at), "word asked")
            case .exhausted: try closeLadder(tx, one); return .card(.wordMissing, why: nil, attempts: 1, verdict: "word exhausted")
            case .none:
                // Ended well, said its word, and left its work in progress with nothing after it (E-R16, A-M08).
                switch try handoff(tx, one, state: state, budget: budget, stopped: stopped) {
                case .ask(let wake, let why): return .wake(wake, why)
                case .exhausted: try closeLadder(tx, one); return .card(.dispositionMissing, why: "it was asked where its work stands and did not say", attempts: 1, verdict: "handoff exhausted")
                case .none: return .nothing("ended well")
                }
            }
        }
        // A corrective ask whose run did not end well: asked again on the repair ladder (E-R18).
        switch one.successor ? nil : try repair(tx, one) {
        case .again(let wake, let at)?: return .wake(wake, WakeDesk.reason(wake) == .missingComment ? "word asked again" : "handoff asked again", after: at)
        case .exhausted(let reason, let attempts)?:
            try closeLadder(tx, one)
            return reason == .missingComment ? .card(.wordMissing, why: "it was asked for its word \(attempts) times and no run of it ended well", attempts: attempts, verdict: "word exhausted")
                : .card(.dispositionMissing, why: "it was asked where its work stands \(attempts) times and no run of it ended well", attempts: attempts, verdict: "handoff exhausted")
        case nil: break
        }
        // E-W12: it did not end well and nothing was promoted behind it.
        if !gone { return .nothing("its process is not proven gone") }
        if one.successor { return .nothing("tried again by its lane") }
        var f = ReleasePolicy.Recovery()
        f.suppressed = run.stopRequestedAt != nil || run.state == .cancelled
        f.immediateApplies = one.record.status == .failed || (run.state == .interrupted && one.record.status == .unknown) || (one.record.team != nil && one.record.status == .ready)
        f.alreadyFailed = reasons.contains { PointlessContinuation.isContinuation($0) }
        f.retryableBeforeWork = run.workStarted == false
        let kind = ContinuationClass.of(run.errorCode, category: run.failure?.category)
        f.needsExplicit = kind == .never
        f.configurationFailed = run.errorCode == RunErrorClass.configuration.rawValue
        f.hasPath = try !tx.openRuns(of: scope).isEmpty || WakeDesk.wakes(tx, scope, [.requested, .held, .queued]).contains { Self.goes($0, run: nil, roleOpen: true, now: tx.at) }
        f.held = try stopped || budget || tx.pause(of: scope) != nil
        f.roleInvokable = try tx.notInvokable(scope) == nil
        // A day's items that the person is asked about are theirs to settle.
        f.explicitBlocker = one.record.status == .deferred
        // A failed run is continued only by its own bounded retry: its budget spent, the work is told
        // as stuck, never continued with a fresh ladder (E-T10, the collaudo 02/12).
        // theirs: server/src/services/recovery/service.ts#enqueueStrandedIssueRecovery at dadbc495
        if let spent = try Self.retriesSpent(tx, run), !f.suppressed {
            if f.hasPath { return .nothing("its retries are spent; another path goes on") }
            return .card(.continuationFailed, why: run.failure?.detail ?? run.detail, attempts: spent, verdict: "blocked: its retries are spent")
        }
        if f.held, f.immediateApplies, !f.suppressed, !f.hasPath, !f.explicitBlocker { return .later }
        switch ReleasePolicy.recovery(f) {
        case .released, .queueReview: return .nothing("released")
        case .blockedInPlace: return .nothing("blocked in place")
        case .queue:
            let never = run.workStarted == false
            let reason = ReleasePolicy.recoveryReason(never ? .todo : .inProgress)
            var payload: [String: Engine.JSON] = ["previousRun": .string(run.id)]
            if !never, let note { payload["text"] = .string(note) }
            return .wake(WakeDesk.make(scope, reason, source: .automation, item: one.wakes.compactMap(\.item).first, payload: .object(payload), by: .lampd, Self.actor, key: "release:\(run.id)", at: tx.at), "continued: \(reason.rawValue)")
        case .blocked(let notice):
            // What wants a hand has its card already, where the failure was told.
            if f.needsExplicit { return .nothing("wants a hand") }
            return .card(notice == .configurationIncomplete ? .configuration : .continuationFailed, why: run.failure?.detail ?? run.detail, attempts: try attempts(tx, one), verdict: "blocked: \(notice.rawValue)")
        }
    }

    /// The wakes a run read, also those it gave back since: held for another cause, they no
    /// longer name it, and of a role one run goes at a time.
    static func read(by run: Engine.Run, _ tx: StoreTransaction) throws -> [Engine.Wake] {
        let named = try tx.all(Engine.Wake.self, where: "run = ?", [.text(run.id)], order: "requestedAt, rowid")
        guard run.state != .succeeded, let started = run.startedAt, let ended = run.endedAt else { return named }
        let scope = try tx.record(run.execution).map(WakeDesk.Scope.of) ?? WakeDesk.Scope(project: run.project ?? "", role: run.role ?? "")
        let back = try WakeDesk.wakes(tx, scope, [.held]).filter { WakeDesk.hold($0)?.waitsForAnother == true && $0.requestedAt <= started && $0.updatedAt >= ended }
        return named + back
    }

    /// How many tries a run's spent retry ladder made, when its end spent it.
    static func retriesSpent(_ tx: StoreTransaction, _ run: Engine.Run) throws -> Int? {
        guard let row = try tx.query("SELECT payload FROM runEvents WHERE run = ? AND kind = 'retry.exhausted' LIMIT 1", [.text(run.id)]).first else { return nil }
        guard let text = row["payload"]?.text, let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let n = object["attempts"] as? Double else { return 1 }
        return max(1, Int(n))
    }

    /// The runs of the chain of continuations that ended the same way.
    private func attempts(_ tx: StoreTransaction, _ one: Ended) throws -> Int {
        var n = 1, seen: Set<String> = [one.run.id], wakes = one.wakes
        while n < 10, let before = wakes.compactMap({ Self.text($0, "previousRun") }).last, seen.insert(before).inserted {
            n += 1
            wakes = try tx.get(Engine.Run.self, before).map { try Self.read(by: $0, tx) } ?? []
        }
        return n
    }

    static func text(_ wake: Engine.Wake, _ field: String) -> String? {
        guard case .object(let fields)? = wake.payload, case .string(let text)? = fields[field] else { return nil }
        return text
    }
    static func attempt(_ wakes: [Engine.Wake], _ field: String) -> Int {
        wakes.compactMap { wake -> Int? in
            guard case .object(let fields)? = wake.payload, case .number(let n)? = fields[field] else { return nil }
            return Int(n)
        }.max() ?? 0
    }

    /// The cause, the next step and whose it is, on the one card of that role's, or that task's, failure.
    private func card(_ tx: StoreTransaction, _ one: Ended, cause: RecoveryAction.Cause, why: String?, attempts: Int) throws {
        let project = TaskExecutor.project(one.record), role = one.record.team?.role
        let item = one.wakes.compactMap(\.item).first ?? one.record.id
        let seed = RecoveryNotice.seed(cause, title: one.record.team.map { "\($0.role)'s work" } ?? "Task \(one.record.id)", role: role, attempts: attempts, why: why)
        let id = "failed-\(one.record.id)-\(Int(tx.at.timeIntervalSince1970))"
        var card = RegistroItem(id: id, kind: .problem, title: seed.title, detail: "\(seed.body) \(seed.next) lampd task resume --id \(one.record.id) starts it again.",
                                owner: ItemOwner(project: project, role: role), account: TaskRunner.account(one.record.spec), author: "lampd",
                                source: ItemSource(text: why ?? seed.body, via: ItemSource.executor), createdAt: tx.at,
                                identityKey: "executor:failed:" + (one.record.team.map { "\($0.project)/\($0.role)" } ?? one.record.id))
        card.edition = 1
        try tx.post(RegistroEvent(at: tx.at, .created(card)))
        try Self.upsert(tx, {
            var action = RecoveryAction(id: "ra-" + UUID().uuidString.lowercased(), project: project, item: item, role: role, cause: cause, fingerprint: "\(cause.rawValue):\(one.run.errorCode ?? "-")",
                                        owner: .person, nextAction: seed.next, maxAttempts: ContinuationClass.of(one.run.errorCode).attempts, run: one.run.id, offersRetry: true, at: tx.at)
            action.attempts = attempts
            action.card = id
            return action
        }())
    }

    /// What is known of a process that is gone, beside its run (E-R10).
    private func noteLoss(_ tx: StoreTransaction, _ one: Ended, executor: TaskExecutor) throws {
        let run = one.run
        let replaced = run.bootId.flatMap { theirs in executor.bootId.map { $0 != theirs } }
        let loss = ProcessLoss(startedAt: run.startedAt, lastOutputAt: run.lastOutputAt, pid: run.pid, group: run.pgid, now: tx.at, observerStartedAt: Self.startedAt,
                               checked: RunIdentity(run).map { $0.verdict() != .unsure } ?? false, retryEligible: ContinuationClass.of(run.errorCode) == .transient, controllerReplaced: replaced)
        try tx.note(run: run.id, kind: "recovery.process_lost", sourceEvent: "recovery.process_lost", by: "recovery", payload: loss.json)
    }

    /// When this process began.
    static let startedAt = Date()

    /// What the run that takes up a cut one is told (E-R22); nil when that one ended by itself.
    /// Reads the run's log, a file: this one in no transaction of its caller's.
    func cutNote(run id: String, state: RegistroState) -> String? {
        guard let store = try? Store.open(paths), let run = (try? store.read { try $0.get(Engine.Run.self, id) }) ?? nil else { return nil }
        return cutNote(run, read: (try? store.read { try Self.read(by: run, $0) }) ?? [], state: state)
    }

    /// The same, in a transaction already open: the log is a file, read beside it.
    func cutNote(_ tx: StoreTransaction, run id: String, state: RegistroState) throws -> String? {
        guard let run = try tx.get(Engine.Run.self, id) else { return nil }
        return cutNote(run, read: try Self.read(by: run, tx), state: state)
    }

    private func cutNote(_ run: Engine.Run, read wakes: [Engine.Wake], state: RegistroState) -> String? {
        guard let name = RunName(run.id), run.startedAt != nil, run.workStarted != false, run.state != .succeeded else { return nil }
        var lines: [String] = []
        let decoder = JSONDecoder()
        _ = RunLogReader(paths: paths).raw(name, attempt: nil, from: 0) { bytes in
            for line in bytes.split(separator: 0x0A) {
                if let record = try? decoder.decode(LogLine.self, from: Data(line)), record.stream == RunStream.out.rawValue, record.open != true { lines.append(record.chunk) }
            }
            return lines.count < 20_000
        }
        let from = run.startedAt ?? run.createdAt, until = run.endedAt ?? .distantFuture
        let mine = state.all.filter { $0.item.owner.project == run.project && $0.item.author == run.role && $0.openedAt >= from && $0.openedAt <= until }
        let read = wakes.filter { $0.actorKind == RewakeThrottle.Actor.person.rawValue }.compactMap(WakeDesk.words)
        return FreshContinuation.note(run: run.id, unverified: FreshContinuation.unverified(lines), left: .init(read: read.map { "«\($0.prefix(120))»" }, items: mine.map(\.item.id)))
    }

    /// The ladder spent and the person told: what it still held of that item for its role is over, so that no
    /// other cause carries it (the live box on b17a0c1e). `task resume`, or the person's word on it, starts it again.
    // theirs: server/src/services/heartbeat/run-lifecycle.ts (retry_exhausted: a wakeup request is over with its run) at dadbc495
    private func closeLadder(_ tx: StoreTransaction, _ one: Ended) throws {
        guard let team = one.record.team, let item = try one.wakes.compactMap(\.item).first ?? tx.get(Engine.Execution.self, one.run.execution)?.item else { return }
        for wake in try WakeDesk.wakes(tx, .init(project: team.project, role: team.role), WakeDesk.waiting + [.queued])
        where wake.item == item && [.successHandoff, .missingComment].contains(WakeDesk.reason(wake)) {
            try WakeDesk.cancel(tx, wake, "its repair is spent: the person has it")
        }
    }

    private struct LogLine: Decodable { var stream: String; var chunk: String; var open: Bool? }
}
