import Foundation
import LampBoardCore

/// The session the next run takes up (E-S5), kept in a row of its own.
extension TaskExecutor {

    /// `<project>/<role>` for a role; a task of no team has one of its own.
    static func scope(project: String, role: String) -> String { "\(project)/\(role)" }
    static func scope(task: String) -> String { "task:\(task)" }
    static func scope(_ row: Engine.Execution) -> String {
        if let project = row.project, let role = row.role { return scope(project: project, role: role) }
        return scope(task: row.id)
    }
    static func scope(_ record: TaskRecord) -> String {
        record.team.map { scope(project: $0.project, role: $0.role) } ?? scope(task: record.id)
    }

    /// The session as the run leaves it: what it said of it, else the one there was.
    /// A run told its session is gone leaves none, so nothing takes a dead one up again.
    static func session(_ record: TaskRecord, _ result: TaskResult, succeeded: Bool, kept: Engine.Session?, run: Engine.Run, now: Date) -> Engine.Session {
        let before = kept?.session ?? run.sessionBefore
        let gone = result.failure?.category == .unknownSession
        let next = NextSession.resolve(.init(clear: gone, session: result.session.map { .said($0) } ?? .unsaid), succeeded: succeeded,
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
}

extension StoreTransaction {
    func session(of record: TaskRecord) throws -> String? {
        if let row = try get(Engine.Session.self, TaskExecutor.scope(record)) { return row.session }
        guard let team = record.team else {
            return try all(Engine.Run.self, where: "execution = ?", [.text(record.id)], order: "n").reversed().compactMap(\.session).first
        }
        return try lastSession(project: team.project, role: team.role)
    }

    /// The latest session a role's runs named, for a role with no row of its own yet.
    func lastSession(project: String, role: String) throws -> String? {
        try query("SELECT session FROM runs WHERE project = ? AND role = ? AND session IS NOT NULL ORDER BY createdAt DESC, n DESC LIMIT 1",
                  [.text(project), .text(role)]).first?["session"]?.text
    }

    /// The conversation its last runs were on, when the next starts without one.
    func leftSession(of record: TaskRecord) throws -> String? {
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
