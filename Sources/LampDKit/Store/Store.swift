import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The engine's store (D210): one SQLite file, `engine.db`, in the state folder.
///
/// WAL, every commit synced (`synchronous=FULL`), foreign keys on, one writer at
/// a time (`BEGIN IMMEDIATE`, waiting up to `busyTimeout`): the service, the unit
/// of a run and a `lampd` from a terminal may all have it open. A write is one
/// transaction or nothing. The schema is named steps (`StoreMigrations`), each
/// applied once in its own transaction, after a copy of the file; a store with a
/// step this `lampd` does not know is not opened.
///
/// The Registro is not in it: `registro.jsonl` is what it was. What a write of
/// the engine's has to say there goes through the outbox (`Store+Outbox`).
public final class Store: @unchecked Sendable {

    /// «LAMP», in the file's header.
    static let applicationId = 0x4C41_4D50
    public static let busyTimeout: TimeInterval = 10
    static let baseTable = "migrations"

    public let path: String
    public let paths: LampDPaths
    let connection: SQLiteConnection
    private let lock = NSLock()
    private let now: () -> Date

    private init(paths: LampDPaths, path: String, connection: SQLiteConnection, now: @escaping () -> Date) {
        self.paths = paths
        self.path = path
        self.connection = connection
        self.now = now
    }

    public static func file(_ paths: LampDPaths) -> String { paths.stateDirectory + "/engine.db" }
    public static func exists(_ paths: LampDPaths) -> Bool { FileManager.default.fileExists(atPath: file(paths)) }

    /// Opens the store, making it or migrating it when it must.
    public static func open(_ paths: LampDPaths, now: @escaping () -> Date = Date.init) throws -> Store {
        try open(paths, migrations: StoreMigrations.all, now: now)
    }

    /// - Parameter migrate: false only looks: the steps still to apply are left.
    package static func open(_ paths: LampDPaths, migrations: [StoreMigration], migrate: Bool = true,
                             now: @escaping () -> Date = Date.init) throws -> Store {
        let path = file(paths)
        try LampDPaths.makeDirectory(paths.stateDirectory)
        if !FileManager.default.fileExists(atPath: path) {
            // Made here so that the file, and the two beside it, are the account's alone.
            let fd = Self.create(path)
            guard fd >= 0 || errno == EEXIST else { throw LampDError.io("could not make \(path): \(String(cString: strerror(errno)))") }
            if fd >= 0 { close(fd) }
        }
        // The account's own file, never a link: a home that is itself behind one is fine.
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid() else { throw StoreError.foreign(path) }
        let connection = try SQLiteConnection(path: path, create: false)
        connection.busyTimeout(Int32(busyTimeout * 1000))
        // Looked at before anything is written, the journal's mode included.
        let applied = try known(connection, path: path, migrations: migrations)
        try settings(connection, path: path)
        let store = Store(paths: paths, path: path, connection: connection, now: now)
        if migrate, migrations.contains(where: { applied[$0.number] == nil }) { try store.migrate(migrations) }
        return store
    }

    private static func create(_ path: String) -> Int32 {
        #if canImport(Glibc)
        return Glibc.open(path, O_RDWR | O_CREAT | O_EXCL, 0o600)
        #elseif canImport(Musl)
        return Musl.open(path, O_RDWR | O_CREAT | O_EXCL, 0o600)
        #else
        return Darwin.open(path, O_RDWR | O_CREAT | O_EXCL, 0o600)
        #endif
    }

    private static func settings(_ connection: SQLiteConnection, path: String) throws {
        // Turning it on needs the file alone: one process at a time.
        if try connection.run("PRAGMA journal_mode").first?.values.first?.text != "wal" {
            let mode = try FileLock.with(path + ".migrate.lock") { try connection.run("PRAGMA journal_mode=WAL").first?.values.first?.text }
            guard mode == "wal" else { throw StoreError.invalid("its file system takes no WAL (\(mode ?? "?"))") }
        }
        try connection.script("""
        PRAGMA synchronous=FULL; PRAGMA foreign_keys=ON; PRAGMA trusted_schema=OFF; PRAGMA cell_size_check=ON;
        PRAGMA recursive_triggers=ON; PRAGMA journal_size_limit=67108864;
        """)
        #if canImport(Darwin)
        // A Mac's fsync does not reach the platter.
        try connection.script("PRAGMA fullfsync=1; PRAGMA checkpoint_fullfsync=1;")
        #endif
    }

    /// The steps applied, with their checksums. Refuses a file that is not a
    /// store, a step this `lampd` does not know, and a step whose words changed.
    private static func known(_ connection: SQLiteConnection, path: String, migrations: [StoreMigration]) throws -> [Int: String] {
        let rows: [[String: SQLValue]]
        do {
            let id = try connection.run("PRAGMA application_id").first?.values.first?.int ?? 0
            let tables = try connection.run("SELECT name FROM sqlite_schema WHERE type = 'table'").compactMap { $0["name"]?.text }
            if tables.isEmpty { return [:] }
            guard id == applicationId, tables.contains(baseTable) else { throw StoreError.foreign(path) }
            rows = try connection.run("SELECT number, checksum FROM migrations")
        } catch StoreError.sqlite(let code, _, let message) where code == 11 || code == 26 {
            // SQLITE_CORRUPT, SQLITE_NOTADB.
            throw StoreError.damaged(message)
        }
        var applied: [Int: String] = [:]
        for row in rows { if let n = row["number"]?.int { applied[n] = row["checksum"]?.text ?? "" } }
        let mine = Dictionary(uniqueKeysWithValues: migrations.map { ($0.number, $0.checksum) })
        let unknown = applied.keys.filter { mine[$0] == nil }.sorted()
        guard unknown.isEmpty else { throw StoreError.newer(unknown: unknown, path: path) }
        for (number, checksum) in applied where mine[number] != checksum {
            throw StoreError.invalid("step \(number) was applied with other words than this lampd's: a step is never edited")
        }
        return applied
    }

