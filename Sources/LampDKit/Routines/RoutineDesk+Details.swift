import Foundation
import LampBoardCore

/// What a routine, its triggers and its runs have beside the contract's columns
/// (docs/11, lane 5: steps 50–59).
extension RoutineDesk {

    public struct TriggerDetail: Codable, Equatable, Sendable {
        public var archivedAt: Date?
        /// No clock and no call: its role does it at each wake (R18).
        public var standing = false
        public var publicId: String?
        public var mode: WebhookAuth.Mode?
        public var replayWindow: Int?
        public var testing = false
        public var lastDelivery: WebhookDelivery?
        public var rotatedAt: Date?
        public var createdBy = ""
        public init() {}
    }

    /// What one firing was of.
    public struct RunDetail: Equatable, Sendable {
        public var source: Source
        public var fingerprint: String
        public var revision: Int
        /// Another role for this run alone.
        public var role: String?
        public var by: String
        /// The run of the engine that asked for it (R24).
        public var causedBy: String?
        /// It had failed, and its task went on and passed (R30).
        public var passedAt: Date?
    }

    public enum Source: String, Codable, Sendable, CaseIterable { case schedule, manual, api, webhook, standing }

    static func date(_ v: SQLValue?) -> Date? { v?.text.flatMap(EngineRowCodec.date) }
    static func text(_ s: String?) -> SQLValue { s.map(SQLValue.text) ?? .null }
    static func json<T: Encodable>(_ value: T) -> String { (try? EngineRowCodec.encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "null" }

    // MARK: a trigger's

    static func detail(_ tx: StoreTransaction, trigger id: String) throws -> TriggerDetail {
        var out = TriggerDetail()
        guard let row = try tx.query("SELECT * FROM routineTriggerDetails WHERE \"trigger\" = ?", [.text(id)]).first else { return out }
        out.archivedAt = date(row["archivedAt"])
        out.standing = row["standing"]?.int == 1
        out.publicId = row["publicId"]?.text
        out.mode = row["mode"]?.text.flatMap(WebhookAuth.Mode.init)
        out.replayWindow = row["replayWindow"]?.int
        out.testing = row["testing"]?.int == 1
        out.lastDelivery = row["lastDelivery"]?.text.flatMap { try? EngineRowCodec.decoder.decode(WebhookDelivery.self, from: Data($0.utf8)) }
        out.rotatedAt = date(row["rotatedAt"])
        out.createdBy = row["createdBy"]?.text ?? ""
        return out
    }

    static func put(_ tx: StoreTransaction, trigger id: String, _ d: TriggerDetail) throws {
        let values: [SQLValue] = [.text(id), stamp(d.archivedAt), .int(d.standing ? 1 : 0), text(d.publicId), text(d.mode?.rawValue), d.replayWindow.map { .int(Int64($0)) } ?? .null,
                                  .int(d.testing ? 1 : 0), text(d.lastDelivery.map(json)), stamp(d.rotatedAt), .text(d.createdBy)]
        _ = try tx.query("INSERT OR REPLACE INTO routineTriggerDetails (\"trigger\", archivedAt, standing, publicId, mode, replayWindow, testing, lastDelivery, rotatedAt, createdBy) "
                         + "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)", values)
    }

    public func detail(trigger id: String) throws -> TriggerDetail { try store.read { try Self.detail($0, trigger: id) } }

    /// The triggers there are: one put away is none, until it is brought back.
    static func triggers(_ tx: StoreTransaction, _ routine: String, all: Bool = false) throws -> [Engine.RoutineTrigger] {
        try tx.all(Engine.RoutineTrigger.self, where: "routine = ?" + (all ? "" : " AND id NOT IN (SELECT \"trigger\" FROM routineTriggerDetails WHERE archivedAt IS NOT NULL)"),
                   [.text(routine)], order: "createdAt, id")
    }

    // MARK: a routine's

    static func scope(_ tx: StoreTransaction, _ routine: String) throws -> RoutineActivity.Scope {
        try tx.query("SELECT activityScope FROM routineDetails WHERE routine = ?", [.text(routine)]).first?["activityScope"]?.text.flatMap(RoutineActivity.Scope.init) ?? .everywhere
    }

    static func put(_ tx: StoreTransaction, routine: String, scope: RoutineActivity.Scope) throws {
        _ = try tx.query("INSERT INTO routineDetails (routine, activityScope) VALUES (?, ?) ON CONFLICT (routine) DO UPDATE SET activityScope = excluded.activityScope",
                         [.text(routine), .text(scope.rawValue)])
    }

    public func scope(_ routine: String) throws -> RoutineActivity.Scope { try store.read { try Self.scope($0, routine) } }

    // MARK: a run's

    static func put(_ tx: StoreTransaction, run: String, _ d: RunDetail) throws {
        _ = try tx.query("INSERT INTO routineRunDetails (run, source, fingerprint, revision, role, \"by\", causedBy) VALUES (?, ?, ?, ?, ?, ?, ?)",
                         [.text(run), .text(d.source.rawValue), .text(d.fingerprint), .int(Int64(d.revision)), text(d.role), .text(d.by), text(d.causedBy)])
    }

    static func detail(_ tx: StoreTransaction, run: String) throws -> RunDetail? {
        guard let row = try tx.query("SELECT * FROM routineRunDetails WHERE run = ?", [.text(run)]).first, let source = row["source"]?.text.flatMap(Source.init) else { return nil }
        return RunDetail(source: source, fingerprint: row["fingerprint"]?.text ?? "", revision: row["revision"]?.int ?? 0, role: row["role"]?.text, by: row["by"]?.text ?? "",
                         causedBy: row["causedBy"]?.text, passedAt: date(row["passedAt"]))
    }

    public func detail(run id: String) throws -> RunDetail? { try store.read { try Self.detail($0, run: id) } }
}
