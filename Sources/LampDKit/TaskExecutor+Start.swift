import Foundation
import LampBoardCore

/// A start: an execution and a queued run, then its dispatch (§10).
extension TaskExecutor {

    // MARK: start

    /// - Parameter startedBy: the agent that handed it in, as `Caller` said it (its role, or «agent»):
    ///   kept by lampd beside the execution, never read from the spec (D370).
    /// - Parameter item: the piece of work it carries, whose session it keeps (E-S1): a first task's own.
    public func start(_ spec: TaskSpec, origin: TaskRecord.Origin, team: TaskRecord.TeamRef? = nil,
                      rotatedFrom: String? = nil, instructionsAtStart: String? = nil, startedBy: String? = nil, item: String? = nil, now: Date) -> Outcome {
        if let problem = agents.problem(spec) { return .refused(problem) }
        guard Self.validId(spec.id) else { return .refused("a task id is letters, digits, «.», «_» and «-», 80 at most") }
        // Whoever starts a run to be spoken to may speak as the person to it: the person alone (E-X5).
        if spec.steer == true, origin != .person { return .refused("only the person starts a run to be spoken to while it goes: \(spec.id) was not started") }
        let record = TaskRecord(id: spec.id, spec: spec, origin: origin, team: team, status: .ready,
                                rotatedFrom: rotatedFrom, instructionsAtStart: instructionsAtStart, item: item, at: now)
        return launch(record, now: now, attaching: { tx, _ in
            if let startedBy { try tx.set(Self.agentKey(spec.id), to: startedBy, by: "lampd") }
        }) { known in
            guard let known else { return nil }
            switch known.status {
            case .unknown:
                return "\(spec.id): its last start or run was cut short; it is never started again by itself: lampd task resume --id \(spec.id)"
            case .deferred: return "\(spec.id) waits on \(known.waitingOn.joined(separator: ", ")): lampd task resume --id \(spec.id)"
            case .suspended: return "\(spec.id) is suspended (\(known.reason ?? "a cap")): lampd task resume --id \(spec.id)"
            // Dropped on the person's word: never started again, by anybody (D346, «Drop it»).
            case .dropped: return Self.droppedWords(spec.id)
            case .ready, .done, .failed: return nil
            }
        }
    }

    /// The run's row, queued, then its dispatch. `refusal` is asked in the
    /// transaction, against the execution as it is at that moment.
    func launch(_ proposed: TaskRecord, now: Date, attaching: (StoreTransaction, Engine.Run) throws -> Void = { _, _ in },
                refusal: (TaskRecord?) throws -> String?) -> Outcome {
        let windows = self.windows(proposed.spec)
        let gate = proposed.team.flatMap { team in roleGate(team.project, team.role).map { "\(team.role) of \(team.project) may not run: \($0)" } }
        enum Decision { case refuse(String), park(ExecutorCaps.Park, TaskRecord), capped(BudgetBook.Block), go(String) }
        let decision: Decision
        do {
            decision = try ledger.transact(now: now) { tx -> Decision in
                let open = try tx.openRuns(of: proposed.id)
                if let last = open.last, last.state != .launchUnsure { return .refuse("\(proposed.id) is running (run \(last.n), \(last.state.rawValue))") }
                if let why = try refusal(try tx.record(proposed.id)) { return .refuse(why) }
                if let why = try held(tx, proposed) ?? gate {
                    // Held by its cap: kept to go on after a raise, not refused.
                    var record = proposed
                    guard try BudgetBook(tx, windows: budgetWindows).hold(Self.work(record)) != nil, open.isEmpty,
                          let block = try budget(record, run: try tx.nextRun(of: record.id), tx: tx), block.incident != nil else { return .refuse(why) }
                    try park(&record, block, tx: tx)
                    return .capped(block)
                }
                if let last = open.last { return .refuse("\(proposed.id): run \(last.n) may have started: lampd task stop --id \(proposed.id), or wait") }
                var record = proposed
                if case .park(let park) = try admit(record, windows: windows, tx: tx, now: now) {
                    record.status = .suspended
                    record.reason = park.reason
                    try tx.put(record)
                    return .park(park, record)
                }
                // Held for it here, with the run; what only others' holds are in the way of waits its turn.
                if let block = try budget(record, run: try tx.nextRun(of: record.id), tx: tx), block.incident != nil {
                    try park(&record, block, tx: tx)
                    return .capped(block)
                }
                try tx.put(record)
                let run = try Self.queue(tx, record, by: "admission")
                try attaching(tx, run)
                return .go(run.id)
            }
        } catch {
            return .refused("\(error)")
        }
        switch decision {
        case .refuse(let why):
            return .refused(why)
        case .park(let park, let record):
            let item = (try? writePark(park, record: record, now: now)) ?? "?"
            return .parked(item: item, reason: park.reason)
        case .capped(let block):
            _ = try? Store.open(paths).flush()
            return .parked(item: budgetItem(block), reason: block.reason)
        case .go(let run):
            let outcome = dispatch(run, windows: windows, now: now)
            // Not refused: it waits, and goes by itself when what it waits for does.
            if case .refused(let why) = outcome, let row = (try? Store.open(paths).read { try $0.get(Engine.Run.self, run) }) ?? nil, row.state == .queued {
                return .queued(run: row.n, reason: why)
            }
            return outcome
        }
    }