    // MARK: the steps

    private func migrate(_ migrations: [StoreMigration]) throws {
        // One process at a time, past SQLite's own lock: the copy and the steps go together.
        try FileLock.with(path + ".migrate.lock") {
            let applied = try Self.known(connection, path: path, migrations: migrations)
            let due = migrations.filter { applied[$0.number] == nil }
            guard !due.isEmpty else { return }
            if !applied.isEmpty {
                try whole()
                try backUp(before: due[0].number)
                StoreFault.reach(.migrationBackedUp)
            }
            for step in due { try apply(step) }
        }
    }

    private func apply(_ step: StoreMigration) throws {
        try transaction {
            try connection.script("""
            CREATE TABLE IF NOT EXISTS migrations (number INTEGER PRIMARY KEY NOT NULL, name TEXT NOT NULL, checksum TEXT NOT NULL, at TEXT NOT NULL) STRICT;
            PRAGMA application_id=\(Self.applicationId);
            """)
            try connection.script(step.sql)
            StoreFault.reach(.migrationApplied)
            try connection.run("INSERT INTO migrations (number, name, checksum, at) VALUES (?, ?, ?, ?)",
                               [.int(Int64(step.number)), .text(step.name), .text(step.checksum), .text(EngineRowCodec.stamp(now()))])
            guard try connection.run("PRAGMA foreign_key_check").isEmpty else {
                throw StoreError.invalid("step \(step.number) leaves a row that names nothing")
            }
            StoreFault.reach(.migrationBeforeCommit)
        }
        StoreFault.reach(.migrationCommitted)
    }

    /// The copies made before a migration. Never deleted by `lampd`.
    public static func backups(_ paths: LampDPaths) -> String { paths.stateDirectory + "/backups" }

    private func backUp(before number: Int) throws {
        let folder = Self.backups(paths)
        try LampDPaths.makeDirectory(folder)
        let stamp = EngineRowCodec.stamp(now()).filter { $0 != ":" && $0 != "." }
        let whole = "\(folder)/engine-\(stamp)-before-\(number).db"
        let partial = whole + ".partial"
        if FileManager.default.fileExists(atPath: partial) { try FileManager.default.removeItem(atPath: partial) }
        try connection.backUp(to: partial)
        chmod(partial, 0o600)
        try Self.sync(partial)
        guard rename(partial, whole) == 0 else { throw LampDError.io("could not keep \(whole)") }
        try Self.sync(folder)
    }

    static func sync(_ path: String) throws {
        let fd = openRead(path)
        guard fd >= 0 else { throw LampDError.io("could not open \(path) to sync it") }
        defer { close(fd) }
        guard fsync(fd) == 0 else { throw LampDError.io("could not sync \(path)") }
    }

    private static func openRead(_ path: String) -> Int32 {
        #if canImport(Glibc)
        return Glibc.open(path, O_RDONLY)
        #elseif canImport(Musl)
        return Musl.open(path, O_RDONLY)
        #else
        return Darwin.open(path, O_RDONLY)
        #endif
    }

    // MARK: whole

    /// SQLite's own reading of the whole file, and every reference in it. Run
    /// when the service starts and before a migration; a file that fails it is
    /// not written.
    public func check() throws { try locked { try whole() } }

    private func whole() throws {
        let said: [String]
        do {
            said = try connection.run("PRAGMA integrity_check(5)").compactMap { $0.values.first?.text }
        } catch StoreError.sqlite(_, _, let message) {
            throw StoreError.damaged(message)
        }
        guard said == ["ok"] else { throw StoreError.damaged(said.joined(separator: "; ")) }
        guard try connection.run("PRAGMA foreign_key_check").isEmpty else { throw StoreError.damaged("a row names one that is not there") }
    }

    /// The steps applied, for `doctor`.
    public func appliedSteps() throws -> [Int] {
        try locked {
            guard try !connection.run("SELECT 1 FROM sqlite_schema WHERE name = ?", [.text(Self.baseTable)]).isEmpty else { return [] }
            return try connection.run("SELECT number FROM migrations ORDER BY number").compactMap { $0["number"]?.int }
        }
    }

    // MARK: transactions

    /// Reads what is so at one moment.
    public func read<T>(_ body: (StoreTransaction) throws -> T) throws -> T {
        try locked {
            try connection.script("BEGIN DEFERRED")
            defer { try? connection.script("ROLLBACK") }
            return try body(StoreTransaction(connection, at: now(), paths: paths))
        }
    }

    /// Writes as one, or not at all: what `body` throws undoes everything it did.
    @discardableResult
    public func write<T>(_ body: (StoreTransaction) throws -> T) throws -> T {
        let (out, after) = try locked {
            let tx = StoreTransaction(connection, at: now(), paths: paths)
            let out = try transaction {
                StoreFault.reach(.begun)
                let value = try body(tx)
                StoreFault.reach(.beforeCommit)
                return value
            }
            StoreFault.reach(.committed)
            return (out, tx.after.work)
        }
        for work in after { work() }
        return out
    }

    private func locked<T>(_ body: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private func transaction<T>(_ body: () throws -> T) throws -> T {
        try connection.script("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try connection.script("COMMIT")
            return value
        } catch {
            // SQLite may have rolled it back by itself (a full disk): then there is nothing to undo.
            if connection.inTransaction { try? connection.script("ROLLBACK") }
            throw error
        }
    }
}
