import Foundation
import LampBoardCore

/// The stops a cap asks for, and the going on after a raise (T-B08, T-B11). A
/// row is written before anything is stopped, and is owed until it is proven:
/// killed in between, the next round finds it.
extension BudgetBook {

    public struct StopRow: Equatable, Sendable {
        public var id: String
        public var execution: String
        public var run: String?
        public var policy: String
        public var incident: String
        public var enforcement: Int
        public var state: BudgetStop.State
        public var reason: String
        public var attempts: Int
        public var error: String?
        public var claim: BudgetStop.Claim
        public var claimBy: String?
        public var claimedAt: Date?
        public var outcome: String?
        public var createdAt: Date
    }

    static func stop(_ row: [String: SQLValue]) -> StopRow? {
        guard let id = row["id"]?.text, let execution = row["execution"]?.text, let policy = row["policy"]?.text, let incident = row["incident"]?.text,
              let state = row["state"]?.text.flatMap(BudgetStop.State.init), let claim = row["claim"]?.text.flatMap(BudgetStop.Claim.init),
              let created = row["createdAt"]?.text.flatMap(EngineRowCodec.date) else { return nil }
        return StopRow(id: id, execution: execution, run: row["run"]?.text, policy: policy, incident: incident, enforcement: row["enforcement"]?.int ?? 0,
                       state: state, reason: row["reason"]?.text ?? "", attempts: row["attempts"]?.int ?? 0, error: row["error"]?.text, claim: claim,
                       claimBy: row["claimBy"]?.text, claimedAt: row["claimedAt"]?.text.flatMap(EngineRowCodec.date), outcome: row["outcome"]?.text, createdAt: created)
    }

    public func stops(_ condition: String = "1", _ values: [SQLValue] = []) throws -> [StopRow] {
        try tx.query("SELECT * FROM budgetStops WHERE \(condition)", values).compactMap(Self.stop)
    }

    /// Every run of the scope that goes on: no queue in memory, a row each. Asked
    /// again for the same cap it changes nothing; for a newer word of that cap it is
    /// the newer's. Another cap's stop of the same run stands: one stop is enough,
    /// and the two do not put each other off. A run stopped anew begins anew: what a
    /// raise before it had let go on is not this stop's.
    func askStops(_ policy: BudgetPolicy, incident: BudgetIncident) throws {
        let (scope, values) = Self.condition(policy.scope, "r")
        let starting = [RunState.launching, .launched, .launchUnsure, .running].map { "'\($0.rawValue)'" }.joined(separator: ", ")
        for row in try tx.query("SELECT r.id AS id, r.execution AS execution FROM runs r WHERE r.state IN (\(starting)) AND \(scope)", values) {
            guard let run = row["id"]?.text, let execution = row["execution"]?.text else { continue }
            try tx.query("""
            INSERT INTO budgetStops (id, execution, run, policy, incident, enforcement, state, reason, attempts, claim, createdAt, updatedAt)
            VALUES (?, ?, ?, ?, ?, ?, 'asked', ?, 0, 'none', ?, ?)
            ON CONFLICT (run) WHERE run IS NOT NULL DO UPDATE SET policy = excluded.policy, incident = excluded.incident, enforcement = excluded.enforcement,
                state = 'asked', reason = excluded.reason, updatedAt = excluded.updatedAt, claim = 'none', claimBy = NULL, claimedAt = NULL, outcome = NULL
                WHERE budgetStops.state = 'void'
                    OR (budgetStops.state = 'asked' AND budgetStops.policy = excluded.policy AND budgetStops.enforcement != excluded.enforcement)
            """, [.text("stop:\(run)"), .text(execution), .text(run), .text(policy.id), .text(incident.id), .int(Int64(policy.enforcement)),
                  .text(Self.words(policy)), .text(at), .text(at)])
        }
    }

    /// What the stopped task says: the reason its record is suspended with.
    static func words(_ policy: BudgetPolicy) -> String { "stopped at its cap: \(policy.words)" }

