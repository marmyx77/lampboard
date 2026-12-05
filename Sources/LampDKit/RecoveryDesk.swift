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

    /// Whether an item may be taken up by itself now: nil when it may, else when it is looked at
    /// again. The cap over every automatic road together (E-T9, E-R6) is lane A's, and is put
    /// here; while nobody has put one, nothing passes.
    typealias Brake = (StoreTransaction, _ project: String, _ item: String) throws -> Date?
    static let noBrake: Brake = { tx, _, _ in tx.at.addingTimeInterval(3600) }
    nonisolated(unsafe) static var allowance: Brake = noBrake

    /// Whose a piece of work is now: its assignee as the store keeps it (`lampd work assign`, a
    /// checkout), else the Registro's next; never who made it. Paperclip asks the same of
    /// issue.assigneeAgentId (run-liveness-continuations.ts, stale-comment-continuation.ts).
    static func assignee(_ tx: StoreTransaction, _ item: String, _ entry: RegistroState.Entry?) throws -> String? {
        if let work = try tx.get(Engine.Work.self, item) { return work.role ?? entry.flatMap(AssignedWork.next) }
        return entry.flatMap(AssignedWork.next)
    }

    /// Whether lampd runs this role by itself (D333): a director, or every role behind the word.
    static func runs(_ tx: StoreTransaction, _ paths: LampDPaths, _ scope: WakeDesk.Scope) throws -> Bool {
        try scope.task != nil || WakeDesk.isDirector(paths, scope) || tx.runsRoles(scope.project)
    }
    /// The gesture that turns a team's roles on, named as the person finds it: product text names
    /// no command (real use, 4 December 2026, item 64).
    static let rolesSwitch = "«Roles start by themselves» on its team's page"
    static let notRun = "this team's roles do not start by themselves (\(rolesSwitch) turns them on)"
    /// The same, said of one project.
    static func notRun(_ project: String) -> String { "this team's roles do not start by themselves: \(rolesSwitch) turns them on" }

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
