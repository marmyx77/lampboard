import Foundation
import LampBoardCore

/// A queued run about a piece of work: its place in the line (E-Q4), whether it is still
/// wanted (E-Q8, E-Q9), and what its stop leaves (E-X4).
extension CheckoutDesk {

    // MARK: E-Q4

    /// A queued run's place in the line.
    static func place(_ tx: StoreTransaction, _ run: Engine.Run, wakes: [Engine.Wake], origin: String?, now: Date) throws -> QueueLine.Run {
        let reasons = wakes.map(WakeDesk.reason)
        var out = QueueLine.Run(id: run.id, createdAt: run.queuedAt ?? run.createdAt, reason: reasons.first { $0.isPerson } ?? reasons.first,
                                byPerson: origin == TaskRecord.Origin.person.rawValue || wakes.contains { $0.actorKind == RewakeThrottle.Actor.person.rawValue })
        let item = try tx.get(Engine.Execution.self, run.execution)?.item
        out.priority = 2
        if out.reason?.isRecovery == true { out.sourceEndedAt = try source(tx, run, item: item) }
        out.cleanContinuation = run.lane == .maxTurns
        guard let item, let row = try tx.get(Engine.Work.self, item) else {
            // About nothing in particular: behind work that is ready, before what is not.
            out.readiness = run.role == nil ? 0 : 2
            return out
        }
        out.readiness = try tx.unresolvedBlockers(of: item).isEmpty ? (row.state == .inProgress ? 0 : 1) : 3
        out.priority = QueueLine.priorities.firstIndex(of: row.priority) ?? 2
        out.personTask = try tx.isPersons(item)
        return out
    }

    private static func source(_ tx: StoreTransaction, _ run: Engine.Run, item: String?) throws -> Date? {
        if let before = try run.predecessor.flatMap({ try tx.get(Engine.Run.self, $0) }) { return before.endedAt }
        guard let item else { return nil }
        return try tx.query("SELECT max(r.endedAt) AS at FROM runs r JOIN executions e ON e.id = r.execution WHERE e.item = ?", [.text(item)]).first?["at"]?.text.flatMap(EngineRowCodec.date)
    }

    /// The starts since the last recovery's, and since the last of the oldest's: read again
    /// from the history, so that a service begun again counts the same.
    static func starts(_ tx: StoreTransaction, now: Date) throws -> (recovery: Int, oldest: Int) {
        let queued = try tx.all(Engine.Run.self, where: "state = 'queued'", order: "queuedAt, createdAt, id")
        guard queued.count > 1 else { return (0, 0) }
        let places = try queued.map { try place(tx, $0, wakes: try WakeDesk.wakes(tx, of: $0.id, [.queued]), origin: try tx.get(Engine.Execution.self, $0.execution)?.origin, now: now) }
        guard let since = QueueLine.historyStart(places, now: now) else { return (0, 0) }
        let begun = try tx.all(Engine.Run.self, where: "startedAt >= ?", [.text(EngineRowCodec.stamp(since))], order: "startedAt DESC, id LIMIT 16")
        let starts = try begun.map { run -> QueueLine.Start in
            let wakes = try tx.all(Engine.Wake.self, where: "run = ?", [.text(run.id)], order: "requestedAt, rowid")
            let one = try place(tx, run, wakes: wakes, origin: try tx.get(Engine.Execution.self, run.execution)?.origin, now: now)
            var start = QueueLine.Start(one, now)
            start.startedAt = run.startedAt
            return start
        }
        return QueueLine.counters(places, starts: starts, now: now)
    }

    // MARK: E-Q8, E-Q9

    /// Asked in the launch's own transaction, with the item read again: cancelled before a
    /// unit is asked for.
    func gone(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord) throws -> Stale? {
        guard record.team != nil, let item = record.item, let role = run.role else { return nil }
        let wakes = try WakeDesk.wakes(tx, of: run.id, [.queued])
        // Started by somebody's hand, and by no wake: theirs to judge.
        guard !wakes.isEmpty else { return nil }
        return try Self.stale(tx, run, item: item, role: role, wakes: wakes)
    }

    static func stale(_ tx: StoreTransaction, _ run: Engine.Run, item: String, role: String, wakes: [Engine.Wake]) throws -> Stale? {
        let f = try facts(tx, run, item: item, role: role, wakes: wakes)
        if let why = QueuedRun.stale(f) { return Stale(code: why.rawValue, words: words(why, item), status: .done) }
        // What it waits for, added since it was queued: not for somebody's words, an answer, or a stall's news.
        let blockers = try tx.unresolvedBlockers(of: item)
        if !blockers.isEmpty, !f.message, !f.afterResolution, !wakes.contains(where: { WakeDesk.reason($0) == .blockerStalled }) {
            return Stale(code: QueuedRun.Stale.dependenciesBlocked.rawValue, words: "\(item) waits for \(blockers.joined(separator: ", "))", status: .done)
        }
        return nil
    }