    /// Work that was not let start: kept, so that a raise lets it go on.
    func park(_ execution: String, _ block: Block) throws {
        guard let incident = block.incident else { return }
        if try !stops("execution = ? AND run IS NULL AND incident = ? AND claim = 'none'", [.text(execution), .text(incident)]).isEmpty { return }
        try tx.query("""
        INSERT INTO budgetStops (id, execution, run, policy, incident, enforcement, state, reason, attempts, claim, createdAt, updatedAt)
        VALUES (?, ?, NULL, ?, ?, ?, 'settled', ?, 0, 'none', ?, ?)
        """, [.text("admit:\(UUID().uuidString.lowercased())"), .text(execution), .text(block.policy.id), .text(incident), .int(Int64(block.policy.enforcement)),
              .text(Self.words(block.policy)), .text(at), .text(at)])
    }

    /// A role's older wake that a newer one carries: it does not go on too.
    func supersede(_ execution: String) throws -> Bool {
        let rows = try stops("execution = ? AND run IS NULL AND claim IN ('none', 'pending')", [.text(execution)])
        for row in rows { try mark(row.id, "claim = 'abandoned', outcome = 'carried by a newer wake'") }
        return !rows.isEmpty
    }

    /// A run whose wakes are given back: they go on when the cap does, and not it too.
    func carriedByWakes(_ run: String) throws {
        guard try !tx.query("SELECT 1 FROM wakes WHERE run = ? AND state = 'claimed' LIMIT 1", [.text(run)]).isEmpty else { return }
        try tx.query("UPDATE budgetStops SET claim = 'abandoned', outcome = 'its wakes wait for the cap', updatedAt = ? WHERE run = ? AND claim IN ('none', 'pending')", [.text(at), .text(run)])
    }

    /// A run refused at its last look, before its process started: stopped as the others.
    func refuse(_ run: Engine.Run, _ block: Block) throws {
        guard let incident = block.incident, let kept = try self.incident(incident) else { return }
        try askStops(block.policy, incident: kept)
        try told(run.id)
    }

    /// The stop a run is owed now; a stale one — another cap since, or the cap no
    /// longer reached — is void. A policy that is gone does not undo one committed.
    // theirs: server/src/services/budgets.ts#withCurrentBudgetEnforcement at dadbc495
    public func owed(_ run: String) throws -> StopRow? {
        guard let row = try stops("run = ? AND state IN ('asked', 'delivered')", [.text(run)]).first else { return nil }
        if row.state == .delivered { return row }
        if let policy = try policy(row.policy), !policy.closed {
            guard policy.enforcement == row.enforcement, policy.reached(try observe(policy)) else {
                // It was not stopped: there is nothing to let go on.
                try mark(row.id, "state = 'void', outcome = 'the cap no longer holds it', claim = CASE claim WHEN 'pending' THEN 'abandoned' ELSE claim END")
                return nil
            }
        }
        return row
    }

    private func mark(_ id: String, _ set: String, _ values: [SQLValue] = []) throws {
        try tx.query("UPDATE budgetStops SET \(set), updatedAt = ? WHERE id = ?", values + [.text(at), .text(id)])
    }

    /// Its process is told to stop, now.
    func told(_ run: String) throws {
        try tx.query("UPDATE budgetStops SET state = 'delivered', updatedAt = ? WHERE run = ? AND state = 'asked'", [.text(at), .text(run)])
    }

    /// The stop that ended this run, for the one that writes its end.
    public func ended(by run: String) throws -> StopRow? {
        try stops("run = ? AND state IN ('asked', 'delivered', 'settled')", [.text(run)]).first { try $0.state != .asked || keeperStopped(run) }
    }

