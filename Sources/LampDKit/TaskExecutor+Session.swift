import Foundation
import LampBoardCore

/// The session the next run takes up (E-S5), kept in a row of its own.
extension TaskExecutor {

    /// `<project>/<role>` for a role, `#<item>` after it for one of its pieces of work (E-S1);
    /// a task of no team has one of its own.
    static func scope(project: String, role: String, item: String? = nil) -> String { "\(project)/\(role)" + (item.map { "#\($0)" } ?? "") }
    static func scope(task: String) -> String { "task:\(task)" }
    static func scope(_ row: Engine.Execution) -> String {
        if let project = row.project, let role = row.role { return scope(project: project, role: role, item: row.item) }
        return scope(task: row.id)
    }
    static func scope(_ record: TaskRecord) -> String {
        record.team.map { scope(project: $0.project, role: $0.role, item: record.item) } ?? scope(task: record.id)
    }

    /// The session as the run leaves it: what it said of it, else the one there was.
    /// A run told its session is gone leaves none, so nothing takes a dead one up again.
    static func session(_ record: TaskRecord, _ result: TaskResult, succeeded: Bool, kept: Engine.Session?, run: Engine.Run, now: Date) -> Engine.Session {
        let before = kept?.session ?? run.sessionBefore
        let gone = result.failure?.code?.dropsSession ?? (result.failure?.category == .unknownSession)
        // An agent whose ids have a form keeps a good one through a failed run (E-H4).
        let form: NextSession.Form = AgentRegistry.builtIn.first { $0.type == record.spec.adapter }?.session == .dated ? .dated : .anything
        let next = NextSession.resolve(.init(clear: gone, session: result.session.map { .said($0) } ?? .unsaid), form: form, succeeded: succeeded,
                                       previous: .init(params: before.map(NextSession.params), displayId: before, session: before))
        return Engine.Session(scope: scope(record), adapter: record.spec.adapter.rawValue, session: next.session,
                              params: next.params.map { .object($0) }, run: run.id, error: succeeded ? nil : result.failure?.detail,
                              version: (kept?.version ?? 0) + 1, updatedAt: now)
    }

    /// `kept`, `new`, `cleared` or `none`, for the run's row.
    static func decision(_ next: Engine.Session, before: Engine.Session?) -> String {
        guard let session = next.session else { return before?.session == nil ? "none" : "cleared" }
        return session == before?.session ? "kept" : "new"
    }

    /// The session of a scope: its row, or, for one from before the rows, the
    /// latest a run of it named.
    func session(of record: TaskRecord) -> String? {
        guard let store = try? Store.open(paths) else { return nil }
        return (try? store.read { try $0.session(of: record) }) ?? nil
    }

    /// The session its next run goes on from, or the one it leaves behind: one that
    /// was given another system prompt never hears this one's (E26).
    package func nextSession(of record: TaskRecord, prompt: String?) -> (session: String?, left: String?) {
        guard let store = try? Store.open(paths) else { return (nil, nil) }
        let parts = Self.parts(record.spec, role: record.team?.role)
        return (try? store.read { tx -> (String?, String?) in
            let choice = try Self.choose(tx, record, parts: parts)
            guard let session = choice.session else { return (nil, choice.left) }
            guard record.spec.adapter == .claude, let last = try tx.query("SELECT id FROM runs WHERE session = ? ORDER BY createdAt DESC, n DESC LIMIT 1", [.text(session)]).first?["id"]?.text,
                  try tx.evidence(last)?.systemPrompt != SystemPrompt.fingerprint(prompt) else { return (session, nil) }
            return (nil, session)
        }) ?? (nil, nil)
    }
}

