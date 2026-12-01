// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/routines.ts, `dispatchRoutineRun` and `findLiveExecutionIssue`, and
// server/src/services/routine-execution-status.ts, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a lock of a file in place of a row's; who carries it out is handed in.
// See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

extension RoutineDesk {

    /// Who carries a run out: makes its item, and wakes whose it is. Lane 2's.
    public struct Dispatch {
        public var make: (Engine.RoutineRun, RoutineOrder, _ project: String, _ role: String) throws -> String
        public var wake: (_ item: String) throws -> Void
        public var unmake: (_ item: String) throws -> Void
        public init(make: @escaping (Engine.RoutineRun, RoutineOrder, String, String) throws -> String, wake: @escaping (String) throws -> Void,
                    unmake: @escaping (String) throws -> Void) {
            self.make = make
            self.wake = wake
            self.unmake = unmake
        }
    }

    // MARK: what an item came to

    public enum Item: Equatable, Sendable {
        /// A run of it waits or works.
        case live
        case finished, failed(String)
        /// There, and nobody works at it now.
        case still
    }

    /// What the engine says of an item: its wakes and the runs that had them.
    static func item(_ tx: StoreTransaction, _ id: String) throws -> Item {
        let rows = try tx.query("SELECT w.state AS wake, r.state AS run, r.errorCode AS code FROM wakes w LEFT JOIN runs r ON r.id = w.run WHERE w.id = ? OR w.item = ? ORDER BY w.requestedAt DESC, w.rowid DESC",
                                [.text(id), .text(id)])
        for row in rows where row["wake"]?.text.flatMap(WakeState.init).map(WakeState.open.contains) == true { return .live }
        for row in rows where row["run"]?.text.flatMap(RunState.init).map({ !$0.isEnded }) == true { return .live }
        if let work = try tx.get(Engine.Work.self, id) {
            if work.state == .done { return .finished }
            if work.state == .cancelled { return .failed("cancelled") }
        }
        guard let last = rows.first else { return .still }
        switch (last["wake"]?.text.flatMap(WakeState.init), last["run"]?.text.flatMap(RunState.init)) {
        case (_, .succeeded?): return .finished
        case (_, let run?): return .failed(last["code"]?.text ?? run.rawValue.replacingOccurrences(of: "_", with: " "))
        case (.skipped?, _), (.cancelled?, _): return .failed("its wake was \(last["wake"]?.text ?? "not taken")")
        default: return .still
        }
    }

    // MARK: dispatch

    /// A received run carried out: it is `item_created` only after the wake is
    /// queued; when it cannot be, its item is taken back and the run has failed.
    /// One routine at a time, whoever asks, so that two at once see each other's.
    public func dispatch(_ id: String, _ d: Dispatch) throws -> Engine.RoutineRun {
        guard RoutineID.isOne(id, "run"), let first = try store.read({ try $0.get(Engine.RoutineRun.self, id) }) else { throw Problem("no run \(id)") }
        return try FileLock.with(paths.stateDirectory + "/routine-\(first.routine).lock") {
            guard let run = try store.read({ try $0.get(Engine.RoutineRun.self, id) }), run.state == .received, let order = RoutineOrder(run.payload) else {
                throw Problem("a \(first.state.rawValue) run is not dispatched")
            }
            guard let routine = try routine(run.routine) else { throw Problem("no routine \(run.routine)") }
            let detail = try store.read { try Self.detail($0, run: id) }
            let role = detail?.role ?? routine.role
            if let why = try unassignable(routine.project, role) { return try fail(run, "cannot be given to \(role ?? "nobody"): \(why)") }
            if let joined = try joining(routine, run, detail?.fingerprint ?? "") { return joined }
            return try carry(run, order, routine.project, role!, d)
        }
    }

    private func carry(_ run: Engine.RoutineRun, _ order: RoutineOrder, _ project: String, _ role: String, _ d: Dispatch) throws -> Engine.RoutineRun {
        var item: String?
        do {
            let made = try d.make(run, order, project, role)
            item = made
            try d.wake(made)
            return try settle(run, .create) { $0.item = made }
        } catch {
            if let item { try? d.unmake(item) }
            return try fail(run, "\(error)")
        }
    }

