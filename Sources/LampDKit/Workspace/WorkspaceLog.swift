import Foundation
import LampBoardCore

/// Every command and service a run's setup started, and every port it held (D411): written as it
/// happens, kept after the run, read by `lampd workspace show` and the Mac. A fault is a line of its
/// own, red wherever it is shown.
public struct WorkspaceLog {
    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    public enum Kind: String, Codable, Sendable { case provision, teardown, service, fault }

    /// What is red: each one a fault the person is shown (D411).
    public enum Fault: String, Codable, Sendable, CaseIterable {
        /// The project's setup is not what the person let; the run was not started.
        case changed
        /// A command of the setup failed; the run was not started.
        case setupFailed = "setup-failed"
        /// A service did not come up, or did not answer its health check.
        case notReady = "not-ready"
        /// Something of a service was still alive after its run: it was stopped then.
        case leftRunning = "left-running"
        /// A port was still held after its run, or its lease was never given back.
        case portLeaked = "port-leaked"
        /// A setup in lampd's store without lampd's seal.
        case forged
    }

    public struct Op: Codable, Equatable, Sendable {
        public var id: Int
        public var project: String
        public var run: String
        public var kind: String
        public var name: String
        public var command: String
        /// `running`, `ok`, `failed`, `stopped`, `red`.
        public var state: String
        public var detail: String?
        public var output: String?
        public var at: Date
        public var endedAt: Date?
        public var isRed: Bool { state == "red" || state == "failed" }
    }

    public struct Lease: Codable, Equatable, Sendable {
        public var port: Int
        public var project: String
        public var run: String
        public var service: String
        public var pid: Int?
        public var mark: String
        public var leasedAt: Date
        public var releasedAt: Date?
    }

    /// The last of a command's output kept: a tail, its secrets' names never more than said.
    static let outputTail = 2_000

    // MARK: ops

    @discardableResult
    public func begin(project: String, run: String, _ kind: Kind, name: String, command: String, now: Date) -> Int? {
        try? Store.open(paths, now: { now }).write { tx -> Int? in
            try tx.query("INSERT INTO workspaceOps (project, run, kind, name, command, state, at) VALUES (?, ?, ?, ?, ?, 'running', ?)",
                         [.text(project), .text(run), .text(kind.rawValue), .text(name), .text(command), .text(EngineRowCodec.stamp(now))])
            return try tx.query("SELECT last_insert_rowid() AS id").first?["id"]?.int
        } ?? nil
    }

    public func end(_ id: Int?, _ state: String, detail: String? = nil, output: String? = nil, now: Date) {
        guard let id else { return }
        _ = try? Store.open(paths, now: { now }).write { tx in
            try tx.query("UPDATE workspaceOps SET state = ?, detail = ?, output = ?, endedAt = ? WHERE id = ?",
                         [.text(state), detail.map { .text(String($0.prefix(1_000))) } ?? .null,
                          output.map { .text(String(SecretRedaction.text($0, known: WorkspaceRun.secrets).suffix(Self.outputTail))) } ?? .null, .text(EngineRowCodec.stamp(now)), .int(Int64(id))])
        }
    }

    /// A fault, red: one line, ended as it is written.
    public func fault(project: String, run: String, _ fault: Fault, _ words: String, now: Date) {
        let id = begin(project: project, run: run, .fault, name: fault.rawValue, command: "", now: now)
        end(id, "red", detail: words, now: now)
        LampDLog(file: paths.logFile).write("workspace \(project) \(run): \(fault.rawValue): \(words)")
    }

    public func ops(project: String? = nil, run: String? = nil, limit: Int = 50) -> [Op] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [] }
        var clauses: [String] = [], values: [SQLValue] = []
        if let project { clauses.append("project = ?"); values.append(.text(project)) }
        if let run { clauses.append("run = ?"); values.append(.text(run)) }
        let sql = "SELECT * FROM workspaceOps" + (clauses.isEmpty ? "" : " WHERE " + clauses.joined(separator: " AND ")) + " ORDER BY id DESC LIMIT \(max(1, limit))"
        return ((try? store.read { try $0.query(sql, values) }) ?? []).compactMap { r in
            guard let id = r["id"]?.int, let project = r["project"]?.text, let run = r["run"]?.text, let kind = r["kind"]?.text, let name = r["name"]?.text,
                  let command = r["command"]?.text, let state = r["state"]?.text, let at = r["at"]?.text.flatMap(EngineRowCodec.date) else { return nil }
            return Op(id: id, project: project, run: run, kind: kind, name: name, command: command, state: state, detail: r["detail"]?.text,
                      output: r["output"]?.text, at: at, endedAt: r["endedAt"]?.text.flatMap(EngineRowCodec.date))
        }.reversed()
    }

    // MARK: ports

    /// The port held for a run's service: refused when another holds it.
    public func lease(_ port: Int, project: String, run: String, service: String, mark: String, now: Date) -> Bool {
        (try? Store.open(paths, now: { now }).write { tx -> Bool in
            if !(try tx.query("SELECT 1 FROM workspacePorts WHERE port = ? AND releasedAt IS NULL", [.int(Int64(port))])).isEmpty { return false }
            try tx.query("""
            INSERT INTO workspacePorts (port, project, run, service, mark, leasedAt) VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(port) DO UPDATE SET project = excluded.project, run = excluded.run, service = excluded.service, pid = NULL,
              mark = excluded.mark, leasedAt = excluded.leasedAt, releasedAt = NULL
            """, [.int(Int64(port)), .text(project), .text(run), .text(service), .text(mark), .text(EngineRowCodec.stamp(now))])
            return true
        }) ?? false
    }

    public func started(port: Int, pid: Int32) {
        _ = try? Store.open(paths).write { try $0.query("UPDATE workspacePorts SET pid = ? WHERE port = ? AND releasedAt IS NULL", [.int(Int64(pid)), .int(Int64(port))]) }
    }

    public func release(port: Int, run: String, now: Date) {
        _ = try? Store.open(paths, now: { now }).write { tx in
            try tx.query("UPDATE workspacePorts SET releasedAt = ? WHERE port = ? AND run = ? AND releasedAt IS NULL",
                         [.text(EngineRowCodec.stamp(now)), .int(Int64(port)), .text(run)])
        }
    }

    /// The leases not given back, of one run or of all.
    public func open(run: String? = nil) -> [Lease] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [] }
        let rows = (try? store.read { tx in
            try run.map { try tx.query("SELECT * FROM workspacePorts WHERE releasedAt IS NULL AND run = ? ORDER BY port", [.text($0)]) }
                ?? tx.query("SELECT * FROM workspacePorts WHERE releasedAt IS NULL ORDER BY port")
        }) ?? []
        return rows.compactMap { r in
            guard let port = r["port"]?.int, let project = r["project"]?.text, let run = r["run"]?.text, let service = r["service"]?.text,
                  let mark = r["mark"]?.text, let at = r["leasedAt"]?.text.flatMap(EngineRowCodec.date) else { return nil }
            return Lease(port: port, project: project, run: run, service: service, pid: r["pid"]?.int, mark: mark, leasedAt: at, releasedAt: nil)
        }
    }
}
