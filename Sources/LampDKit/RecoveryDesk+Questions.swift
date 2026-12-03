// The question follows Paperclip (github.com/paperclipai/paperclip),
// server/src/services/recovery/owner-gone-attestation.ts at dadbc495
// (`requestOwnerGoneConfirmation`, `confirmOwnerGone`), and the drop of a continuation
// follows server/src/services/heartbeat/queue.ts (935-1080) and stale-comment-continuation.ts.
// MIT, Copyright (c) 2025 Paperclip AI. Changed: one card only lampd writes, compared whole
// before its answer is taken; a person's words on a dropped continuation stay on its run.
// See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A run nobody can prove, asked once (E-R25); a continuation nobody needs any more (E-W24).
extension RecoveryDesk {

    // MARK: was it still working?

    private static func question(_ run: Engine.Run, _ record: TaskRecord, id: String, at: Date) -> RegistroItem {
        let who = record.team.map { "\($0.role) of \($0.project)" } ?? "task \(record.id)"
        let seed = RecoveryNotice.seed(.ownerUnprovable, title: who, role: record.team?.role, why: "Its last run is \(run.id), begun \(ISO8601DateFormatter().string(from: run.startedAt ?? run.createdAt))")
        return RegistroItem(id: id, kind: .onlyYou, title: seed.title, detail: "\(seed.body) \(seed.next)", owner: ItemOwner(project: TaskExecutor.project(record), role: record.team?.role),
                            account: TaskRunner.account(record.spec), author: "lampd", source: ItemSource(text: run.id, via: "recovery"), createdAt: at, identityKey: ItemReserved.key(id),
                            options: [ItemOption(id: OwnerQuestion.stopped, label: "It has stopped: go on", onlyYou: true), ItemOption(id: OwnerQuestion.working, label: "Leave it", recommended: true)],
                            waiting: .approval, gesture: true)
    }

    func questions(executor: TaskExecutor, now: Date) {
        guard let store = try? Store.open(paths) else { return }
        let unsure = (try? store.read { try $0.all(Engine.Run.self, where: "state = 'unknown'") }) ?? []
        let open = (try? store.read { try Self.actions($0, "cause = 'ownership_owner_unprovable' AND state IN ('active', 'escalated')") }) ?? []
        guard !unsure.isEmpty || !open.isEmpty else { return }
        for run in unsure where !open.contains(where: { $0.run == run.id }) { ask(run, now: now) }
        RecoveryFault.reach(.recoveryAsked)
        _ = try? store.flush([.registro])
        // Not while what was asked is still on its way to the file.
        guard !open.isEmpty, (try? store.waiting()) == 0 else { return }
        let state = RegistroStore(paths: paths).state()
        for action in open { hear(action, state: state, executor: executor, now: now) }
    }

    /// One card for one version of the run's row; the sentence lampd wrote when it gave it up goes.
    private func ask(_ run: Engine.Run, now: Date) {
        let state = RegistroStore(paths: paths).state()
        _ = try? TaskLedger(paths: paths).transact(now: now) { tx in
            guard let row = try tx.get(Engine.Run.self, run.id), row.state == .unknown, let record = try tx.record(row.execution) else { return }
            let asked = OwnerQuestion(run: row.id, version: row.version)
            guard try Self.actions(tx, "run = ? AND cause = 'ownership_owner_unprovable' AND (state IN ('active', 'escalated') OR fingerprint = ?)", [.text(row.id), .text(asked.key)]).isEmpty else { return }
            let id = "recovery-\(UUID().uuidString.lowercased())"
            let item = Self.question(row, record, id: id, at: tx.at)
            var action = RecoveryAction(id: "ra-" + UUID().uuidString.lowercased(), project: TaskExecutor.project(record), item: record.id, role: record.team?.role, cause: .ownerUnprovable,
                                        fingerprint: asked.key, owner: .person, nextAction: RecoveryNotice.seed(.ownerUnprovable, title: record.id, role: nil).next, maxAttempts: 1, run: row.id, at: tx.at)
            action.card = id
            action.note = try BudgetItems.card(item)
            try Self.upsert(tx, action)
            try tx.post(RegistroEvent(at: tx.at, .created(item)))
            let told = [TaskExecutor.failedKey(record), TaskExecutor.failedKey(record, role: true)]
            if let before = state.all.first(where: { $0.isOpen && $0.item.identityKey.map(told.contains) == true && $0.openedAt >= row.updatedAt.addingTimeInterval(-1) }) {
                try tx.post(RegistroEvent(at: tx.at, .closed(item: before.item.id, reason: .recovered, by: "lampd")))
            }
        }
    }

