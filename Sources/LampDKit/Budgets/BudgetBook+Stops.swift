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
    /// again for the same cap it changes nothing; for a newer one it is the newer's.
    func askStops(_ policy: BudgetPolicy, incident: BudgetIncident) throws {
        let (scope, values) = Self.condition(policy.scope, "r")
        let starting = [RunState.launching, .launched, .launchUnsure, .running].map { "'\($0.rawValue)'" }.joined(separator: ", ")
        for row in try tx.query("SELECT r.id AS id, r.execution AS execution FROM runs r WHERE r.state IN (\(starting)) AND \(scope)", values) {
            guard let run = row["id"]?.text, let execution = row["execution"]?.text else { continue }
            try tx.query("""
            INSERT INTO budgetStops (id, execution, run, policy, incident, enforcement, state, reason, attempts, claim, createdAt, updatedAt)
            VALUES (?, ?, ?, ?, ?, ?, 'asked', ?, 0, 'none', ?, ?)
            ON CONFLICT (run) WHERE run IS NOT NULL DO UPDATE SET policy = excluded.policy, incident = excluded.incident, enforcement = excluded.enforcement,
                state = 'asked', reason = excluded.reason, updatedAt = excluded.updatedAt
                WHERE budgetStops.state = 'void' OR (budgetStops.state = 'asked' AND budgetStops.enforcement != excluded.enforcement)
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
    public func owed(_ run: String) throws -> StopRow? {
        guard let row = try stops("run = ? AND state IN ('asked', 'delivered')", [.text(run)]).first else { return nil }
        if row.state == .delivered { return row }
        if let policy = try policy(row.policy), !policy.closed {
            guard policy.enforcement == row.enforcement, policy.reached(try observe(policy)) else {
                try mark(row.id, "state = 'void', outcome = 'the cap no longer holds it'")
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
            try mark(row.id, "state = ?, outcome = coalesce(outcome, ?)", [.text(stopped ? BudgetStop.State.settled.rawValue : BudgetStop.State.void.rawValue),
                                                                           .text(stopped ? "stopped" : "it ended by itself first")])
        }
    }

    // MARK: going on

    /// Everything an incident stopped, to go on once. A run a person stopped is
    /// not in it, whatever the cap did beside.
    @discardableResult
    func claim(_ incident: BudgetIncident, by: String) throws -> Int {
        var n = 0
        for row in try stops("incident = ? AND claim = 'none' AND state != 'void'", [.text(incident.id)]) {
            if let run = try row.run.flatMap({ try tx.get(Engine.Run.self, $0) }), try byPerson(run) { continue }
            try mark(row.id, "claim = 'pending', claimBy = ?, claimedAt = NULL", [.text(by)])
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
    public func pendingClaims(limit: Int = 100) throws -> [StopRow] {
        let stale = EngineRowCodec.stamp(tx.at.addingTimeInterval(-BudgetStop.claimStale))
        return try stops("claim = 'pending' AND (claimedAt IS NULL OR claimedAt <= ?) ORDER BY createdAt, id LIMIT \(limit)", [.text(stale)])
    }

    func facts(_ row: StopRow, holds: (String?, String?) -> [Engine.RoleHold]) throws -> BudgetStop.Facts {
        let run = try row.run.flatMap { try tx.get(Engine.Run.self, $0) }
        let execution = try tx.get(Engine.Execution.self, row.execution)
        let last = try tx.query("SELECT max(n) AS n FROM runs WHERE execution = ?", [.text(row.execution)]).first?["n"]?.int ?? 0
        let role = try execution.flatMap { x in try x.project.flatMap { p in try x.role.flatMap { try tx.get(Engine.Role.self, "\(p)/\($0)") } } }
        let work = BudgetWork(project: execution?.project, role: execution?.role, account: run?.account ?? execution.map { TaskExecutor.accountKey($0.spec) } ?? "")
        let later: Bool
        if let run { later = last > run.n } else {
            later = try !tx.query("SELECT 1 FROM runs WHERE execution = ? AND createdAt > ?", [.text(row.execution), .text(EngineRowCodec.stamp(row.createdAt))]).isEmpty
        }
        return BudgetStop.Facts(run: run?.state, byPerson: try run.map(byPerson) ?? false,
                                parkedHere: execution?.status == TaskRecord.Status.suspended.rawValue && execution?.reason == row.reason, laterRun: later,
                                holds: (role?.holds ?? []) + holds(execution?.project, execution?.role), capped: try hold(work) != nil, role: role?.state)
    }

    /// What is to be done of a claim; taken by this dispatcher when it is to go on.
    func take(_ row: StopRow, holds: (String?, String?) -> [Engine.RoleHold]) throws -> BudgetStop.Next {
        let next = BudgetStop.next(try facts(row, holds: holds))
        switch next {
        case .abandon(let why): try mark(row.id, "claim = 'abandoned', outcome = ?", [.text(why)])
        case .wait(let why): try mark(row.id, "claimedAt = NULL, outcome = ?", [.text(why)])
        case .resume: try mark(row.id, "claimedAt = ?, outcome = NULL", [.text(at)])
        }
        return next
    }

    func filed(_ id: String, run: Int?) throws { try mark(id, "claim = 'filed', outcome = 'went on', nextRun = ?", [run.map { .text("\($0)") } ?? .null]) }
    func released(_ id: String, _ why: String) throws { try mark(id, "claimedAt = NULL, outcome = ?", [.text(why)]) }
    func abandoned(_ id: String, _ why: String) throws { try mark(id, "claim = 'abandoned', outcome = ?", [.text(why)]) }
    func tried(_ id: String, error: String?) throws {
        try mark(id, "attempts = attempts + 1, triedAt = ?, error = ?", [.text(at), error.map(SQLValue.text) ?? .null])
    }
}
