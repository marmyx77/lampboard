import Foundation
import LampBoardCore

/// Who has an item in hand (E-Q15, E-Q5): its row in `work`, and the one run on it.
/// Every answer is one transaction, so that of two that ask at once one has it and the
/// other is told who.
struct CheckoutDesk {
    let paths: LampDPaths

    enum Taken: Equatable {
        /// - Parameter from: the ended run whose hold it took over.
        case taken(Engine.Work, from: String?)
        case mine(Engine.Work)
        case refused(Checkout.Refusal)
    }

    // MARK: taking

    /// The item for one run of a role.
    /// - Parameter expected: the states whoever asks believes it may be in.
    static func take(_ tx: StoreTransaction, _ item: String, run: Engine.Run, role: WakeDesk.Scope, expected: [WorkState] = Checkout.expected,
                     paused: String? = nil, by: String) throws -> Taken {
        guard let row = try tx.get(Engine.Work.self, item), row.project == role.project else { return .refused(.noItem) }
        // A run that has ended, or is being stopped, takes nothing more.
        guard run.state == .running else { return .refused(.conflict(state: row.state, role: row.role, run: row.run)) }
        let found = Checkout.Found(state: row.state, role: row.role, holder: try holder(tx, row, asking: run.id), paused: paused,
                                   blockers: try tx.unresolvedBlockers(of: item))
        switch Checkout.decide(found, role: role.role, expected: expected) {
        case .refused(let why): return .refused(why)
        case .mine: return .mine(row)
        case .take(let from):
            let now = tx.at
            let moved = try tx.move(Engine.Work.self, item, seen: row.state, version: row.version, event: .checkout, by: by) {
                $0.role = role.role
                $0.run = run.id
                $0.lockedAt = now
            }
            switch moved {
            case .moved(let won):
                if row.state == .blocked { try tx.unblock(item) }
                try note(tx, run: run.id, "work.taken", item, from: from)
                return .taken(won, from: from)
            case .same:
                // In progress already: the hold alone is written.
                guard try tx.claim(Engine.Work.self, item, column: "run", seen: row.run.map { .text($0) } ?? .null,
                                   set: ["run": .text(run.id), "lockedAt": .text(EngineRowCodec.stamp(now)), "role": .text(role.role)], by: by),
                      let won = try tx.get(Engine.Work.self, item) else { return .refused(.conflict(state: row.state, role: row.role, run: row.run)) }
                try note(tx, run: run.id, "work.taken", item, from: from)
                return .taken(won, from: from)
            case .refused, .lost: return .refused(.conflict(state: row.state, role: row.role, run: row.run))
            }
        }
    }

    /// Whose the hold on it is.
    static func holder(_ tx: StoreTransaction, _ row: Engine.Work, asking run: String?) throws -> Checkout.Holder {
        guard let on = row.run else { return .nobody }
        if on == run { return .mine }
        guard let other = try tx.get(Engine.Run.self, on), !other.state.isEnded else { return .over(on) }
        return .live(on)
    }

    /// Let go by the run that has it, and where it stands after: `release` gives it back,
    /// `review` and `block` say what it waits for.
    static func letGo(_ tx: StoreTransaction, _ item: String, run: String, event: WorkState.Event, by: String) throws -> Checkout.Refusal? {
        guard let row = try tx.get(Engine.Work.self, item) else { return .noItem }
        guard row.run == run else { return .conflict(state: row.state, role: row.role, run: row.run) }
        let moved = try tx.move(Engine.Work.self, item, seen: row.state, version: row.version, event: event, by: by) {
            $0.run = nil
            $0.lockedAt = nil
        }
        switch moved {
        case .moved: break
        case .same: try free(tx, item, run: run, by: by)
        case .refused, .lost: return .conflict(state: row.state, role: row.role, run: row.run)
        }
        try note(tx, run: run, "work.\(event.rawValue)", item, from: nil)
        return nil
    }

    /// The hold gone, and nothing else of it changed.
    static func free(_ tx: StoreTransaction, _ item: String, run: String, by: String) throws {
        _ = try tx.claim(Engine.Work.self, item, column: "run", seen: .text(run), set: ["run": .null, "lockedAt": .null], by: by)
    }

    static func note(_ tx: StoreTransaction, run: String, _ kind: String, _ item: String, from: String?) throws {
        var payload: [String: Engine.JSON] = ["item": .string(item)]
        if let from { payload["from"] = .string(from) }
        try tx.note(run: run, kind: kind, by: "work", payload: .object(payload))
    }