    /// The person's word about exactly the run and the version they were asked of.
    private func hear(_ action: RecoveryAction, state: RegistroState, executor: TaskExecutor, now: Date) {
        guard let card = action.card, let run = action.run, let store = try? Store.open(paths) else { return }
        let row = (try? store.read { try $0.get(Engine.Run.self, run) }) ?? nil
        let entry = state[card]
        // It ended by another road: nothing is left to ask.
        guard let row, row.state == .unknown else { return done(action, .cancelled, .cancelled, "it ended by another road", entry: entry, now: now) }
        guard let entry, !entry.isOpen || entry.answer != nil else { return }
        guard entry.closed?.reason == .answered, BudgetItems.isWhole(entry, card: action.note), let option = entry.answer, entry.item.options.contains(where: { $0.id == option }) else {
            // Put away, or answered in words: what stands unproven is asked anew, once the row changes.
            return done(action, .cancelled, .cancelled, "its card was closed with no answer of its own", entry: nil, now: now)
        }
        let question = OwnerQuestion(run: run, version: Int(action.fingerprint.split(separator: "@").last ?? "") ?? -1)
        let identity = RunIdentity(row)
        let alive = executor.proof(row) == .alive || (row.bootId == nil || row.bootId == executor.bootId) && identity?.verdict() == .alive
        switch question.answer(option, version: row.version, alive: alive) {
        case .confirmed:
            done(action, .resolved, .restored, "the person confirmed it had stopped", entry: nil, now: now)
            // Theirs to say, and theirs to start: resuming ends what nobody can prove.
            _ = executor.resume(id: row.execution, now: now, byPerson: true)
        case .stillWorking: done(action, .resolved, .falsePositive, "the person left it", entry: nil, now: now)
        case .refusedAlive: done(action, .cancelled, .cancelled, "its process is seen on this machine", entry: nil, now: now)
        case .stale, .notNeeded: done(action, .cancelled, .cancelled, "it changed since it was asked", entry: nil, now: now)
        }
    }

    private func done(_ action: RecoveryAction, _ state: RecoveryAction.State, _ outcome: RecoveryAction.Outcome, _ note: String, entry: RegistroState.Entry?, now: Date) {
        _ = try? Store.open(paths, now: { now }).write { tx in
            guard try Self.settle(tx, action: action.id, state, outcome) else { return }
            try tx.query("UPDATE recoveryActions SET nextAction = ? WHERE id = ?", [.text(note), .text(action.id)])
            if let entry, entry.isOpen { try tx.post(RegistroEvent(at: tx.at, .closed(item: entry.item.id, reason: .superseded, by: "lampd"))) }
        }
    }

    // MARK: nobody needs it any more

    static let closedCode = "item_closed"

