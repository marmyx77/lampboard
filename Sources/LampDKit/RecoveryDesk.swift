import Foundation
import LampBoardCore

/// Work that has no one to take it on (lane B): what is known of each piece of it, what lampd
/// does about it, and what came of that. Nothing it asks for starts while `RetrySwitch` is off.
struct RecoveryDesk {
    let paths: LampDPaths

    /// Who lampd is, on the wakes it asks for by itself.
    static let actor = "recovery"
    /// How far back an ended run is looked at.
    static let endsWindow: TimeInterval = 86_400

    /// Whether an item may be taken up again by itself now; nil when it may, else when.
    /// Lane A's cap over every automatic road takes its place (E-T9, E-R6); until then this
    /// one, over what recovery itself started, and as strict.
    nonisolated(unsafe) package static var allowance: (StoreTransaction, _ project: String, _ item: String) throws -> Date? = { tx, project, item in
        let hour = tx.at.addingTimeInterval(-3600)
        let mine = try tx.query("SELECT at FROM recoveryClaims WHERE project = ? AND item = ? AND outcome <> 'not_started' AND at > ? ORDER BY at DESC",
                                [.text(project), .text(item), .text(EngineRowCodec.stamp(hour))]).compactMap { $0["at"]?.text.flatMap(EngineRowCodec.date) }
        if mine.count >= 6 { return mine[5].addingTimeInterval(3600) }
        guard let last = mine.first else { return nil }
        let next = last.addingTimeInterval(min(15 * 60, 120 * pow(2, Double(mine.count - 1))))
        return next > tx.at ? next : nil
    }

    // MARK: actions

    static func action(_ row: [String: SQLValue]) -> RecoveryAction? {
        guard let id = row["id"]?.text, let project = row["project"]?.text, let item = row["item"]?.text, let cause = row["cause"]?.text.flatMap(RecoveryAction.Cause.init),
              let fingerprint = row["fingerprint"]?.text, let owner = row["owner"]?.text, let next = row["nextAction"]?.text, let state = row["state"]?.text.flatMap(RecoveryAction.State.init),
              let created = row["createdAt"]?.text.flatMap(EngineRowCodec.date), let updated = row["updatedAt"]?.text.flatMap(EngineRowCodec.date) else { return nil }
        var out = RecoveryAction(id: id, project: project, item: item, role: row["role"]?.text, cause: cause, fingerprint: fingerprint, owner: .init(word: owner), nextAction: next, state: state,
                                 attempts: row["attempts"]?.int ?? 1, maxAttempts: row["maxAttempts"]?.int ?? 1, run: row["run"]?.text,
                                 resumeAt: row["resumeAt"]?.text.flatMap(EngineRowCodec.date), offersRetry: row["offersRetry"]?.int == 1, at: created)
        out.updatedAt = updated
        out.card = row["card"]?.text
        out.note = row["note"]?.text
        out.outcome = row["outcome"]?.text.flatMap(RecoveryAction.Outcome.init)
        return out
    }

    static func actions(_ tx: StoreTransaction, _ condition: String, _ values: [SQLValue] = []) throws -> [RecoveryAction] {
        try tx.query("SELECT * FROM recoveryActions WHERE \(condition) ORDER BY createdAt, id", values).compactMap(action)
    }

    static func open(_ tx: StoreTransaction, project: String) throws -> [RecoveryAction] {
        try actions(tx, "project = ? AND state IN ('active', 'escalated')", [.text(project)])
    }