    /// The runs that ended: their stop is settled, or it came too late to be one.
    public func settleStops() throws {
        for row in try stops("state IN ('asked', 'delivered') AND run IS NOT NULL") {
            guard let run = try row.run.flatMap({ try tx.get(Engine.Run.self, $0) }), run.state.isEnded else { continue }
            let stopped = try (row.state == .delivered || keeperStopped(run.id)) && run.state != .succeeded
            if !stopped, row.claim == .pending { try mark(row.id, "claim = 'abandoned', outcome = 'run_not_stopped'") }
            try mark(row.id, "state = ?, outcome = coalesce(outcome, ?)", [.text(stopped ? BudgetStop.State.settled.rawValue : BudgetStop.State.void.rawValue),
                                                                           .text(stopped ? "stopped" : "it ended by itself first")])
        }
    }

    // MARK: going on

    /// Everything an incident stopped, to go on once. A run a person stopped is
    /// not in it, whatever the cap did beside.
    @discardableResult
    // theirs: server/src/services/budget-resume-continuation.ts#markBudgetCancelledWorkForResume at dadbc495
    func claim(_ incident: BudgetIncident, by: String) throws -> Int {
        var n = 0
        for row in try stops("incident = ? AND claim = 'none' AND state != 'void'", [.text(incident.id)]) {
            if let run = try row.run.flatMap({ try tx.get(Engine.Run.self, $0) }), try byPerson(run) { continue }
            try mark(row.id, "claim = 'pending', claimBy = ?, claimedAt = NULL, attempts = 0, outcome = NULL", [.text(by)])
            n += 1
        }
        return n
    }

    /// Lane 1 writes who asked; «budget» is ours.
    static let stopBy = "budget"
    func byPerson(_ run: Engine.Run) throws -> Bool {
        if run.stopRequestedAt != nil && run.stopBy != Self.stopBy { return true }
        // The role's keeper stopped it, for a pause that was not the cap's alone, or for its end.
        return try keeperStops(run.id).contains { $0.phase != RoleState.pausing.rawValue || $0.holds.contains { $0 != .budget } }
    }

    private func keeperStops(_ run: String) throws -> [RoleStop] { try tx.all(RoleStop.self, where: "run = ?", [.text(run)]) }

    /// The role's keeper stopped it for the cap, and for nothing else.
    private func keeperStopped(_ run: String) throws -> Bool {
        try keeperStops(run).contains { $0.phase == RoleState.pausing.rawValue && $0.holds == [.budget] }
    }

    /// The claims to look at: not held by a dispatcher that is alive.
    func isPending(_ id: String) throws -> Bool {
        let stale = EngineRowCodec.stamp(tx.at.addingTimeInterval(-BudgetStop.claimStale))
        return try !stops("id = ? AND claim = 'pending' AND (claimedAt IS NULL OR claimedAt <= ?)", [.text(id), .text(stale)]).isEmpty
    }

    /// - Parameter limit: none by default: a hundred that wait keep nobody else waiting.
    public func pendingClaims(limit: Int = Int.max) throws -> [StopRow] {
        let stale = EngineRowCodec.stamp(tx.at.addingTimeInterval(-BudgetStop.claimStale))
        return try stops("claim = 'pending' AND (claimedAt IS NULL OR claimedAt <= ?) ORDER BY createdAt, id\(limit == Int.max ? "" : " LIMIT \(limit)")", [.text(stale)])
    }