    /// The wakes and the runs that were to take up again what is closed, what another has, or
    /// what a newer run did. What a person said on them is read all the same.
    func dropPointless(now: Date) {
        guard let store = try? Store.open(paths) else { return }
        let waiting = (try? store.read { tx in
            try !tx.query("SELECT 1 FROM runs WHERE state = 'scheduled' LIMIT 1").isEmpty
                || !tx.query("SELECT 1 FROM wakes WHERE actorKind = 'lampd' AND actor = ? AND state IN ('requested', 'held', 'queued', 'returned') LIMIT 1", [.text(Self.actor)]).isEmpty
        }) ?? false
        guard waiting else { return }
        let state = RegistroStore(paths: paths).state()
        _ = try? TaskLedger(paths: paths).transact(now: now) { tx in
            for wake in try tx.all(Engine.Wake.self, where: "actorKind = 'lampd' AND actor = ? AND state IN ('requested', 'held', 'queued', 'returned')", [.text(Self.actor)]) {
                let run = try wake.run.flatMap { try tx.get(Engine.Run.self, $0) }
                // A run that is going has it.
                if let run, run.state.isLive { continue }
                guard let why = try pointless(tx, wake, state: state) else { continue }
                try WakeDesk.cancel(tx, wake, why)
                if let run, run.state.isOpen { try cancelEmpty(tx, run, why) }
            }
            for run in try tx.all(Engine.Run.self, where: "state = 'scheduled'") {
                let wakes = try WakeDesk.wakes(tx, of: run.id, [.queued])
                let items = wakes.compactMap(\.item)
                guard !wakes.isEmpty, !items.isEmpty, wakes.allSatisfy({ $0.item != nil || $0.actorKind == RewakeThrottle.Actor.lampd.rawValue }) else { continue }
                var f = PointlessContinuation.Facts()
                f.itemClosed = items.allSatisfy { id in state[id].map { !$0.isOpen } ?? false }
                f.carriesPerson = wakes.contains { $0.actorKind == RewakeThrottle.Actor.person.rawValue || WakeDesk.reason($0).isPerson || WakeDesk.reason($0) == .personAnswered }
                guard case .drop(let why) = PointlessContinuation.decide(f) else { continue }
                for wake in wakes { try WakeDesk.cancel(tx, wake, why) }
                try cancelEmpty(tx, run, why)
            }
        }
    }

    private func pointless(_ tx: StoreTransaction, _ wake: Engine.Wake, state: RegistroState) throws -> String? {
        var f = PointlessContinuation.Facts()
        f.isContinuation = PointlessContinuation.isContinuation(WakeDesk.reason(wake)) || WakeDesk.reason(wake) == .assigned
        if let item = wake.item, let entry = state[item] {
            f.itemClosed = !entry.isOpen
            f.reassigned = try Self.assignee(tx, item, entry).map { $0 != wake.role } ?? false
        }
        if let before = Self.text(wake, "previousRun"), let last = try tx.get(Engine.Run.self, before) {
            f.newerRun = try !tx.query("SELECT 1 FROM runs WHERE execution = ? AND n > ? AND startedAt > ? LIMIT 1", [.text(last.execution), .int(Int64(last.n)), .text(EngineRowCodec.stamp(wake.requestedAt))]).isEmpty
        }
        guard case .drop(let why) = PointlessContinuation.decide(f) else { return nil }
        return why
    }

    /// A run that has nothing left to read does not start.
    private func cancelEmpty(_ tx: StoreTransaction, _ run: Engine.Run, _ why: String) throws {
        guard run.state == .queued || run.state == .scheduled, try WakeDesk.wakes(tx, of: run.id, [.queued]).isEmpty,
              try tx.move(Engine.Run.self, run.id, seen: run.state, event: .cancel, by: "recovery", change: {
                  $0.errorCode = Self.closedCode
                  $0.detail = why
                  $0.workStarted = false
                  $0.endedAt = tx.at
              }).won != nil, var record = try tx.record(run.execution) else { return }
        record.status = .done
        record.reason = why
        record.at = tx.at
        try tx.put(record)
    }
}

/// What waits and nobody takes, and when recovery next has something to look at.
extension RecoveryDesk {

