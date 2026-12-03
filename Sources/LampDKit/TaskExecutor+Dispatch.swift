import Foundation
import LampBoardCore

/// From a queued run to a unit systemd has: the row says `launching` before
/// `systemd-run` is asked, and what it answered after.
extension TaskExecutor {

    /// Why a queued run does not start now.
    enum Held: Error, Equatable {
        case stopped
        case role(String)
        case predecessor(String)
        case cap(ExecutorCaps.Park)
        /// Others' runs hold the rest of a cap of the person's.
        case heldBack(String)
        case ended(String)
        case stale(CheckoutDesk.Stale)
        case folder(String)
        /// Its role's home is another run's still (E-T17).
        case home(AgentHomeBusy.Turn)
        case draining
        /// A repair of failed work while retries are off, with no word of the person's behind it (D410).
        case retriesOff
        case rejected(String)
        case gone(RunState?)
    }

    /// One queued run, started: the gates again at the moment of the claim (E-Q10,
    /// E-Q11), the row, the unit. A run somebody else has moved is left to them.
    func dispatch(_ run: String, windows read: ExecutorCaps.Windows? = nil, now: Date) -> Outcome {
        // Not the service: it stays queued, and the service's look starts it.
        guard dispatches else { return .refused(Self.handedOver) }
        let claimed: Launchable
        do {
            guard let known = try Store.open(paths).read({ tx in try tx.get(Engine.Run.self, run).flatMap { try tx.record($0.execution) } }) else {
                return .refused("no run \(run)")
            }
            // The windows may be asked of the provider: never inside a transaction.
            let windows = read ?? self.windows(known.spec)
            let gate = known.team.flatMap { roleGate($0.project, $0.role) }
            let homeBusy = known.team.flatMap { homeOf($0) }?.isBusy ?? false
            // E-Q11: a run that has said its end may still have something alive in its unit.
            if let unit = unitStillThere(before: run, known) { throw Held.predecessor(unit) }
            claimed = try ledger.transact(now: now) { tx in try claimForLaunch(tx, run, windows: windows, gate: gate, homeBusy: homeBusy) }
        } catch let held as Held {
            return refused(run, held, now: now)
        } catch {
            return .refused("\(error)")
        }
        let row: Engine.Run, record: TaskRecord
        switch claimed {
        case .go(let run, let task): (row, record) = (run, task)
        case .capped(let block):
            _ = try? Store.open(paths).flush()
            return .parked(item: budgetItem(block), reason: block.reason)
        }
        // Between the row and the unit: a check may stop the process here.
        WorkFault.reach(.launching)
        let at: String
        do { at = try place(row, record, now: now) } catch { return notPlaced(row, record, error, now: now) }
        let unit = TransientUnit(name: row.unit, command: [selfPath, "task", "exec", "--id", record.id, "--run", String(row.n)],
                                 directory: at, environment: environment, maxSeconds: Self.unitSeconds(TaskRunner.deadline(record.spec, else: deadline)))
        let outcome = launcher.launch(unit)
        WorkFault.reach(.launched)
        return settle(launch: row, record: record, outcome, now: now)
    }