    func facts(_ row: StopRow, holds: (String?, String?) -> [Engine.RoleHold]) throws -> BudgetStop.Facts {
        let run = try row.run.flatMap { try tx.get(Engine.Run.self, $0) }
        let execution = try tx.get(Engine.Execution.self, row.execution)
        let role = try execution.flatMap { x in try x.project.flatMap { p in try x.role.flatMap { try tx.get(Engine.Role.self, "\(p)/\($0)") } } }
        let work = execution.map(Self.work) ?? BudgetWork(project: run?.project, role: run?.role, account: run?.account ?? "")
        // A start of ours that failed ran nothing: it is not work that went on. One whose
        // dispatcher died before the unit neither, while it may come and when it is lost.
        let failed = "AND NOT (state = 'failed' AND errorCode IN ('\(TaskRunRecord.launchFailedCode)', '\(TaskExecutor.neverStartedCode)')) AND state != 'launching' AND NOT (\(Self.neverRan))"
        let later: Bool
        if let run { later = try !tx.query("SELECT 1 FROM runs WHERE execution = ? AND n > ? \(failed)", [.text(row.execution), .int(Int64(run.n))]).isEmpty } else {
            later = try !tx.query("SELECT 1 FROM runs WHERE execution = ? AND createdAt > ? \(failed)", [.text(row.execution), .text(EngineRowCodec.stamp(row.createdAt))]).isEmpty
        }
        return BudgetStop.Facts(run: run?.state, byPerson: try run.map(byPerson) ?? false,
                                parkedHere: execution?.status == TaskRecord.Status.suspended.rawValue && execution?.reason == row.reason, laterRun: later,
                                starting: try latest(row.execution)?.state == .launching,
                                holds: (role?.holds ?? []) + holds(execution?.project, execution?.role), capped: try hold(work) != nil, role: role?.state)
    }

    /// Lost before its unit said a word: `task exec` claims its run before it starts
    /// anything and does not claim a lost one, so this one ran nothing and never will.
    static let neverRan = "state = 'unknown' AND launchedAt IS NULL AND startedAt IS NULL"
    private func latest(_ execution: String) throws -> Engine.Run? {
        try tx.all(Engine.Run.self, where: "execution = ? ORDER BY n DESC LIMIT 1", [.text(execution)]).first
    }

    /// What is to be done of a claim; taken by this dispatcher when it is to go on.
    /// Nil when another took it since it was read.
    // theirs: server/src/services/budget-resume-continuation.ts#setClaim at dadbc495
    func take(_ row: StopRow, holds: (String?, String?) -> [Engine.RoleHold]) throws -> BudgetStop.Next? {
        guard try isPending(row.id) else { return nil }
        if let run = try latest(row.execution), run.id != row.run, run.state == .unknown, run.launchedAt == nil, run.startedAt == nil,
           try tx.get(Engine.Execution.self, row.execution)?.status == TaskRecord.Status.unknown.rawValue {
            // Put back as a start that failed, and counted as one.
            let why = "its dispatcher ended before the unit started"
            return try startFailed(row, why: why) ? .wait(why) : .abandon(why)
        }
        let facts = try facts(row, holds: holds)
        let next = BudgetStop.next(facts)
        switch next {
        case .wait where facts.capped && facts.isCappedAlone:
            // Another cap is in the way: it is that one's to let go, by the person's
            // word and not by its window's end.
            if let execution = try tx.get(Engine.Execution.self, row.execution) { try give(row, to: try hold(Self.work(execution))) }
        case .abandon(let why): try mark(row.id, "claim = 'abandoned', outcome = ?", [.text(why)])
        case .wait(let why): try mark(row.id, "claimedAt = NULL, outcome = ?", [.text(why)])
        case .resume: try mark(row.id, "claimedAt = ?, outcome = NULL", [.text(at)])
        }
        return next
    }

    static func work(_ x: Engine.Execution) -> BudgetWork { BudgetWork(project: x.project, role: x.role, account: TaskExecutor.accountKey(x.spec)) }

    /// What waits goes to the incident of the cap that holds it now.
    private func give(_ row: StopRow, to held: (policy: BudgetPolicy, reason: String)?) throws {
        guard let held else { return }
        try evaluate([held.policy])
        guard let incident = try openIncident(held.policy) else { return try released(row.id, "another cap holds it") }
        try mark(row.id, "policy = ?, incident = ?, claim = 'none', claimBy = NULL, claimedAt = NULL, outcome = 'another cap holds it'", [.text(held.policy.id), .text(incident)])
    }

