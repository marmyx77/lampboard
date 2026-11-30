import CSQLite
import Foundation

/// A value in a column.
public enum SQLValue: Equatable, Sendable {
    case null, int(Int64), real(Double), text(String)

    public var text: String? { if case .text(let v) = self { return v }; return nil }
    public var int: Int? { if case .int(let v) = self { return Int(v) }; return nil }
}

/// What SQLite said no with, or what the store refuses.
public enum StoreError: Error, Equatable, CustomStringConvertible {
    /// SQLite's own: the primary code, the extended one, its words.
    case sqlite(code: Int32, extended: Int32, message: String)
    /// Written by a `lampd` that knows more than this one.
    case newer(unknown: [Int], path: String)
    /// Not whole. Nothing is opened and nothing is repaired by itself.
    case damaged(String)
    /// Not a store of `lampd`'s.
    case foreign(String)
    case invalid(String)

    public var description: String {
        switch self {
        case .sqlite(let code, let extended, let message): return "the store: \(message) (\(code)/\(extended))"
        case .newer(let unknown, let path):
            return "the store \(path) was written by a newer lampd (migrations \(unknown.map(String.init).joined(separator: ", "))): "
                + "this one does not open it. Install the newer lampd again, or put back the copy it made before migrating (backups/)"
        case .damaged(let why): return "the store is damaged: \(why). Nothing was written; lampd backups are in backups/"
        case .foreign(let path): return "\(path) is not a store of lampd's"
        case .invalid(let why): return "the store: \(why)"
        }
    }

    /// The disk, or the file's limit, is full.
    public var isFull: Bool {
        if case .sqlite(let code, let extended, _) = self {
            // A file limit (RLIMIT_FSIZE) comes back as SQLITE_IOERR_WRITE, a macro Swift does not see.
            return code == SQLITE_FULL || extended == SQLITE_IOERR | (3 << 8)
        }
        return false
    }

    public var isBusy: Bool { if case .sqlite(let code, _, _) = self { return code == SQLITE_BUSY }; return false }
}

/// One connection to one file. Not shared between threads: `Store` holds a lock
/// around it.
final class SQLiteConnection {

    private let db: OpaquePointer
    private var statements: [String: OpaquePointer] = [:]
    private var waiting: Unmanaged<Waiting>?

    /// How long a write waits for the file, and since when this wait.
    final class Waiting {
        let limit: TimeInterval
        var since = Date()
        init(_ limit: TimeInterval) { self.limit = limit }
    }