    /// The same work is live already: it joins that one, or is skipped, as its policy says (R05).
    private func joining(_ routine: Engine.Routine, _ run: Engine.RoutineRun, _ fingerprint: String) throws -> Engine.RoutineRun? {
        let live = try store.read { tx in
            try tx.all(Engine.RoutineRun.self, where: "routine = ? AND id <> ? AND state = 'item_created' AND item IS NOT NULL", [.text(routine.id), .text(run.id)], order: "createdAt DESC, id DESC").first { other in
                try Self.detail(tx, run: other.id)?.fingerprint == fingerprint && Self.item(tx, other.item!) == .live
            }
        }
        switch RoutineConcurrency.outcome(routine.concurrency, live: live != nil) {
        case .queued: return nil
        case .coalesced:
            return try settle(run, .coalesce) {
                ($0.into, $0.item, $0.endedAt) = (live!.id, live!.item, now())
            }
        case .skipped:
            return try settle(run, .skip) {
                ($0.into, $0.item, $0.error, $0.endedAt) = (live!.id, live!.item, "running", now())
            }
        }
    }

    private func fail(_ run: Engine.RoutineRun, _ why: String) throws -> Engine.RoutineRun {
        try settle(run, .fail) { ($0.error, $0.endedAt) = (why, now()) }
    }

    private func settle(_ run: Engine.RoutineRun, _ event: RoutineRunState.Event, _ change: (inout Engine.RoutineRun) -> Void) throws -> Engine.RoutineRun {
        switch try store.write({ try $0.move(Engine.RoutineRun.self, run.id, seen: run.state, event: event, by: "dispatch", change: change) }) {
        case .moved(let row), .same(let row): return row
        case .refused(_, let why): throw Problem(why)
        case .lost: throw Problem("it changed meanwhile")
        }
    }

    /// Every run received, oldest first.
    /// - Parameter sources: only the runs that came this way; nil for all.
    public func dispatchAll(_ d: Dispatch, only: Int = 25, sources: Set<Source>? = nil) throws -> [Engine.RoutineRun] {
        var waiting = try store.read { try $0.all(Engine.RoutineRun.self, where: "state = 'received'", order: "createdAt, dueAt, id") }
        if let sources {
            waiting = try store.read { tx in try waiting.filter { try Self.detail(tx, run: $0.id).map { sources.contains($0.source) } ?? false } }
        }
        return waiting.prefix(only).compactMap { try? dispatch($0.id, d) }
    }

    // MARK: what became of them (R30)

    /// The runs whose item is over are over as it is: a bounded page at a time,
    /// from where the last look ended; one that still has a run waits for it.
    /// - Returns: what changed, and where to look from next; nil when the end was reached.
    public func reconcile(after: String? = nil, page: Int = 100) throws -> (changed: [Engine.RoutineRun], next: String?) {
        let rows = try store.read { tx in
            try tx.all(Engine.RoutineRun.self, where: "state = 'item_created' AND item IS NOT NULL AND id > ?", [.text(after ?? "")], order: "id")
        }
        var changed: [Engine.RoutineRun] = []
        for run in rows.prefix(page) {
            switch try store.read({ try Self.item($0, run.item!) }) {
            case .live, .still: continue
            case .finished: if let row = try? settle(run, .complete, { $0.endedAt = now() }) { changed.append(row) }
            case .failed(let why): if let row = try? fail(run, why) { changed.append(row) }
            }
        }
        if after == nil { changed += try passed() }
        return (changed, rows.count > page ? rows[page - 1].id : nil)
    }

    /// One that failed and whose task was taken up again and passed: it failed, and
    /// that it passed is written beside it. Looked for among the last of them.
    private func passed() throws -> [Engine.RoutineRun] {
        let failed = try store.read { tx in
            try tx.all(Engine.RoutineRun.self, where: "state = 'failed' AND item IS NOT NULL AND id IN (SELECT run FROM routineRunDetails WHERE passedAt IS NULL) AND endedAt > ?",
                       [.text(EngineRowCodec.stamp(now().addingTimeInterval(-30 * 86_400)))], order: "endedAt DESC, id").prefix(100)
        }
        return try failed.filter { run in
            guard try store.read({ try Self.item($0, run.item!) }) == .finished else { return false }
            return try store.write { try !$0.query("UPDATE routineRunDetails SET passedAt = ? WHERE run = ? AND passedAt IS NULL RETURNING run", [.text(EngineRowCodec.stamp($0.at)), .text(run.id)]).isEmpty }
        }
    }
}
