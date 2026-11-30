import Foundation
import LampBoardCore

/// A row with a state and a version, moved by compare-and-set.
public protocol EngineStateRow: EngineRow {
    associatedtype State: RawRepresentable & Equatable & Sendable where State.RawValue == String
    var state: State { get set }
    var version: Int { get set }
    var updatedAt: Date { get set }
}

extension Engine.Run: EngineStateRow {}
extension Engine.Wake: EngineStateRow {}
extension Engine.Work: EngineStateRow {}
extension Engine.Role: EngineStateRow {}
extension Engine.AnswerDelivery: EngineStateRow {}
extension Engine.Request: EngineStateRow {}
extension Engine.Product: EngineStateRow {}
extension Engine.Routine: EngineStateRow {}
extension Engine.RoutineRun: EngineStateRow {}

public enum MoveOutcome<Row: EngineRow>: Equatable, Sendable {
    case moved(Row)
    /// It was so already.
    case same(Row)
    /// The contract does not allow it.
    case refused(Row, String)
    /// Somebody moved it first: the loss is written down, nothing else is.
    case lost(found: Row?)

    public var won: Row? { if case .moved(let row) = self { return row }; return nil }
}

extension StoreTransaction {

    /// An event on a row, from the state its writer saw. Exactly one of two
    /// writers that saw the same state wins; the other is told what it is now,
    /// and the loss is kept in `casLosses` (and, for a run, in its events).
    /// - Parameters:
    ///   - seen: the state the caller read, however long ago.
    ///   - version: the version too, when the state alone does not tell two moments apart.
    ///   - by: who, for the log: `exec`, `dispatcher`, `stop`…
    ///   - change: the other fields of the same write.
    public func move<R: EngineStateRow>(_ type: R.Type, _ key: String..., seen: R.State, version: Int? = nil, event: R.State.Event, by: String,
                                        change: (inout R) -> Void = { _ in }) throws -> MoveOutcome<R> where R.State: EngineState {
        try move(type, key: key, seen: seen, version: version, name: event.rawValue, by: by, to: { $0.after(event) }, change: change)
    }

    /// A role's command, whose table has a resume state of its own.
    public func move(role id: String, seen: RoleState, version: Int? = nil, command: RoleState.Command, resumeState: RoleState = .ready,
                     by: String, change: (inout Engine.Role) -> Void = { _ in }) throws -> MoveOutcome<Engine.Role> {
        try move(Engine.Role.self, key: [id], seen: seen, version: version, name: command.rawValue, by: by,
                 to: { $0.after(command, resumeState: resumeState) }, change: change)
    }

    func move<R: EngineStateRow>(_ type: R.Type, key: [String], seen: R.State, version: Int?, name: String, by: String,
                                 to: (R.State) -> EngineMove<R.State>, change: (inout R) -> Void) throws -> MoveOutcome<R> {
        let found = try get(type, key: key.map(SQLValue.text))
        guard var row = found, row.state == seen, version == nil || row.version == version else {
            try lost(type, key: key, expected: seen.rawValue + (version.map { "@\($0)" } ?? ""),
                     found: found.map { "\($0.state.rawValue)@\($0.version)" }, wanted: name, by: by)
            return .lost(found: found)
        }
        switch to(row.state) {
        case .refused(let why): return .refused(row, why)
        case .same: return .same(row)
        case .to(let next):
            // Work that needs the person's review is not done without it, whoever says so (A-I41).
            if type == Engine.Work.self, next.rawValue == WorkState.done.rawValue, let why = try RequiredReviewDesk.refusal(key[0], self) { return .refused(row, why) }
            let before = row.version
            row.state = next
            change(&row)
            row.state = next
            row.version = before + 1
            row.updatedAt = at
            let values = try EngineRowCodec.values(row)
            let set = try columns(R.table).filter { !R.key.contains($0) }
            try connection.run("UPDATE \(R.table) SET \(set.map { Self.quoted($0) + " = ?" }.joined(separator: ", ")) "
                               + "WHERE \(Self.matching(R.key)) AND state = ? AND version = ?",
                               set.map { values[$0] ?? .null } + key.map(SQLValue.text) + [.text(seen.rawValue), .int(Int64(before))])
            guard connection.changes == 1 else {
                try lost(type, key: key, expected: seen.rawValue, found: nil, wanted: name, by: by)
                return .lost(found: try get(type, key: key.map(SQLValue.text)))
            }
            StoreFault.reach(.firstStatement)
            if type == Engine.Run.self {
                try note(run: key[0], kind: .state, by: by, payload: .object(["from": .string(seen.rawValue), "to": .string(next.rawValue),
                                                                            "event": .string(name)]))
            }
            return .moved(row)
        }
    }