    init(path: String, create: Bool) throws {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_EXRESCODE | (create ? SQLITE_OPEN_CREATE : 0)
        let code = sqlite3_open_v2(path, &handle, flags, nil)
        guard code == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "could not open \(path)"
            sqlite3_close_v2(handle)
            throw StoreError.sqlite(code: code & 0xff, extended: code, message: message)
        }
        db = handle
    }

    deinit {
        for statement in statements.values { sqlite3_finalize(statement) }
        sqlite3_close_v2(db)
        waiting?.release()
    }

    /// Waits for the file a millisecond or so at a time, up to `milliseconds`. SQLite's own
    /// waits grow to a tenth of a second: a writer that takes the file again within that
    /// tenth is never seen gone, and another process waited ten seconds and was refused
    /// (measured, 29 November 2026: 3 in 120 races at load 45).
    func busyTimeout(_ milliseconds: Int32) {
        waiting?.release()
        let box = Unmanaged.passRetained(Waiting(Double(milliseconds) / 1000))
        waiting = box
        sqlite3_busy_handler(db, { context, count in
            guard let context else { return 0 }
            let wait = Unmanaged<Waiting>.fromOpaque(context).takeUnretainedValue()
            if count == 0 { wait.since = Date() }
            guard Date().timeIntervalSince(wait.since) < wait.limit else { return 0 }
            usleep(useconds_t(UInt32.random(in: 300...1500)))
            return 1
        }, box.toOpaque())
    }

    var changes: Int { Int(sqlite3_changes64(db)) }
    var inTransaction: Bool { sqlite3_get_autocommit(db) == 0 }

    private func failure(_ code: Int32) -> StoreError {
        let extended = sqlite3_extended_errcode(db)
        return .sqlite(code: code & 0xff, extended: extended, message: String(cString: sqlite3_errmsg(db)))
    }

    /// Several statements, none of them with values: a migration's text, a pragma.
    func script(_ sql: String) throws {
        let code = sqlite3_exec(db, sql, nil, nil, nil)
        guard code == SQLITE_OK else { throw failure(code) }
    }

    /// One statement; its rows, each a column's name and value.
    @discardableResult
    func run(_ sql: String, _ values: [SQLValue] = []) throws -> [[String: SQLValue]] {
        let statement = try prepared(sql)
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        for (i, value) in values.enumerated() { try bind(value, at: Int32(i + 1), in: statement) }
        var rows: [[String: SQLValue]] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return rows }
            guard code == SQLITE_ROW else { throw failure(code) }
            rows.append(row(of: statement))
        }
    }

    private func prepared(_ sql: String) throws -> OpaquePointer {
        if let known = statements[sql] { return known }
        var statement: OpaquePointer?
        let code = sqlite3_prepare_v3(db, sql, -1, UInt32(SQLITE_PREPARE_PERSISTENT), &statement, nil)
        guard code == SQLITE_OK, let statement else { throw failure(code) }
        // A schema that changed under it is prepared again by SQLite itself.
        statements[sql] = statement
        return statement
    }

    private func bind(_ value: SQLValue, at index: Int32, in statement: OpaquePointer) throws {
        let code: Int32
        switch value {
        case .null: code = sqlite3_bind_null(statement, index)
        case .int(let v): code = sqlite3_bind_int64(statement, index, v)
        case .real(let v): code = sqlite3_bind_double(statement, index, v)
        case .text(let v):
            // SQLITE_TRANSIENT: SQLite copies it before this returns.
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            code = v.utf8.withContiguousStorageIfAvailable { buffer in
                buffer.baseAddress.map { base in
                    base.withMemoryRebound(to: CChar.self, capacity: buffer.count) {
                        sqlite3_bind_text64(statement, index, $0, sqlite3_uint64(buffer.count), transient, UInt8(SQLITE_UTF8))
                    }
                } ?? sqlite3_bind_text(statement, index, "", 0, transient)
            } ?? sqlite3_bind_text(statement, index, v, -1, transient)
        }
        guard code == SQLITE_OK else { throw failure(code) }
    }

    private func row(of statement: OpaquePointer) -> [String: SQLValue] {
        var out: [String: SQLValue] = [:]
        for i in 0..<sqlite3_column_count(statement) {
            let name = String(cString: sqlite3_column_name(statement, i))
            switch sqlite3_column_type(statement, i) {
            case SQLITE_INTEGER: out[name] = .int(sqlite3_column_int64(statement, i))
            case SQLITE_FLOAT: out[name] = .real(sqlite3_column_double(statement, i))
            case SQLITE_NULL: out[name] = .null
            default:
                let count = Int(sqlite3_column_bytes(statement, i))
                out[name] = sqlite3_column_text(statement, i).map { .text(String(decoding: UnsafeBufferPointer(start: $0, count: count), as: UTF8.self)) } ?? .null
            }
        }
        return out
    }

    /// A copy of the whole database, as it is now, to `path` (SQLite's own backup).
    func backUp(to path: String) throws {
        let copy = try SQLiteConnection(path: path, create: true)
        guard let backup = sqlite3_backup_init(copy.db, "main", db, "main") else { throw copy.failure(sqlite3_errcode(copy.db)) }
        let step = sqlite3_backup_step(backup, -1)
        let finish = sqlite3_backup_finish(backup)
        guard step == SQLITE_DONE, finish == SQLITE_OK else { throw copy.failure(finish == SQLITE_OK ? step : finish) }
    }
}
