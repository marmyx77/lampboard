import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The executor's tasks and runs, as it reads and writes them today: rows of the
/// engine's store (`executions`, `runs`), with a lock of their own around each
/// change. The two files of before, `tasks.jsonl` and `task-runs.jsonl`, are
/// read in once and then written after every commit, in their own shape: an
/// older `lampd` put back reads them and goes on (docs/11, "Going back").
public struct TaskLedger {

    public let tasksPath: String
    public let runsPath: String
    public let lockPath: String
    let paths: LampDPaths

    public init(paths: LampDPaths) {
        self.paths = paths
        tasksPath = StoreFile.tasks.path(paths)
        runsPath = StoreFile.taskRuns.path(paths)
        lockPath = StoreFile.tasks.lockPath(paths)
    }

    /// Every task as its latest line says, and every run as its latest line says.
    public struct Snapshot: Sendable {
        public var tasks: [String: TaskRecord] = [:]
        public var taskOrder: [String] = []
        /// By task, oldest run first.
        public var runs: [String: [TaskRunRecord]] = [:]

        public func lastRun(_ task: String) -> TaskRunRecord? { runs[task]?.last }

        /// The tasks, in the order they were first written.
        public var all: [TaskRecord] { taskOrder.compactMap { tasks[$0] } }
    }

    /// What is known now. A store that cannot be opened — damaged, or written by
    /// a newer `lampd` — is read from the files it keeps current: enough to
    /// show. A change still goes to the store alone, and is refused (`update`).
    public func snapshot() -> Snapshot {
        guard Store.exists(paths) else { return files() }
        do {
            let store = try Store.open(paths)
            if try store.hasForeignLines() {
                try FileLock.with(lockPath) { _ = try store.importLocked() }
            }
            return try store.read { try $0.tasks() }
        } catch {
            return files()
        }
    }

    /// The files as they are, with no store.
    func files() -> Snapshot {
        var s = Snapshot()
        for record: TaskRecord in Self.lines(tasksPath) {
            if s.tasks[record.id] == nil { s.taskOrder.append(record.id) }
            s.tasks[record.id] = record
        }
        for run: TaskRunRecord in Self.lines(runsPath) {
            var list = s.runs[run.task] ?? []
            if let i = list.firstIndex(where: { $0.run == run.run }) { list[i] = run } else { list.append(run) }
            s.runs[run.task] = list.sorted { $0.run < $1.run }
        }
        return s
    }

    /// Reads, decides and writes under the lock, in one transaction of the
    /// store: what `body` returns is written before the lock is let go.
    public func update<T>(_ body: (Snapshot) throws -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: T)) throws -> T {
        try transact { _, snapshot in try body(snapshot) }
    }

    /// The same, with the transaction: what else is decided with it is one with it.
    func transact<T>(_ body: (StoreTransaction, Snapshot) throws -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: T)) throws -> T {
        try LampDPaths.makeDirectory(paths.stateDirectory)
        return try FileLock.with(lockPath) {
            let store = try Store.open(paths)
            if try store.hasForeignLines() { try store.importLocked() }
            let value = try store.write { tx -> T in
                let (tasks, runs, value) = try body(tx, tx.tasks())
                for task in tasks {
                    try tx.write(task)
                    try tx.post(String(decoding: try Self.encoder.encode(task), as: UTF8.self), to: .tasks)
                }
                for run in runs {
                    try tx.write(run, by: "executor")
                    try tx.post(String(decoding: try Self.encoder.encode(run), as: UTF8.self), to: .taskRuns)
                }
                return value
            }
            // Committed: the older files follow. One that cannot be written
            // (a full disk) waits in the outbox, and undoes nothing.
            for file in Store.imported { _ = try? store.flushLocked(file) }
            return value
        }
    }

    public func write(tasks: [TaskRecord] = [], runs: [TaskRunRecord] = []) throws {
        try update { _ in (tasks, runs, ()) }
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static func lines<T: Decodable>(_ path: String) -> [T] {
        guard let data = FileManager.default.contents(atPath: path) else { return [] }
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(T.self, from: Data($0)) }
    }
}

/// `write(2)`, named apart from the ledger's own `write`.
@inline(__always)
func posixWrite(_ fd: Int32, _ buffer: UnsafeRawPointer, _ count: Int) -> Int {
    write(fd, buffer, count)
}