    // MARK: the engine's hooks

    /// Called in the claim's own transaction, when a run becomes `running`: what it wakes
    /// for is checked out for it, or is said to be somebody else's (`stale` ends it then).
    func claimed(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord) throws {
        guard let team = record.team else { return }
        let scope = WakeDesk.Scope(project: team.project, role: team.role)
        for (item, reason) in try Self.about(tx, run) {
            guard let row = try tx.get(Engine.Work.self, item) else { continue }
            let answered = reason == WakeReason.personAnswered.rawValue
            let ready = try tx.unresolvedBlockers(of: item).isEmpty
            let auto = Checkout.auto(reason: reason, state: row.state, owner: row.role, role: team.role, ready: ready)
                || (answered && row.role == team.role && Checkout.expectedOfAnswer.contains(row.state))
            guard auto else { continue }
            _ = try Self.take(tx, item, run: run, role: scope, expected: answered ? Checkout.expectedOfAnswer + Checkout.expected : Checkout.expected, by: "exec")
        }
    }

    /// Called in the end's own write, with how it ended: every item it had is let go. Where
    /// it stands is what its agent said; one in which nothing worked goes back to be done.
    func ended(_ tx: StoreTransaction, _ run: Engine.Run, well: Bool) throws {
        for row in try tx.all(Engine.Work.self, where: "run = ?", [.text(run.id)]) {
            if run.workStarted == false, row.state == .inProgress {
                _ = try Self.letGo(tx, row.item, run: run.id, event: .release, by: "end")
            } else {
                try Self.free(tx, row.item, run: run.id, by: "end")
            }
        }
    }

    /// Why a queued run waits for its item: another run has it in hand, or it waits for
    /// others. Asked in the launch's own transaction.
    func held(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord) throws -> String? {
        guard record.team != nil else { return nil }
        for (item, _) in try Self.about(tx, run) {
            guard let row = try tx.get(Engine.Work.self, item), case .live(let other) = try Self.holder(tx, row, asking: run.id) else { continue }
            return "\(item) is in the hands of \(row.role.map { "\($0), " } ?? "")\(other)"
        }
        return nil
    }

    /// Why a run is not wanted any more: what it answers, what it is called, and how its
    /// task is left.
    struct Stale: Error, Equatable {
        var code: String
        var words: String
        var status: TaskRecord.Status
    }

    /// Asked in the launch's own transaction: cancelled before a unit is asked for.
    func gone(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord) throws -> Stale? { nil }

    /// What such a run carried, in the write that cancels it.
    func letGo(_ tx: StoreTransaction, _ run: Engine.Run, _ stale: Stale) throws {
        for wake in try WakeDesk.wakes(tx, of: run.id, [.queued]) { try WakeDesk.hold(tx, wake, .gathering) }
    }

    /// Called at the last look before anything is spawned.
    func stale(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord) throws -> Stale? {
        guard record.team != nil, let item = record.item, let row = try tx.get(Engine.Work.self, item) else { return nil }
        if case .live(let other) = try Self.holder(tx, row, asking: run.id) {
            let why = Checkout.Refusal.conflict(state: row.state, role: row.role, run: other)
            return Stale(code: why.code, words: why.words(item), status: .suspended)
        }
        return nil
    }

    /// The pieces of work a run is about, each with why it woke: its own, then its wakes'.
    static func about(_ tx: StoreTransaction, _ run: Engine.Run) throws -> [(item: String, reason: String?)] {
        var out: [(String, String?)] = []
        let wakes = try tx.all(Engine.Wake.self, where: "run = ? AND item IS NOT NULL AND state IN ('queued', 'claimed')", [.text(run.id)], order: "requestedAt, rowid")
        if let own = try tx.get(Engine.Execution.self, run.execution)?.item {
            out.append((own, wakes.first { $0.item == own }?.reason))
        }
        for wake in wakes { if let item = wake.item, !out.contains(where: { $0.0 == item }) { out.append((item, wake.reason)) } }
        return out
    }
}

extension StoreTransaction {