    static func facts(_ tx: StoreTransaction, _ run: Engine.Run, item: String, role: String, wakes: [Engine.Wake]) throws -> QueuedRun.Facts {
        let reasons = wakes.map(WakeDesk.reason)
        let row = try tx.get(Engine.Work.self, item)
        var f = QueuedRun.Facts(run: run.id, role: role)
        f.found = row != nil && row?.project == run.project
        f.state = row?.state
        f.owner = row?.role
        // One lock: free is this run's to take.
        f.lock = row?.run ?? run.id
        f.checkout = f.lock
        switch run.lane {
        case .maxTurns: f.again = .maxTurns
        case .quota: f.again = .accountWait
        case .restart, .preparation: f.again = .safeReplacement
        default: f.again = .other
        }
        f.afterResolution = reasons.contains { $0 == .personAnswered || $0 == .decisionResolved }
        f.interactionWake = f.afterResolution
        f.answersOwnBlock = f.afterResolution
        f.answersUnstarted = f.afterResolution
        f.message = wakes.contains { WakeDesk.words($0) != nil && $0.actorKind == RewakeThrottle.Actor.person.rawValue }
        f.resume = reasons.contains(.taskResumed)
        f.childrenReport = reasons.contains(.childrenCompleted)
        f.assignedWake = reasons.contains(.assigned)
        f.dependenciesBlocked = try !tx.unresolvedBlockers(of: item).isEmpty
        f.parkApplies = !reasons.isEmpty && reasons.allSatisfy { $0 == .continuationNeeded || $0 == .livenessContinuation }
        f.parks = f.parkApplies ? ContinuationSummary.parks(try tx.summary(item)) : false
        let last = try tx.query("SELECT r.state AS state FROM runs r JOIN executions e ON e.id = r.execution WHERE e.item = ? AND r.id <> ? ORDER BY r.createdAt DESC, r.n DESC LIMIT 1", [.text(item), .text(run.id)])
        f.reconciliation = last.first?["state"]?.text == RunState.unknown.rawValue
        return f
    }

    static func words(_ why: QueuedRun.Stale, _ item: String) -> String {
        switch why {
        case .waitingForResponse: return "\(item) waits for an answer"
        case .reconciliation: return "a run of \(item) may still be going: lampd task resume, once it is known"
        case .dependenciesBlocked: return "\(item) waits for others"
        case .notFound: return "\(item) is no piece of work of this team any more"
        case .ownerChanged: return "\(item) is another's now"
        case .terminal: return "\(item) has ended"
        case .notInProgress: return "\(item) is not in progress any more"
        case .lockChanged: return "\(item) is in another run's hands"
        case .blocked: return "\(item) is blocked"
        case .reviewerChanged: return "\(item) is for another to look at"
        case .waitingOnReview: return "\(item) waits to be looked at"
        case .inBacklog: return "\(item) is for later"
        }
    }

    /// What such a run carried, in the write that cancels it: a wait waits; what nobody
    /// wants any more is nobody's.
    func letGo(_ tx: StoreTransaction, _ run: Engine.Run, _ stale: Stale) throws {
        let item = try tx.get(Engine.Execution.self, run.execution)?.item
        for wake in try WakeDesk.wakes(tx, of: run.id, [.queued]) {
            if wake.item != item { try WakeDesk.hold(tx, wake, .gathering) }
            else if stale.code == QueuedRun.Stale.dependenciesBlocked.rawValue { try WakeDesk.hold(tx, wake, .dependency) }
            else if stale.code == QueuedRun.Stale.reconciliation.rawValue || stale.code == QueuedRun.Stale.lockChanged.rawValue { try WakeDesk.hold(tx, wake, .itemHeld) }
            else { try WakeDesk.cancel(tx, wake, stale.words) }
        }
    }

    /// What a wake about a piece of work waits for, before any run is made of it (E-W8).
    static func waits(_ tx: StoreTransaction, _ wake: Engine.Wake) throws -> WakeAdmission.Hold? {
        guard let item = try WakeDesk.taskKey(tx, wake), let row = try tx.get(Engine.Work.self, item) else { return nil }
        let reason = WakeDesk.reason(wake), words = WakeDesk.words(wake) != nil
        if !words, reason != .personAnswered, reason != .blockerStalled {
            let blockers = try tx.unresolvedBlockers(of: item)
            if !blockers.isEmpty { return .dependency }
        }
        if case .live(let other) = try holder(tx, row, asking: wake.run), let run = try tx.get(Engine.Run.self, other), run.role != wake.role { return .itemHeld }
        return nil
    }

