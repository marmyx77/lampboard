import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// A file of lines a write of the engine's also speaks to: the Registro, and
/// the two JSONL of before the store, which an older `lampd` still reads.
public enum StoreFile: String, CaseIterable, Sendable {
    case registro = "registro.jsonl"
    case tasks = "tasks.jsonl"
    case taskRuns = "task-runs.jsonl"

    public func path(_ paths: LampDPaths) -> String { paths.stateDirectory + "/" + rawValue }

    /// The lock every writer of that file takes, older ones included.
    public func lockPath(_ paths: LampDPaths) -> String {
        switch self {
        case .registro: return path(paths) + ".lock"
        case .tasks, .taskRuns: return paths.stateDirectory + "/tasks.lock"
        }
    }
}

extension StoreTransaction {

    /// A line for a file, in this transaction: it is written there after the
    /// commit, once, whatever is killed in between.
    func post(_ line: String, to file: StoreFile) throws {
        guard !line.contains("\n") else { throw StoreError.invalid("a line for \(file.rawValue) is one line") }
        try connection.run("INSERT INTO outbox (file, line, afterByte, createdAt) VALUES (?, ?, ?, ?)",
                           [.text(file.rawValue), .text(line), .int(Store.size(file.path(paths))), .text(EngineRowCodec.stamp(at))])
    }

    /// An event of the Registro's, posted as the Registro writes it.
    public func post(_ event: RegistroEvent) throws {
        let data = try RegistroStore.encoder.encode(RegistroStore.Line(v: Registro.version, event: event))
        try post(String(decoding: data, as: UTF8.self), to: .registro)
    }
}

extension Store {

    static func size(_ path: String) -> Int64 {
        var info = stat()
        return stat(path, &info) == 0 ? Int64(info.st_size) : 0
    }

    /// Lines waiting to be written to their file.
    public func waiting(_ file: StoreFile? = nil) throws -> Int {
        try read { try $0.query("SELECT count(*) AS n FROM outbox" + (file == nil ? "" : " WHERE file = ?"), file.map { [.text($0.rawValue)] } ?? []) }
            .first?["n"]?.int ?? 0
    }

    /// Writes the waiting lines to their files. A line already there — written
    /// and the process killed before it was forgotten — is not written again:
    /// the same bytes past the point the file had when it was posted.
    /// - Returns: the lines it wrote.
    @discardableResult
    public func flush(_ files: [StoreFile] = StoreFile.allCases) throws -> Int {
        var wrote = 0
        for file in files where try waiting(file) > 0 {
            wrote += try FileLock.with(file.lockPath(paths)) { try flushLocked(file) }
        }
        return wrote
    }

    /// The same, for a caller that holds the file's lock.
    func flushLocked(_ file: StoreFile) throws -> Int {
        // What an older `lampd` wrote meanwhile is read first, so that what is
        // read and what is written never trade places.
        if Self.imported.contains(file), try hasForeignLines() { try importLocked() }
        let rows = try read { try $0.query("SELECT id, line, afterByte FROM outbox WHERE file = ? ORDER BY id", [.text(file.rawValue)]) }
        guard !rows.isEmpty else { return 0 }
        let path = file.path(paths)
        let from = rows.compactMap { $0["afterByte"]?.int }.min() ?? 0
        var there = Self.lines(path, from: from)
        var missing = Data()
        var count = 0
        for row in rows {
            guard let line = row["line"]?.text else { continue }
            // Counted: the same line posted twice is there twice.
            if let n = there[line], n > 0 { there[line] = n - 1; continue }
            missing.append(Data(line.utf8))
            missing.append(0x0A)
            count += 1
        }
        StoreFault.reach(.outboxBeforeAppend)
        if !missing.isEmpty { try Self.append(missing, to: path) }
        StoreFault.reach(.outboxAppended)
        let after = Self.size(path)
        try write { tx in
            for row in rows { if let id = row["id"] { try tx.query("DELETE FROM outbox WHERE id = ?", [id]) } }
            // What this store wrote is not an import of somebody else's.
            if Self.imported.contains(file) {
                try tx.query("INSERT INTO imports (file, upTo, lines, skipped, at) VALUES (?, ?, 0, 0, ?) ON CONFLICT (file) DO UPDATE SET upTo = excluded.upTo",
                             [.text(file.rawValue), .int(after), .text(EngineRowCodec.stamp(tx.at))])
            }
        }
        StoreFault.reach(.outboxForgotten)
        return count
    }

    /// Whole lines of a file past a byte, each with how many times it is there.
    private static func lines(_ path: String, from: Int) -> [String: Int] {
        guard let data = FileManager.default.contents(atPath: path) else { return [:] }
        // A byte inside a line, or past a file that was replaced: from the start.
        let start = from <= data.count ? from : 0
        var out: [String: Int] = [:]
        for line in data[data.index(data.startIndex, offsetBy: start)...].split(separator: 0x0A) { out[String(decoding: line, as: UTF8.self), default: 0] += 1 }
        return out
    }

    /// Appended on a line of its own and synced: what a killed writer left
    /// half-written stays a line nobody can read.
    static func append(_ data: Data, to path: String) throws {
        #if canImport(Glibc)
        let fd = Glibc.open(path, O_RDWR | O_APPEND | O_CREAT, 0o600)
        #elseif canImport(Musl)
        let fd = Musl.open(path, O_RDWR | O_APPEND | O_CREAT, 0o600)
        #else
        let fd = Darwin.open(path, O_RDWR | O_APPEND | O_CREAT, 0o600)
        #endif
        guard fd >= 0 else { throw LampDError.io("could not open \(path)") }
        defer { close(fd) }
        var data = data
        let size = lseek(fd, 0, SEEK_END)
        if size > 0 {
            var last: UInt8 = 0
            if pread(fd, &last, 1, size - 1) == 1, last != 0x0A { data.insert(0x0A, at: data.startIndex) }
        }
        if StoreFault.at != nil {
            // A check may stop the process in the middle of a line.
            let half = data.prefix(data.count / 2)
            _ = half.withUnsafeBytes { posixWrite(fd, $0.baseAddress!, $0.count) }
            StoreFault.reach(.outboxHalfLine)
            data = Data(data.dropFirst(half.count))
        }
        let written = data.withUnsafeBytes { buffer -> Int in
            var offset = 0
            while offset < buffer.count {
                let n = posixWrite(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if n < 0 { if errno == EINTR { continue }; return -1 }
                offset += n
            }
            return offset
        }
        guard written == data.count else { throw LampDError.io("could not write \(path)") }
        guard fsync(fd) == 0 else { throw LampDError.io("could not sync \(path)") }
    }
}
