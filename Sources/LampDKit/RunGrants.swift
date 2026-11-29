import Foundation
import LampBoardCore

/// The grants of the roles' runs: a table of `lampd`'s own store, written by the
/// person's verb and by nothing that reads a project's folder (D226, D270).
public struct RunGrants {
    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    public struct Row: Equatable, Sendable {
        public var project: String
        public var role: String
        public var grant: RunGrant
        public var by: String
        public var at: Date
    }

    /// Nil when there is none, or one that cannot be read: then a run is what it is
    /// with none, never more.
    public func of(project: String, role: String) -> RunGrant? {
        all().first { $0.project == project && $0.role == role }?.grant
    }

    public func all() -> [Row] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [] }
        return (try? store.read { tx in
            try tx.query("SELECT * FROM runGrants ORDER BY project, role").compactMap { row -> Row? in
                guard let project = row["project"]?.text, let role = row["role"]?.text, let said = row["grantJson"]?.text, let by = row["grantedBy"]?.text,
                      let at = row["grantedAt"]?.text.flatMap(EngineRowCodec.date),
                      let grant = try? JSONDecoder().decode(RunGrant.self, from: Data(said.utf8)) else { return nil }
                return Row(project: project, role: role, grant: grant, by: by, at: at)
            }
        }) ?? []
    }

    public func set(project: String, role: String, _ grant: RunGrant, by: String, now: Date) throws {
        let json = String(decoding: try TaskLedger.encoder.encode(grant), as: UTF8.self)
        try Store.open(paths).write { tx in
            try tx.query("""
            INSERT INTO runGrants (project, role, grantJson, grantedBy, grantedAt) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(project, role) DO UPDATE SET grantJson = excluded.grantJson, grantedBy = excluded.grantedBy, grantedAt = excluded.grantedAt
            """, [.text(project), .text(role), .text(json), .text(by), .text(EngineRowCodec.stamp(now))])
        }
    }

    /// - Returns: whether there was one.
    public func revoke(project: String, role: String) throws -> Bool {
        let had = of(project: project, role: role) != nil
        try Store.open(paths).write { tx in try tx.query("DELETE FROM runGrants WHERE project = ? AND role = ?", [.text(project), .text(role)]) }
        return had
    }
}
