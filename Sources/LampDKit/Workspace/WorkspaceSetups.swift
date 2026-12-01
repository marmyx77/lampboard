import Foundation
import LampBoardCore

/// The setups the person let (D411): a row of lampd's own store, sealed by lampd, written by the
/// person's verb alone. A project declares its setup in its folder; nothing of it runs until the
/// person lets that very setup, and a change of the file after is not run: it is said, red.
public struct WorkspaceSetups {
    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    public struct Allowed: Equatable, Sendable {
        public var project: String
        public var setup: WorkspaceSetup
        public var digest: String
        public var by: String
        public var at: Date
    }

    /// What a run of a project meets.
    public enum Check: Equatable, Sendable {
        /// Off: the person let nothing for this project. A run is as it always was.
        case off
        case run(WorkspaceSetup)
        /// The project's file is not what the person let: nothing of it runs, and the run is not started.
        case changed(String)
    }

    /// Nil when there is none, or one whose seal does not hold: then it is off, never more.
    public func allowed(_ project: String) -> Allowed? { all().first { $0.project == project } }

    public func all() -> [Allowed] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [] }
        return (try? store.read { tx in
            try tx.query("SELECT * FROM workspaceSetups ORDER BY project").compactMap { row -> Allowed? in
                guard let project = row["project"]?.text, let json = row["specJson"]?.text, let digest = row["digest"]?.text,
                      let by = row["allowedBy"]?.text, let at = row["allowedAt"]?.text.flatMap(EngineRowCodec.date),
                      RunSeal(paths: paths).holds("workspace", Self.sealed(project, json, digest, by, at), row["proof"]?.text),
                      let setup = try? JSONDecoder().decode(WorkspaceSetup.self, from: Data(json.utf8)), setup.digest == digest else { return nil }
                return Allowed(project: project, setup: setup, digest: digest, by: by, at: at)
            }
        }) ?? []
    }

    /// The rows whose seal does not hold: somebody wrote the store's file. Each is red.
    public func forged() -> [String] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [] }
        let rows = (try? store.read { try $0.query("SELECT project FROM workspaceSetups ORDER BY project") }) ?? []
        let held = Set(all().map(\.project))
        return rows.compactMap { $0["project"]?.text }.filter { !held.contains($0) }
    }

    /// The person lets the setup the project's file says now.
    public func allow(project: String, folder: String, by: String, now: Date) throws -> Allowed {
        guard let found = WorkspaceSetup.fileDigest(folder: folder) else {
            throw WorkspaceSetup.Refusal("\(project) declares no setup: \(folder)/\(WorkspaceSetup.file) is not there")
        }
        guard let setup = found.setup else { throw WorkspaceSetup.Refusal("\(project)'s \(WorkspaceSetup.file) is not taken: \(found.problem ?? "?")") }
        let json = String(decoding: try TaskLedger.encoder.encode(setup), as: UTF8.self)
        let at = EngineRowCodec.stamp(now), when = EngineRowCodec.date(at) ?? now
        guard let proof = RunSeal(paths: paths).seal("workspace", Self.sealed(project, json, setup.digest, by, when)) else {
            throw LampDError.io("lampd's seal could not be made: nothing was let")
        }
        try Store.open(paths).write { tx in
            try tx.query("""
            INSERT INTO workspaceSetups (project, specJson, digest, source, allowedBy, allowedAt, proof) VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(project) DO UPDATE SET specJson = excluded.specJson, digest = excluded.digest, source = excluded.source,
              allowedBy = excluded.allowedBy, allowedAt = excluded.allowedAt, proof = excluded.proof
            """, [.text(project), .text(json), .text(setup.digest), .text(WorkspaceSetup.file), .text(by), .text(at), .text(proof)])
        }
        return Allowed(project: project, setup: setup, digest: setup.digest, by: by, at: when)
    }

    /// Off again. - Returns: whether there was one.
    public func off(project: String) throws -> Bool {
        let had = try Store.open(paths).read { try $0.query("SELECT 1 FROM workspaceSetups WHERE project = ?", [.text(project)]) }.isEmpty == false
        try Store.open(paths).write { try $0.query("DELETE FROM workspaceSetups WHERE project = ?", [.text(project)]) }
        return had
    }

    /// What a run in `folder` of `project` runs: what the person let, while the project's file still says it.
    public func check(project: String, folder: String) -> Check {
        if forged().contains(project) { return .changed("\(project)'s setup in lampd's store does not carry lampd's seal: somebody wrote it there") }
        guard let allowed = allowed(project) else { return .off }
        guard let now = WorkspaceSetup.fileDigest(folder: folder) else {
            return .changed("\(project)'s setup was let, and \(WorkspaceSetup.file) is no longer in \(folder)")
        }
        guard now.digest == allowed.digest else {
            return .changed("\(project)'s \(WorkspaceSetup.file) was changed since you let it\(now.problem.map { " (\($0))" } ?? "")")
        }
        return .run(allowed.setup)
    }

    static func sealed(_ project: String, _ json: String, _ digest: String, _ by: String, _ at: Date) -> String {
        [project, json, digest, by, EngineRowCodec.stamp(at)].map { "\($0.utf8.count):\($0)" }.joined(separator: "|")
    }
}
