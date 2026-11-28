import Foundation
import LampBoardCore
import SQLite3

/// opencode's state of a session on this Mac (r5.3 §21), read from its own
/// database with the system's SQLite, read-only: the query is `OpencodeState`'s
/// and so is what the messages mean, the same as another machine's probe uses.
/// No database, one that will not open or a table that is not there is no
/// reading: the row stays open or closed, and says nothing more.
enum OpencodeReader {

    static func reading(folder: String, created: Date?, now: Date) -> AgentReading? {
        let home = AppConfig.homeDirectory.path
        let dataHome = AppConfig.isUsingHomeOverride ? nil : ProcessInfo.processInfo.environment["XDG_DATA_HOME"]
        let path = OpencodeState.database(home: home, dataHome: dataHome)
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        // opencode writes while it works: a moment's wait, never the main thread's.
        sqlite3_busy_timeout(db, 300)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, OpencodeState.query, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, folder, -1, transient)
        sqlite3_bind_int64(statement, 2, OpencodeState.since(created))
        var records: [[String: Any]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let type = sqlite3_column_text(statement, 0), let data = sqlite3_column_text(statement, 1) else { continue }
            records.append(["type": String(cString: type), "data": String(cString: data)])
        }
        return OpencodeState.reading(OpencodeState.messages(records), now: now)
    }
}