extension StoreTransaction {
    /// A session is its agent's: a role run by another agent since does not hand it Codex's
    /// thread as Claude's session, and goes on from the last one its own agent had. One its
    /// agent does not take up (no UUID for Codex) is none.
    func session(of record: TaskRecord) throws -> String? {
        let adapter = record.spec.adapter
        let found: String?
        if let row = try get(Engine.Session.self, TaskExecutor.scope(record)), row.adapter == adapter.rawValue {
            found = row.session
        } else if record.item != nil {
            // A piece of work has its own from its first run on; another agent's is nobody's (E-S1).
            found = nil
        } else {
            // A role's own: the last its runs left, of its agent (E-P6).
            found = try continuity(of: record)?.resume
        }
        guard adapter != .claude, AgentRegistry.builtIn.contains(where: { $0.type == adapter }) else { return found }
        return SessionId.resumable(found, adapter: adapter)
    }

    /// Which session its runs leave, for a scope with no row of its own yet (E26), among the
    /// runs of the same agent.
    private func continuity(of record: TaskRecord) throws -> SessionContinuity.Next? {
        var adapters: [String: TaskAdapter?] = [record.id: record.spec.adapter]
        func adapter(_ run: Engine.Run) throws -> TaskAdapter? {
            if let known = adapters[run.execution] { return known }
            let found = try self.record(run.execution)?.spec.adapter
            adapters[run.execution] = found
            return found
        }
        let runs = try (record.team.map {
            try all(Engine.Run.self, where: "project = ? AND role = ?", [.text($0.project), .text($0.role)], order: "createdAt DESC, n DESC")
        } ?? all(Engine.Run.self, where: "execution = ?", [.text(record.id)], order: "n DESC")).filter { try adapter($0) == record.spec.adapter }
        return SessionContinuity.next(try runs.map { run in
            let evidence = try self.evidence(run.id)
            return .init(session: run.session, code: run.failure?.code, dropped: evidence?.droppedSession, prompt: evidence?.systemPrompt)
        })
    }

    /// The latest session a role's runs named, for a role with no row of its own yet.
    func lastSession(project: String, role: String) throws -> String? {
        try query("SELECT session FROM runs WHERE project = ? AND role = ? AND session IS NOT NULL ORDER BY createdAt DESC, n DESC LIMIT 1",
                  [.text(project), .text(role)]).first?["session"]?.text
    }

    /// The conversation its last runs were on, when the next starts without one.
    func leftSession(of record: TaskRecord) throws -> String? {
        if let item = record.item {
            return try query("SELECT coalesce(r.sessionBefore, r.session) AS s FROM runs r JOIN executions e ON e.id = r.execution WHERE e.item = ? AND r.project IS ? AND r.role IS ? AND coalesce(r.sessionBefore, r.session) IS NOT NULL ORDER BY r.createdAt DESC, r.n DESC LIMIT 1",
                             [.text(item), record.team.map { .text($0.project) } ?? .null, record.team.map { .text($0.role) } ?? .null]).first?["s"]?.text
        }
        if let dropped = try continuity(of: record)?.dropped { return dropped }
        let rows = try record.team.map {
            try query("SELECT coalesce(sessionBefore, session) AS s FROM runs WHERE project = ? AND role = ? AND coalesce(sessionBefore, session) IS NOT NULL ORDER BY createdAt DESC, n DESC LIMIT 1",
                      [.text($0.project), .text($0.role)])
        } ?? query("SELECT coalesce(sessionBefore, session) AS s FROM runs WHERE execution = ? AND coalesce(sessionBefore, session) IS NOT NULL ORDER BY n DESC LIMIT 1",
                   [.text(record.id)])
        return rows.first?["s"]?.text
    }

    /// A word of lampd's own, in its store.
    func setting(_ name: String) throws -> String? {
        try query("SELECT value FROM engineSettings WHERE name = ?", [.text(name)]).first?["value"]?.text
    }

    package func set(_ name: String, to value: String, by: String) throws {
        try query("INSERT INTO engineSettings (name, value, by, at) VALUES (?, ?, ?, ?) ON CONFLICT (name) DO UPDATE SET value = excluded.value, by = excluded.by, at = excluded.at",
                  [.text(name), .text(value), .text(by), .text(EngineRowCodec.stamp(at))])
    }
}