    /// One open record for an item, a cause and what it depends on: the same again is folded into it.
    @discardableResult
    static func upsert(_ tx: StoreTransaction, _ next: RecoveryAction) throws -> RecoveryAction {
        let known = try actions(tx, "project = ? AND item = ? AND cause = ? AND fingerprint = ? AND state IN ('active', 'escalated')",
                                [.text(next.project), .text(next.item), .text(next.cause.rawValue), .text(next.fingerprint)]).first
        var out = known?.folding(next) ?? next
        out.card = next.card ?? known?.card
        out.note = next.note ?? known?.note
        try tx.query("""
        INSERT INTO recoveryActions (id, project, item, role, cause, fingerprint, owner, nextAction, state, outcome, attempts, maxAttempts, run, resumeAt, offersRetry, card, note, createdAt, updatedAt)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET owner = excluded.owner, nextAction = excluded.nextAction, attempts = excluded.attempts, run = excluded.run, resumeAt = excluded.resumeAt,
            offersRetry = excluded.offersRetry, card = excluded.card, note = excluded.note, updatedAt = excluded.updatedAt
        """, [.text(out.id), .text(out.project), .text(out.item), out.role.map(SQLValue.text) ?? .null, .text(out.cause.rawValue), .text(out.fingerprint), .text(out.owner.word), .text(out.nextAction),
              .text(out.state.rawValue), .int(Int64(out.attempts)), .int(Int64(out.maxAttempts)), out.run.map(SQLValue.text) ?? .null,
              out.resumeAt.map { .text(EngineRowCodec.stamp($0)) } ?? .null, .int(out.offersRetry ? 1 : 0), out.card.map(SQLValue.text) ?? .null, out.note.map(SQLValue.text) ?? .null,
              .text(EngineRowCodec.stamp(out.createdAt)), .text(EngineRowCodec.stamp(tx.at))])
        return out
    }

    /// Settled, once. One that was settled before stays as it was.
    @discardableResult
    static func settle(_ tx: StoreTransaction, action id: String, _ state: RecoveryAction.State, _ outcome: RecoveryAction.Outcome, note: String? = nil) throws -> Bool {
        try tx.query("UPDATE recoveryActions SET state = ?, outcome = ?, note = coalesce(?, note), updatedAt = ? WHERE id = ? AND state IN ('active', 'escalated')",
                     [.text(state.rawValue), .text(outcome.rawValue), note.map(SQLValue.text) ?? .null, .text(EngineRowCodec.stamp(tx.at)), .text(id)])
        return tx.connection.changes == 1
    }

    // MARK: what was let go

    /// The tries of an item, newest first: a refusal with its state, nil for one that was let go.
    static func tries(_ tx: StoreTransaction, project: String, item: String) throws -> [RecoveryPace.Refusal?] {
        try tx.query("SELECT outcome, stateKey, refusedAt FROM recoveryClaims WHERE project = ? AND item = ? ORDER BY at DESC, rowid DESC LIMIT 9", [.text(project), .text(item)]).map { row in
            guard row["outcome"]?.text == "not_started", let key = row["stateKey"]?.text, let at = row["refusedAt"]?.text.flatMap(EngineRowCodec.date) else { return nil }
            return .init(key: key, at: at)
        }
    }

    static func attempts(_ tx: StoreTransaction, project: String, item: String) throws -> Int {
        try tx.query("SELECT count(*) AS n FROM recoveryClaims WHERE project = ? AND item = ? AND at > ?",
                     [.text(project), .text(item), .text(EngineRowCodec.stamp(tx.at.addingTimeInterval(-3600)))]).first?["n"]?.int ?? 0
    }

    static func settle(_ tx: StoreTransaction, claim id: String, outcome: String, message: String, run: String? = nil) throws {
        try tx.query("UPDATE recoveryClaims SET outcome = ?, message = ?, run = coalesce(?, run), refusedAt = ?, updatedAt = ? WHERE id = ? AND outcome = 'pending'",
                     [.text(outcome), .text(message), run.map(SQLValue.text) ?? .null, outcome == "not_started" ? .text(EngineRowCodec.stamp(tx.at)) : .null,
                      .text(EngineRowCodec.stamp(tx.at)), .text(id)])
    }
}

extension TaskExecutor {

    /// Work that has no one to take it on (lane B): looked at at the end of every look.
    /// Nothing it queues starts while `RetrySwitch` is off.
    func recover(now: Date, enabled: Set<String>, teams: TeamsConfig, stopped: Bool) {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return }
        let desk = RecoveryDesk(paths: paths)
        let on = retriesOn(store)
        desk.dropPointless(now: now)
        desk.questions(executor: self, now: now)
        desk.ends(executor: self, enabled: enabled, teams: teams, on: on, now: now)
        for (project, team) in teams.projects.sorted(by: { $0.key < $1.key }) where enabled.contains(project) {
            desk.sweep(project: project, team: team, executor: self, stopped: stopped || RegistroSwitches(paths: paths).projectStopped(project), on: on, now: now)
            if on { desk.drive(project: project, team: team, executor: self, now: now) }
        }
        desk.settleClaims(now: now)
    }
}