    private func lost<R: EngineStateRow>(_ type: R.Type, key: [String], expected: String, found: String?, wanted: String, by: String) throws {
        try connection.run("INSERT INTO casLosses (at, tableName, rowKey, expected, found, wanted, by) VALUES (?, ?, ?, ?, ?, ?, ?)",
                           [.text(EngineRowCodec.stamp(at)), .text(R.table), .text(key.joined(separator: " ")), .text(expected),
                            found.map(SQLValue.text) ?? .null, .text(wanted), .text(by)])
        if type == Engine.Run.self, let found {
            try note(run: key[0], kind: .lost, by: by, payload: .object(["wanted": .string(wanted), "expected": .string(expected), "found": .string(found)]))
        }
    }

    /// One more event of a run, with the next number.
    @discardableResult
    public func note(run: String, kind: Engine.RunEvent.Kind, sourceEvent: String? = nil, by: String, payload: Engine.JSON? = nil) throws -> Bool {
        try note(run: run, kind: kind.rawValue, sourceEvent: sourceEvent, by: by, payload: payload)
    }

    /// False when this source's event is already there.
    @discardableResult
    public func note(run: String, kind: String, sourceEvent: String? = nil, by: String, payload: Engine.JSON? = nil) throws -> Bool {
        if let sourceEvent, try !query("SELECT 1 FROM runEvents WHERE run = ? AND sourceEvent = ?", [.text(run), .text(sourceEvent)]).isEmpty { return false }
        let last = try query("SELECT max(seq) AS seq FROM runEvents WHERE run = ?", [.text(run)]).first?["seq"]?.int ?? 0
        try insert(Engine.RunEvent(run: run, seq: last + 1, at: at, kind: kind, sourceEvent: sourceEvent, by: by, payload: payload))
        return true
    }

    /// A compare-and-set on a column of a lane's own: a trigger's `nextAt`, a
    /// piece of work's `run`. True when this writer won; a loss is written down.
    /// `version` and `updatedAt` move with it.
    public func claim<R: EngineRow>(_ type: R.Type, _ key: String..., column: String, seen: SQLValue, set: [String: SQLValue], by: String) throws -> Bool {
        let set = set.sorted { $0.key < $1.key }
        try connection.run("UPDATE \(R.table) SET \(set.map { Self.quoted($0.key) + " = ?, " }.joined())version = version + 1, updatedAt = ? "
                           + "WHERE \(Self.matching(R.key)) AND \(Self.quoted(column)) IS ?",
                           set.map(\.value) + [.text(EngineRowCodec.stamp(at))] + key.map(SQLValue.text) + [seen])
        if connection.changes == 1 { return true }
        let found = try connection.run("SELECT \(Self.quoted(column)) AS v FROM \(R.table) WHERE \(Self.matching(R.key))", key.map(SQLValue.text)).first?["v"]
        try connection.run("INSERT INTO casLosses (at, tableName, rowKey, expected, found, wanted, by) VALUES (?, ?, ?, ?, ?, ?, ?)",
                           [.text(EngineRowCodec.stamp(at)), .text(R.table), .text(key.joined(separator: " ")), .text("\(column)=\(seen)"),
                            .text(found.map { "\($0)" } ?? "no row"), .text(set.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")), .text(by)])
        return false
    }
}