    /// A role or a project that ended: nothing a cap stopped of it goes on, by whichever cap.
    func gone(_ scope: BudgetScope) throws {
        for row in try stops("claim IN ('none', 'pending')") {
            guard let x = try tx.get(Engine.Execution.self, row.execution), scope.covers(Self.work(x)) else { continue }
            try abandoned(row.id, "\(scope.words) is gone")
        }
    }

    /// «Keep stopped»: everything under this cap that a raise had let go on and
    /// that did not go yet stays with it.
    func stay(_ policy: BudgetPolicy, _ incident: BudgetIncident) throws {
        for row in try stops("claim = 'pending'") {
            guard let x = try tx.get(Engine.Execution.self, row.execution) else { continue }
            guard row.policy == policy.id || policy.scope.covers(Self.work(x)) else { continue }
            try mark(row.id, "policy = ?, incident = ?, claim = 'none', claimBy = NULL, claimedAt = NULL, outcome = 'kept stopped'", [.text(policy.id), .text(incident.id)])
        }
    }

    /// The executor would not take it now, for a reason of its own (the account's
    /// window, another's hold): it waits with the words it was left with.
    func put(off row: StopRow, why: String) throws {
        let x = try tx.get(Engine.Execution.self, row.execution)
        // Held by a cap at the last look: that cap has a row of its own for it.
        let newer = try stops("execution = ? AND id != ? AND run IS NULL AND claim = 'none' AND state != 'void'", [.text(row.execution), .text(row.id)])
        if !newer.isEmpty { return try abandoned(row.id, "another cap holds it") }
        if x?.status == TaskRecord.Status.suspended.rawValue, let reason = x?.reason { try mark(row.id, "reason = ?", [.text(reason)]) }
        try released(row.id, why)
    }

    /// Its start failed and nothing of it ran: put back as it was, to be tried a few times.
    static let starts = 3
    func startFailed(_ row: StopRow, why: String) throws -> Bool {
        guard row.attempts + 1 < Self.starts, let x = try tx.get(Engine.Execution.self, row.execution), var record = TaskRecord(x) else {
            try abandoned(row.id, "its start failed: \(why)")
            // Tried enough: the person is told, once, and how to go on.
            let x = try tx.get(Engine.Execution.self, row.execution)
            let item = RegistroItem(id: "budget-start-\(row.id)", kind: .problem, title: "Task \(row.execution) could not be started after its cap was raised",
                                    detail: "Tried \(Self.starts) times: \(why). lampd task resume --id \(row.execution) to try again.",
                                    owner: ItemOwner(project: x?.project ?? "", role: x?.role), account: x.map { TaskExecutor.accountKey($0.spec) } ?? "",
                                    author: "lampd", source: ItemSource(text: why, via: "executor"), createdAt: tx.at, identityKey: "budget:start:\(row.execution)")
            try tx.post(RegistroEvent(at: tx.at, .created(item)))
            return false
        }
        record.status = .suspended
        record.reason = row.reason
        record.at = tx.at
        try tx.write(record)
        try tx.post(String(decoding: try TaskLedger.encoder.encode(record), as: UTF8.self), to: .tasks)
        try tried(row.id, error: why)
        // Not at once: at the next rounds, each a minute and more from the last.
        try mark(row.id, "claimedAt = ?, outcome = ?", [.text(at), .text("its start failed, and it is tried again")])
        return true
    }

    func filed(_ id: String, run: Int?) throws { try mark(id, "claim = 'filed', outcome = 'went on', nextRun = ?", [run.map { .text("\($0)") } ?? .null]) }
    func released(_ id: String, _ why: String) throws { try mark(id, "claimedAt = NULL, outcome = ?", [.text(why)]) }
    func abandoned(_ id: String, _ why: String) throws { try mark(id, "claim = 'abandoned', outcome = ?", [.text(why)]) }
    func tried(_ id: String, error: String?) throws {
        try mark(id, "attempts = attempts + 1, triedAt = ?, error = ?", [.text(at), error.map(SQLValue.text) ?? .null])
    }
}
