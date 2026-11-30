import Foundation
import LampBoardCore

/// The executor's two JSONL of before the store, read in once and kept up:
/// `tasks.jsonl` and `task-runs.jsonl` stay where they are, written after every
/// commit (the outbox), so that an older `lampd` put back finds them current.
/// What an older `lampd` then appends is read in when this one is back.
extension Store {

    static let imported: [StoreFile] = [.tasks, .taskRuns]

    /// Whether a file holds lines this store has not read. Cheap: two sizes.
    func hasForeignLines() throws -> Bool {
        let known = try read { try $0.query("SELECT file, upTo FROM imports") }
        return Self.imported.contains { file in
            let size = Int(Self.size(file.path(paths)))
            return size != (known.first { $0["file"]?.text == file.rawValue }?["upTo"]?.int ?? 0)
        }
    }

    /// Reads in what the files hold past the point read. The caller holds
    /// `tasks.lock`, so nobody is in the middle of a line: a last line without
    /// its end is a torn one. Read twice, it changes nothing.
    /// - Returns: lines read, lines that cannot be read.
    @discardableResult
    func importLocked() throws -> (lines: Int, skipped: Int) {
        try write { tx in
            var total = (lines: 0, skipped: 0)
            for file in Self.imported {
                let row = try tx.query("SELECT upTo, lines, skipped FROM imports WHERE file = ?", [.text(file.rawValue)]).first
                let path = file.path(paths)
                let size = Int(Self.size(path))
                let upTo = row?["upTo"]?.int ?? 0
                guard size != upTo, let data = FileManager.default.contents(atPath: path) else { continue }
                // Shorter than it was: it was replaced, and is read from its start.
                let start = upTo < data.count ? upTo : 0
                // Lines of this store's own, written and not yet forgotten by the outbox.
                var mine: [String: Int] = [:]
                for posted in try tx.query("SELECT line FROM outbox WHERE file = ?", [.text(file.rawValue)]) { mine[posted["line"]?.text ?? "", default: 0] += 1 }
                var read = 0, skipped = 0
                for bytes in data[data.index(data.startIndex, offsetBy: start)...].split(separator: 0x0A) {
                    let line = String(decoding: bytes, as: UTF8.self)
                    if let n = mine[line], n > 0 { mine[line] = n - 1; continue }
                    if try tx.take(Data(bytes), from: file) { read += 1 } else { skipped += 1 }
                    StoreFault.reach(.importHalf)
                }
                try tx.query("INSERT INTO imports (file, upTo, lines, skipped, at) VALUES (?, ?, ?, ?, ?) ON CONFLICT (file) DO UPDATE SET "
                             + "upTo = excluded.upTo, lines = lines + excluded.lines, skipped = skipped + excluded.skipped, at = excluded.at",
                             [.text(file.rawValue), .int(Int64(data.count)), .int(Int64(read)), .int(Int64(skipped)), .text(EngineRowCodec.stamp(tx.at))])
                total = (total.lines + read, total.skipped + skipped)
            }
            return total
        }
    }

    /// What was read in, for `doctor`.
    public func imports() throws -> [(file: String, lines: Int, skipped: Int)] {
        try read { try $0.query("SELECT file, lines, skipped FROM imports ORDER BY file") }
            .map { ($0["file"]?.text ?? "?", $0["lines"]?.int ?? 0, $0["skipped"]?.int ?? 0) }
    }
}

extension StoreTransaction {

    /// A line of the older files; false when it cannot be read.
    func take(_ line: Data, from file: StoreFile) throws -> Bool {
        switch file {
        case .tasks:
            guard let record = try? TaskLedger.decoder.decode(TaskRecord.self, from: line) else { return false }
            try write(record, by: Self.importer)
        case .taskRuns:
            guard let record = try? TaskLedger.decoder.decode(TaskRunRecord.self, from: line) else { return false }
            try write(record, by: Self.importer)
        case .registro:
            return false
        }
        return true
    }
}