    /// Why its role does not run, from the role's own row: paused, or not there yet, or no more.
    func held(_ tx: StoreTransaction, _ record: TaskRecord) throws -> String? {
        guard let team = record.team else { return nil }
        let scope = WakeDesk.Scope(project: team.project, role: team.role)
        if let why = try tx.notInvokable(scope) { return "\(team.role) of \(team.project) may not run: \(why)" }
        return try tx.pause(of: scope).map { "\(team.role) of \(team.project) may not run: \($0)" }
    }

    /// What the caps say of one more run of it now.
    func admit(_ record: TaskRecord, windows: ExecutorCaps.Windows, tx: StoreTransaction, now: Date) throws -> ExecutorCaps.Admission {
        ExecutorCaps.admit(settings, windows: windows, spent: Self.automaticSpend(try tx.tasks(), account: Self.accountKey(record.spec)),
                           automatic: record.origin == .auto, now: now)
    }

    /// The next run of an execution, queued: admitted, waiting for its dispatch.
    /// Nothing of it exists outside this row.
    @discardableResult
    static func queue(_ tx: StoreTransaction, _ record: TaskRecord, lane: Engine.RetryLane? = nil, attempt: Int = 1,
               predecessor: String? = nil, by: String) throws -> Engine.Run {
        var run = Engine.Run(execution: record.id, n: try tx.nextRun(of: record.id), project: record.team?.project, role: record.team?.role, state: .queued,
                             lane: lane, attempt: attempt, predecessor: predecessor, unit: unitName(record.id),
                             account: accountKey(record.spec), at: tx.at)
        run.queuedAt = tx.at
        try tx.insert(run)
        try tx.note(run: run.id, kind: .state, by: by, payload: .object(["from": .null, "to": .string(run.state.rawValue), "event": .string("admit")]))
        return run
    }
}

extension StoreTransaction {

    /// The runs of an execution that have not ended, oldest first: waiting, or with a process that may be alive.
    func openRuns(of execution: String) throws -> [Engine.Run] {
        try all(Engine.Run.self, where: "execution = ?", [.text(execution)], order: "n").filter { $0.state.isOpen }
    }

    /// The same of a role: one at a time, whatever the execution.
    func openRuns(project: String, role: String) throws -> [Engine.Run] {
        try all(Engine.Run.self, where: "project = ? AND role = ?", [.text(project), .text(role)], order: "createdAt, execution, n").filter { $0.state.isOpen }
    }

    func nextRun(of execution: String) throws -> Int {
        (try query("SELECT max(n) AS n FROM runs WHERE execution = ?", [.text(execution)]).first?["n"]?.int ?? 0) + 1
    }

    func record(_ execution: String) throws -> TaskRecord? { try get(Engine.Execution.self, execution).flatMap { TaskRecord($0) } }

    /// An execution written, with the line an older `lampd` reads.
    func put(_ record: TaskRecord) throws {
        try write(record)
        if let row = try get(Engine.Execution.self, record.id) { try mirror(row) }
    }

    /// A run's line for an older `lampd`, when there is one to say.
    func tell(_ run: Engine.Run) throws { try mirror(run) }
}

extension RunState {
    /// Waiting to start, or with a process that may be alive: not ended, and not given up.
    var isOpen: Bool { self == .queued || self == .scheduled || isLive }
}