    /// What it waits for that has not ended: cancelled is not done, and one that nobody
    /// knows is not either.
    func unresolvedBlockers(of item: String) throws -> [String] {
        try query("SELECT l.other AS other FROM workLinks l LEFT JOIN work w ON w.item = l.other WHERE l.item = ? AND l.kind = 'blocked_by' AND coalesce(w.state, '') <> 'done' ORDER BY l.other",
                  [.text(item)]).compactMap { $0["other"]?.text }
    }

    func blockers(of item: String) throws -> [String] {
        try query("SELECT other FROM workLinks WHERE item = ? AND kind = 'blocked_by' ORDER BY other", [.text(item)]).compactMap { $0["other"]?.text }
    }

    /// It is worked on again: the cycle in which it was blocked is over.
    func unblock(_ item: String) throws {
        try query("UPDATE workFacts SET blockedAt = NULL, blockedBy = NULL, updatedAt = ? WHERE item = ?", [.text(EngineRowCodec.stamp(at)), .text(item)])
    }

    /// The facts beside a piece of work, one row each.
    func fact(_ item: String, _ set: [(String, SQLValue)]) throws {
        let now: SQLValue = .text(EngineRowCodec.stamp(at))
        try query("INSERT INTO workFacts (item, assignment, updatedAt) VALUES (?, 0, ?) ON CONFLICT (item) DO NOTHING", [.text(item), now])
        guard !set.isEmpty else { return }
        try query("UPDATE workFacts SET \(set.map { "\($0.0) = ?" }.joined(separator: ", ")), updatedAt = ? WHERE item = ?", set.map(\.1) + [now, .text(item)])
    }

    func fact(_ item: String) throws -> [String: SQLValue] { try query("SELECT * FROM workFacts WHERE item = ?", [.text(item)]).first ?? [:] }
    func factDate(_ item: String, _ column: String) throws -> Date? { try fact(item)[column]?.text.flatMap(EngineRowCodec.date) }
}

extension CheckoutDesk {

    /// A queued run's place in the line (E-Q4).
    static func place(_ tx: StoreTransaction, _ run: Engine.Run, wakes: [Engine.Wake], origin: String?, now: Date) throws -> QueueLine.Run {
        let reasons = wakes.map(WakeDesk.reason)
        return QueueLine.Run(id: run.id, createdAt: run.queuedAt ?? run.createdAt, reason: reasons.first { $0.isPerson } ?? reasons.first,
                             byPerson: origin == TaskRecord.Origin.person.rawValue || wakes.contains { $0.actorKind == RewakeThrottle.Actor.person.rawValue })
    }

    /// The starts since the last recovery's, and since the last of the oldest's.
    static func starts(_ tx: StoreTransaction, now: Date) throws -> (recovery: Int, oldest: Int) { (0, 0) }

    /// A run stopped while it waited (E-X4): it never started, so nothing works on what it
    /// was for. An item of its role in progress, held by nobody else and wanted by no other
    /// run that is alive, is to do again; anything somebody else has picked up stays theirs.
    // theirs: server/src/services/heartbeat/stopped-waiting-task.ts#returnStoppedWaitingTaskToTodo at dadbc495
    static func stoppedWaiting(_ tx: StoreTransaction, _ run: Engine.Run) throws {
        guard run.startedAt == nil, let role = run.role else { return }
        for (item, _) in try about(tx, run) {
            guard let row = try tx.get(Engine.Work.self, item), row.state == .inProgress, row.project == run.project, row.role == role,
                  row.run == nil || row.run == run.id, try !wantedByAnother(tx, item, not: run) else { continue }
            let moved = try tx.move(Engine.Work.self, item, seen: row.state, version: row.version, event: .release, by: "stop") {
                $0.run = nil
                $0.lockedAt = nil
            }
            guard moved.won != nil else { continue }
            try tx.note(run: run.id, kind: "work.release", by: "stop", payload: .object([
                "item": .string(item), "previous": .string(row.state.rawValue), "reason": .string("stopped_while_waiting")]))
        }
    }

    /// Another run that is alive is about the item: its own, or by a wake.
    private static func wantedByAnother(_ tx: StoreTransaction, _ item: String, not run: Engine.Run) throws -> Bool {
        let live = RunState.live.map { "'\($0.rawValue)'" }.joined(separator: ", ")
        let others = try tx.all(Engine.Run.self, where: "state IN (\(live)) AND id != ?", [.text(run.id)], order: "createdAt, n")
        for other in others where try about(tx, other).contains(where: { $0.item == item }) { return true }
        return false
    }
}