    /// Only while something may be taken up by itself: with retries off nothing of it is
    /// due, and the round says what is absent at its own pace.
    static func moments(_ tx: StoreTransaction, after: Date, built: Set<RetrySwitch.Brake> = RetrySwitch.built) throws -> [Date] {
        guard RetrySwitch.isOn(word: try tx.setting(RetrySwitch.name), built: built) else { return [] }
        let grace = EngineRowCodec.stamp(after.addingTimeInterval(-AssignedWork.settling))
        var out = try tx.query("SELECT min(endedAt) AS at FROM runs WHERE endedAt > ?", [.text(grace)]).compactMap { $0["at"]?.text.flatMap(EngineRowCodec.date)?.addingTimeInterval(AssignedWork.settling) }
        for row in try tx.query("SELECT project, item, stateKey, max(at) AS at FROM recoveryClaims WHERE outcome = 'not_started' AND refusedAt > ? GROUP BY project, item",
                                [.text(EngineRowCodec.stamp(after.addingTimeInterval(-RecoveryPace.most)))]) {
            guard let project = row["project"]?.text, let item = row["item"]?.text, let key = row["stateKey"]?.text else { continue }
            if let until = RecoveryPace.waitUntil(try tries(tx, project: project, item: item), key: key).until { out.append(until) }
        }
        return out.filter { $0 > after }
    }

    static func stalledKey(_ execution: String) -> String { "executor:queued:\(execution)" }

    /// A run that waits for longer than any line takes, with nothing it could be waiting for:
    /// nothing looks at it (no `systemd-run` here), or nothing can start it (E-Q14). Said once;
    /// taken back when it has gone.
    func stalled(now: Date) -> [RegistroEvent] {
        let state = RegistroStore(paths: paths).state()
        let said = state.all.filter { $0.isOpen && $0.item.identityKey?.hasPrefix(Self.stalledKey("")) == true }
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [] }
        let switches = RegistroSwitches(paths: paths)
        let queued: [(run: Engine.Run, record: TaskRecord)] = (try? store.read { tx in
            try tx.all(Engine.Run.self, where: "state = 'queued' AND queuedAt <= ?", [.text(EngineRowCodec.stamp(now.addingTimeInterval(-Redrive.stalledAfter)))], order: "queuedAt, id").compactMap { run in
                guard let record = try tx.record(run.execution), !switches.stopped(project: TaskExecutor.project(record)) else { return nil }
                let scope = WakeDesk.Scope.of(record)
                // Behind a run of its own, or a role that is kept still: that is what it waits for.
                let others = try tx.openRuns(of: run.execution) + (record.team.map { try tx.openRuns(project: $0.project, role: $0.role) } ?? [])
                if try others.contains(where: { $0.state.isLive }) || tx.pause(of: scope) != nil || BudgetBook(tx).hold(BudgetWork(project: run.project, role: run.role, account: run.account)) != nil { return nil }
                return (run, record)
            }
        }) ?? []
        var out: [RegistroEvent] = []
        for (run, record) in queued where !said.contains(where: { $0.item.identityKey == Self.stalledKey(run.execution) }) {
            let seed = RecoveryNotice.seed(.queueStalled, title: record.team.map { "\($0.role)'s run" } ?? "Task \(record.id)", role: record.team?.role)
            out.append(RegistroEvent(at: now, .created(RegistroItem(id: "queued-\(run.execution)-\(Int(now.timeIntervalSince1970))", kind: .problem, title: seed.title,
                                                                    detail: "It has waited over an hour to start, and nothing it waits for is in the way: lampd doctor says what is missing. lampd task list shows the line.",
                                                                    owner: ItemOwner(project: TaskExecutor.project(record), role: record.team?.role), account: TaskRunner.account(record.spec), author: "lampd",
                                                                    source: ItemSource(text: run.id, via: ItemSource.executor), createdAt: now, identityKey: Self.stalledKey(run.execution)))))
        }
        for entry in said where !queued.contains(where: { Self.stalledKey($0.run.execution) == entry.item.identityKey }) {
            out.append(RegistroEvent(at: now, .closed(item: entry.item.id, reason: .recovered, by: "lampd")))
        }
        return out
    }
}