    // MARK: E-X4

    /// A run stopped while it waited: nothing works on what it was for any more, and it is to
    /// be done again. What it was for is its own item and its wakes' (lane run's E-X4 case);
    /// another run of it, or another's that is alive and about it, is left as it is.
    // theirs: server/src/services/heartbeat/stopped-waiting-task.ts#returnStoppedWaitingTaskToTodo at dadbc495
    static func stoppedWaiting(_ tx: StoreTransaction, _ run: Engine.Run) throws {
        guard run.startedAt == nil, let role = run.role else { return }
        for (item, _) in try about(tx, run) {
            guard let row = try tx.get(Engine.Work.self, item), row.state == .inProgress, row.project == run.project, row.role == role,
                  row.run == nil || row.run == run.id else { continue }
            let others = try tx.all(Engine.Run.self, where: "id <> ? AND execution IN (SELECT id FROM executions WHERE item = ?)", [.text(run.id), .text(item)])
            guard !others.contains(where: { $0.state.isOpen }), try !wantedByAnother(tx, item, not: run) else { continue }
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
        for other in try tx.all(Engine.Run.self, where: "state IN (\(live)) AND id != ?", [.text(run.id)], order: "createdAt, n")
        where try about(tx, other).contains(where: { $0.item == item }) { return true }
        return false
    }

    // MARK: E-W15

    /// Given to another: what the one before had in line about it, and never started, is
    /// over; its wakes are nobody's. A run of anybody else is left alone.
    static func takeFrom(_ tx: StoreTransaction, _ item: String, role: String, project: String, code: String = "item_reassigned") throws {
        let queued = try tx.all(Engine.Run.self, where: "project = ? AND role = ? AND state IN ('queued', 'scheduled') AND execution IN (SELECT id FROM executions WHERE item = ?)",
                                [.text(project), .text(role), .text(item)])
        for run in queued {
            guard try tx.move(Engine.Run.self, run.id, seen: run.state, event: .cancel, by: "work", change: {
                $0.errorCode = code
                $0.detail = "\(item) was given to another"
                $0.workStarted = false
                $0.endedAt = tx.at
            }).won != nil, var record = try tx.record(run.execution) else { continue }
            record.status = .done
            record.reason = "\(item) was given to another"
            record.at = tx.at
            try tx.put(record)
        }
        for wake in try WakeDesk.wakes(tx, .init(project: project, role: role), WakeDesk.waiting + [.queued]) where wake.item == item && !WakeDesk.reason(wake).isDerived {
            try WakeDesk.cancel(tx, wake, "\(item) was given to another")
        }
    }

    /// Its role woken for it, once for each time it is given; not for later, and not a role
    /// that takes its own in its own run.
    @discardableResult
    static func wake(_ tx: StoreTransaction, _ row: Engine.Work, by: WorkCaller, key: String? = nil, automatic: Bool) throws -> Bool {
        guard let role = row.role, row.state != .backlog, !row.state.isOver else { return false }
        let n = try tx.fact(row.item)["assignment"]?.int ?? 0
        let key = key ?? "assigned:\(row.item):\(n)"
        let scope = WakeDesk.Scope(project: row.project, role: role)
        switch by {
        case .person:
            return try WakeDesk.request(tx, WakeDesk.make(scope, .assigned, source: .assignment, item: row.item, by: .person, "you", key: key, at: tx.at)).made
        case .run(let id, let project, let actor):
            guard DependencyWake.wakesOnCheckout(byRole: "\(project)/\(actor)", isRole: true, owner: "\(row.project)/\(role)", run: id) else { return false }
            return try WakeRound.ask(tx, WakeDesk.make(scope, .assigned, source: .assignment, item: row.item, by: .role, "\(project)/\(actor)", key: key, at: tx.at), automatic: automatic)
        case .agent:
            return try WakeRound.ask(tx, WakeDesk.make(scope, .assigned, source: .assignment, item: row.item, by: .lampd, "registro", key: key, at: tx.at), automatic: automatic)
        }
    }
}

extension StoreTransaction {
    /// The person's, or part of what is.
    func isPersons(_ item: String) throws -> Bool {
        var seen: Set<String> = [], one: String? = item
        while let item = one, seen.insert(item).inserted {
            if try fact(item)["assignedBy"]?.text == WorkCaller.person.name { return true }
            one = try query("SELECT other FROM workLinks WHERE item = ? AND kind = 'child_of'", [.text(item)]).first?["other"]?.text
        }
        return false
    }
}