    /// The queued runs nobody started, oldest first, and the scheduled ones whose
    /// time came while retries are on (`RetrySwitch`); off, they wait.
    /// - Parameter enabled: the projects whose teams' runs start; a task of no team, or the person's, always may.
    @discardableResult
    func dispatchDue(now: Date, enabled: Set<String>) -> [String: Outcome] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [:] }
        dueRetries(store, now: now)
        foldSilent(store, now: now)
        let queued = (try? store.read { tx in try line(tx, now: now) }) ?? []
        var out: [String: Outcome] = [:]
        for one in queued where one.place.byPerson || one.explicit || (one.run.project.map(enabled.contains) ?? true) {
            guard out.count < ClaimBackoff.attemptsPerPass else { break }
            let person = one.place.byPerson || one.place.reason?.isPerson == true
            guard Self.backoff.allows(one.run.id, mark: mark(one.run), person: person, now: now) else { continue }
            let outcome = dispatch(one.run.id, now: now)
            if case .refused(let why) = outcome {
                Self.backoff.note(one.run.id, mark: mark(one.run), at: now)
                keepWait(one.run.id, why, now: now)
            } else { Self.backoff.forget(one.run.id) }
            out[one.run.id] = outcome
        }
        return out
    }

    /// The claims refused, as this process remembers them (E-Q6).
    static let backoff = Backoff()
    final class Backoff: @unchecked Sendable {
        private let lock = NSLock()
        private var memory = ClaimBackoff()
        func allows(_ run: String, mark: String, person: Bool, now: Date) -> Bool { lock.withLock { memory.allows(run, mark: mark, person: person, now: now) } }
        func note(_ run: String, mark: String, at: Date) { lock.withLock { memory.note(run, mark: mark, at: at) } }
        func forget(_ run: String) { lock.withLock { memory.forget(run) } }
    }

    /// What a refusal depends on: the run as it is, and STOP, which is no change of it.
    private func mark(_ run: Engine.Run) -> String { "\(paths.stateDirectory)@\(run.version)@\(RegistroSwitches(paths: paths).stopped(project: run.project ?? ""))" }

    /// The queued runs in the order they start, with each one's place (E-Q13).
    func line(_ tx: StoreTransaction, now: Date) throws -> [(run: Engine.Run, place: QueueLine.Run, explicit: Bool)] {
        let queued = try tx.all(Engine.Run.self, where: "state = 'queued'", order: "queuedAt, createdAt, id")
        // One with no wake of its own was started by somebody, who may have died in the middle of it.
        var explicit: Set<String> = []
        let places = try queued.map { run -> QueueLine.Run in
            let wakes = try WakeDesk.wakes(tx, of: run.id, [.queued])
            if wakes.isEmpty { explicit.insert(run.id) }
            return try CheckoutDesk.place(tx, run, wakes: wakes, origin: tx.get(Engine.Execution.self, run.execution)?.origin, now: now)
        }
        let since = try CheckoutDesk.starts(tx, now: now)
        return QueueLine.order(places, now: now, sinceRecovery: since.recovery, sinceOldest: since.oldest).compactMap { place in queued.first { $0.id == place.id }.map { ($0, place, explicit.contains(place.id)) } }
    }

    /// `lampd task list`'s lines for what waits: next, or after whom, and why the dispatcher last
    /// would not start it, kept: a queued run always says why it waits.
    func waitingLines(now: Date) -> [String] {
        guard Store.exists(paths), let store = try? Store.open(paths), let line = try? store.read({ try line($0, now: now) }) else { return [] }
        let why = (try? store.read { tx in try line.compactMap { one in try Self.lastWait(tx, one.run.id).map { (one.run.id, $0) } } }) ?? []
        let said = Dictionary(why, uniquingKeysWith: { a, _ in a })
        return zip(line, QueueLine.places(line.map(\.place))).map { one, place in "queued  " + place + (said[one.run.id].map { "  — " + $0 } ?? "") }
    }

    /// Why the dispatcher would not start a queued run, kept on the run as an event when it changes.
    static let waitsKind = "dispatch.waits"

    func keepWait(_ run: String, _ why: String, now: Date) {
        _ = try? ledger.transact(now: now) { tx in
            guard try tx.get(Engine.Run.self, run)?.state == .queued, try Self.lastWait(tx, run) != why else { return }
            _ = try tx.note(run: run, kind: Self.waitsKind, by: "dispatcher", payload: .object(["why": .string(why)]))
        }
    }

    static func lastWait(_ tx: StoreTransaction, _ run: String) throws -> String? {
        guard let text = try tx.query("SELECT payload FROM runEvents WHERE run = ? AND kind = ? ORDER BY seq DESC LIMIT 1", [.text(run), .text(waitsKind)]).first?["payload"]?.text,
              let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return nil }
        return object["why"] as? String
    }

    /// A scheduled run started now, at somebody's word: the same run, the same gates.
    func startNow(_ run: String, now: Date) -> Outcome {
        _ = try? ledger.transact(now: now) { tx in
            try tx.move(Engine.Run.self, run, seen: .scheduled, event: .due, by: "person") { $0.queuedAt = tx.at }
        }
        return dispatch(run, now: now)
    }

    /// The unit, still there, of the last run of the task, or of its role. One nobody
    /// can be asked of is not taken for alive: its run's own end was the proof.
    private func unitStillThere(before run: String, _ record: TaskRecord) -> String? {
        let last = (try? Store.open(paths).read { tx -> [Engine.Run] in
            let mine = try tx.all(Engine.Run.self, where: "execution = ? AND id <> ?", [.text(record.id), .text(run)], order: "n DESC").first
            let roles = try record.team.flatMap { try tx.all(Engine.Run.self, where: "project = ? AND role = ? AND id <> ?", [.text($0.project), .text($0.role), .text(run)], order: "createdAt DESC, n DESC").first }
            return [mine, roles].compactMap { $0 }
        }) ?? []
        for one in last where one.state.isEnded && one.unit != Self.externalUnit && one.startedAt != nil {
            // Of another boot, or of a unit that is another run's: nothing of it is there.
            if let boot = one.bootId, let bootId, boot != bootId { continue }
            if case .active(let there) = control.state(one.unit), one.invocation == nil || there == nil || there == one.invocation { return "\(one.id), whose unit is still there," }
        }
        return nil
    }

    /// `queued` → `launching`, with every gate asked in the same transaction.
    private func claimForLaunch(_ tx: StoreTransaction, _ id: String, windows: ExecutorCaps.Windows, gate: String?, homeBusy: Bool = false) throws -> Launchable {
        if draining() { throw Held.draining }
        guard let run = try tx.get(Engine.Run.self, id), run.state == .queued else { throw Held.gone(try tx.get(Engine.Run.self, id)?.state) }
        guard var record = try tx.record(run.execution) else { throw Held.rejected("its task's line cannot be read") }
        if let project = run.project, let role = run.role, let why = try tx.notInvokable(.init(project: project, role: role)) { throw Held.ended(why) }
        if isStopped(record) { throw Held.stopped }
        if let why = try held(tx, record) ?? gate { throw Held.role(why) }
        // E-Q11: nothing starts behind a run whose process may still be there.
        let before = try tx.openRuns(of: run.execution).filter { $0.id != id && ($0.state.isLive || $0.n < run.n) }
        if let one = before.first { throw Held.predecessor(one.id) }
        if let project = run.project, let role = run.role,
           let one = try tx.openRuns(project: project, role: role).first(where: { $0.id != id && $0.state.isLive }) { throw Held.predecessor(one.id) }
        // E-Q7: what can never start is said now, not at every pass.
        if let problem = rejection(record) { throw Held.rejected(problem) }
        if let why = try folderHeld(tx, run, record) { throw Held.folder(why) }
        if record.team != nil, let turn = try AgentHomeBusy.turn(tx, run: run.id, busy: homeBusy) { throw Held.home(turn) }
        let checkout = CheckoutDesk(paths: paths)
        if let why = try checkout.held(tx, run, record) { throw Held.heldBack(why) }
        if let gone = try checkout.gone(tx, run, record) { throw Held.stale(gone) }
        if let why = try startHeld(tx, run, record) { throw Held.heldBack(why) }
        if case .park(let park) = try admit(record, windows: windows, tx: tx, now: tx.at) { throw Held.cap(park) }
        // The caps of the person: held for it at its admission, or here.
        if let block = try tx.isHeldFor(id) ? BudgetBook(tx, windows: budgetWindows).recheck(Self.work(record)) : budget(record, run: run.n, tx: tx) {
            guard block.incident != nil else { throw Held.heldBack(block.reason) }
            let wakes = try WakeDesk.wakes(tx, of: id, [.queued])
            guard try tx.move(Engine.Run.self, id, seen: .queued, event: .cancel, by: "dispatcher", change: {
                $0.errorCode = "budget"
                $0.detail = block.reason
                $0.stopBy = BudgetBook.stopBy
                $0.workStarted = false
                $0.endedAt = tx.at
            }).won != nil else { throw Held.gone(nil) }
            for wake in wakes { try WakeDesk.hold(tx, wake, .budget) }
            // What its wakes carry goes on with them, when the cap does; what has none is kept to.
            if wakes.isEmpty { try park(&record, block, tx: tx) } else {
                record.status = .suspended
                record.reason = BudgetBook.words(block.policy)
                record.at = tx.at
                try tx.put(record)
            }
            return .capped(block)
        }
        let moved = try tx.move(Engine.Run.self, id, seen: .queued, event: .dispatch, by: "dispatcher")
        guard let won = moved.won else { throw Held.gone(nil) }
        try Self.noteAbout(tx, won)
        try tx.tell(won)
        return .go(won, record)
    }

    enum Launchable { case go(Engine.Run, TaskRecord), capped(BudgetBook.Block) }

    /// A reason that will not pass by waiting.
    func rejection(_ record: TaskRecord) -> String? {
        if let problem = record.spec.problem { return problem }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: record.spec.folder, isDirectory: &isDirectory), isDirectory.boolValue else {
            return "\(record.spec.folder) is not a folder here"
        }
        return nil
    }

    /// STOP, the machine's or the project's own.
    func isStopped(_ record: TaskRecord) -> Bool { RegistroSwitches(paths: paths).stopped(project: Self.project(record)) }

    private func refused(_ run: String, _ held: Held, now: Date) -> Outcome {
        switch held {
        case .stopped: return .refused("STOP is on: \(run) waits; lampd resume to go on")
        case .role(let why): return .refused("\(run) waits: \(why)")
        case .predecessor(let other): return .refused("\(run) waits for \(other) to end")
        case .gone(let state): return .refused("\(run) is \(state?.rawValue ?? "not there")")
        case .heldBack(let why): return .refused("\(run) waits: \(why)")
        case .ended(let why):
            _ = try? cancelQueued(run, status: .done, reason: why, code: "role_ended", now: now)
            return .refused(why)
        case .draining: return .refused("\(run) waits: lampd is stopping")
        case .retriesOff:
            let why = "retries are off: a repair of failed work starts on the person's word, or with retries on"
            _ = try? cancelQueued(run, status: .failed, reason: why, code: Self.retriesOffCode, now: now, also: { tx, won in
                for wake in try WakeDesk.wakes(tx, of: won.id, [.queued]) { try WakeDesk.hold(tx, wake, .retryOff) }
            })
            return .refused("\(run): \(why)")
        case .home(.wait(let until, let count, let fresh)):
            // Uncharged: no attempt is spent, the run stays in its line until its time.
            if fresh { AgentHomeBusy.keep(paths, run: run, until: until, count: count, now: now) }
            return .refused("\(run) waits: its role's home is busy (deferral \(count) of \(AgentHomeBusy.maxDeferrals))")
        case .home(.refuse(let why)):
            guard let record = try? cancelQueued(run, status: .failed, reason: why, code: AgentHomeBusy.code, now: now) else { return .refused("\(run) was moved by somebody else") }
            try? RegistroStore(paths: paths).append([RegistroEvent(at: now, .created(rejectedItem(record, why: why, now: now)))])
            return .refused(why)
        case .folder(let why):
            // Written after the rollback: who waits first goes first.
            folderWaits(run, now: now)
            return .refused("\(run) waits: \(why)")
        case .stale(let stale):
            _ = try? cancelQueued(run, status: stale.status, reason: stale.words, code: stale.code, now: now, also: { try CheckoutDesk(paths: paths).letGo($0, $1, stale) })
            return .refused(stale.words)
        case .cap(let park):
            guard let record = try? cancelQueued(run, status: .suspended, reason: park.reason, code: "cap", now: now) else { return .refused("\(run) was moved by somebody else") }
            let item = (try? writePark(park, record: record, now: now)) ?? "?"
            return .parked(item: item, reason: park.reason)
        case .rejected(let why):
            guard let record = try? cancelQueued(run, status: .failed, reason: why, code: "queued_run_claim_rejected", now: now) else { return .refused("\(run) was moved by somebody else") }
            try? RegistroStore(paths: paths).append([RegistroEvent(at: now, .created(rejectedItem(record, why: why, now: now)))])
            return .refused(why)
        }
    }

    /// A queued run that will not start: cancelled with its code, its execution as it is left.
    private func cancelQueued(_ run: String, status: TaskRecord.Status, reason: String, code: String, now: Date,
                              also: (StoreTransaction, Engine.Run) throws -> Void = { _, _ in }) throws -> TaskRecord? {
        try ledger.transact(now: now) { tx in
            let moved = try tx.move(Engine.Run.self, run, seen: .queued, event: .cancel, by: "dispatcher") {
                $0.errorCode = code
                $0.detail = reason
                $0.workStarted = false
                $0.endedAt = tx.at
            }
            guard let won = moved.won, var record = try tx.record(won.execution) else { return nil }
            try also(tx, won)
            record.status = status
            record.reason = reason
            record.at = tx.at
            try tx.put(record)
            return record
        }
    }

    func rejectedItem(_ record: TaskRecord, why: String, now: Date) -> RegistroItem {
        RegistroItem(id: "start-\(record.id)-\(Int(now.timeIntervalSince1970))", kind: .blocked, title: "\(record.id) cannot start",
                     detail: "\(why). lampd task resume --id \(record.id) to try it again.", owner: ItemOwner(project: Self.project(record), role: record.team?.role),
                     account: TaskRunner.account(record.spec), author: record.team?.role ?? "lampd", source: ItemSource(text: why, via: ItemSource.executor), createdAt: now,
                     identityKey: "\(Self.project(record)):start:\(record.id)", waiting: .dependency, gesture: record.team == nil)
    }

    /// What `systemd-run` answered, over the row this start wrote and no other:
    /// the unit's own exec may have moved it on already.
    func settle(launch run: Engine.Run, record: TaskRecord, _ outcome: LaunchOutcome, now: Date) -> Outcome {
        switch outcome {
        case .launched:
            try? ledger.transact(now: now) { tx in
                if let won = try tx.move(Engine.Run.self, run.id, seen: .launching, event: .accepted, by: "dispatcher", change: { $0.launchedAt = tx.at }).won {
                    try tx.tell(won)
                }
            }
            return .launched(run: run.n, unit: run.unit)
        case .timedOut:
            try? ledger.transact(now: now) { tx in
                guard let won = try tx.move(Engine.Run.self, run.id, seen: .launching, event: .unanswered, by: "dispatcher",
                                            change: { $0.detail = "systemd-run did not answer" }).won else { return }
                try tx.tell(won)
                guard var after = try tx.record(run.execution) else { return }
                after.status = .unknown
                after.reason = "its start timed out"
                after.at = tx.at
                try tx.put(after)
            }
            return .launchTimedOut
        case .failed(let why):
            var after = record
            after.status = record.waitingOn.isEmpty ? .failed : .deferred
            after.reason = why
            end(run, seen: .launching, event: .launchRefused, by: "dispatcher", record: after, result: nil, now: now) {
                $0.errorCode = TaskRunRecord.launchFailedCode
                $0.detail = why
                $0.workStarted = false
            }
            return .launchFailed(why)
        }
    }
}

/// Points between the steps of a run where a check may stop the process.
/// Nothing sets it outside the checks.
package enum WorkFault: String, CaseIterable, Sendable {
    case cause, receipt, admitted, launching, launched, claimed, answered, kept, exited, ended
    case courierClaimed, courierSaid, courierWritten, courierNoted

    nonisolated(unsafe) package static var at: ((WorkFault) -> Void)?
    @inline(__always) static func reach(_ point: WorkFault) { at?(point) }
}
