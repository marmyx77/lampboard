import Foundation
import LampBoardCore

/// What a write that must be the first to do it came to.
public enum InsertOutcome<Row: EngineRow>: Equatable, Sendable {
    case inserted
    /// The same key, the same content: written before.
    case same(Row)
    /// The same key, another content (their 409).
    case conflict(Row)
}

/// The store inside one transaction. Not kept past it.
public struct StoreTransaction {
    let connection: SQLiteConnection
    /// The moment of the transaction, for every row it writes.
    public let at: Date
    let paths: LampDPaths
    /// What is done once the write is the file's, never before: a signal to another process.
    let after = AfterCommit()

    final class AfterCommit {
        var work: [() -> Void] = []
    }

    init(_ connection: SQLiteConnection, at: Date, paths: LampDPaths) {
        self.connection = connection
        self.at = at
        self.paths = paths
    }

    /// Done when the transaction is committed; not at all when it is not.
    func afterCommit(_ body: @escaping () -> Void) { after.work.append(body) }

    static func quoted(_ name: String) -> String { "\"\(name)\"" }
    static func matching(_ columns: [String]) -> String { columns.map { quoted($0) + " = ?" }.joined(separator: " AND ") }

    // MARK: reading

    /// A query of a lane's own.
    @discardableResult
    public func query(_ sql: String, _ values: [SQLValue] = []) throws -> [[String: SQLValue]] { try connection.run(sql, values) }

    public func get<R: EngineRow>(_ type: R.Type, _ key: String...) throws -> R? { try get(type, key: key.map(SQLValue.text)) }

    public func get<R: EngineRow>(_ type: R.Type, key: [SQLValue]) throws -> R? {
        guard key.count == R.key.count else { throw StoreError.invalid("\(R.table) is named by \(R.key.joined(separator: ", "))") }
        return try connection.run("SELECT * FROM \(R.table) WHERE \(Self.matching(R.key))", key).first.map { try EngineRowCodec.row(type, $0) }
    }

    /// - Parameter condition: SQL over the columns, with `?` for the values.
    public func all<R: EngineRow>(_ type: R.Type, where condition: String = "1", _ values: [SQLValue] = [], order: String? = nil) throws -> [R] {
        try connection.run("SELECT * FROM \(R.table) WHERE \(condition)" + (order.map { " ORDER BY \($0)" } ?? ""), values)
            .map { try EngineRowCodec.row(type, $0) }
    }

    // MARK: writing

    public func insert<R: EngineRow>(_ row: R) throws {
        let values = try EngineRowCodec.values(row).sorted { $0.key < $1.key }
        try connection.run("INSERT INTO \(R.table) (\(values.map { Self.quoted($0.key) }.joined(separator: ", "))) "
                           + "VALUES (\(values.map { _ in "?" }.joined(separator: ", ")))", values.map(\.value))
        StoreFault.reach(.firstStatement)
    }

    /// The row as it is now, whatever it was: for a row only this writer writes.
    public func save<R: EngineRow>(_ row: R) throws {
        let values = try EngineRowCodec.values(row)
        if try get(R.self, key: R.key.map { values[$0] ?? .null }) == nil { try insert(row) } else { try update(row, values: values) }
    }

    /// Every column of it, the absent ones too.
    func update<R: EngineRow>(_ row: R, values: [String: SQLValue]? = nil) throws {
        let values = try values ?? EngineRowCodec.values(row)
        let set = try columns(R.table).filter { !R.key.contains($0) }
        try connection.run("UPDATE \(R.table) SET \(set.map { Self.quoted($0) + " = ?" }.joined(separator: ", ")) WHERE \(Self.matching(R.key))",
                           set.map { values[$0] ?? .null } + R.key.map { values[$0] ?? .null })
        guard connection.changes == 1 else { throw StoreError.invalid("a \(R.table) row to change is not there") }
        StoreFault.reach(.firstStatement)
    }

    func columns(_ table: String) throws -> [String] {
        try connection.run("SELECT name FROM pragma_table_info(?) ORDER BY cid", [.text(table)]).compactMap { $0["name"]?.text }
    }

    /// The first with this key wins; the same again is no harm; another under
    /// the same key is told, never written over.
    /// - Parameters:
    ///   - unique: the columns of the key.
    ///   - same: the columns that must agree.
    public func insertOnce<R: EngineRow>(_ row: R, unique: [String], same: [String]) throws -> InsertOutcome<R> {
        let values = try EngineRowCodec.values(row)
        let key = unique.map { values[$0] ?? .null }
        guard !key.contains(.null) else { throw StoreError.invalid("\(R.table): a key with nothing in it") }
        if let found = try connection.run("SELECT * FROM \(R.table) WHERE \(Self.matching(unique))", key).first {
            let known = try EngineRowCodec.row(R.self, found)
            return same.allSatisfy { (found[$0] ?? .null) == (values[$0] ?? .null) } ? .same(known) : .conflict(known)
        }
        try insert(row)
        return .inserted
    }
}
