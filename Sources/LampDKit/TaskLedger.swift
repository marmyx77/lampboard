import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The executor's tasks and runs as an older `lampd` says them: what is shown of
/// them, and the two files of before. `tasks.jsonl` and `task-runs.jsonl` are
/// read in once and then written after every commit, in their own shape: an
/// older `lampd` put back reads them and goes on (docs/11, "Going back"). A
/// run's state is never written from here: it is moved (`TaskExecutor`).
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

    /// One transaction of the engine's: the files of before read in first, under
    /// their own lock, and their lines written after it is committed. What was
    /// posted for the Registro is written once the lock is let go. A file that
    /// cannot be written (a full disk) waits in the outbox, and undoes nothing.
    func transact<T>(now: Date, _ body: (StoreTransaction) throws -> T) throws -> T {
        try LampDPaths.makeDirectory(paths.stateDirectory)
        let (store, value) = try FileLock.with(lockPath) { () -> (Store, T) in
            let store = try Store.open(paths, now: { now })
            if try store.hasForeignLines() { try store.importLocked() }
            let value = try store.write(body)
            for file in Store.imported { _ = try? store.flushLocked(file) }
            return (store, value)
        }
        _ = try? store.flush([.registro])
        return value
    }

    /// Rows put there as they are, for a check to start from: no state is moved
    /// by it, and nothing outside the checks calls it.
    package func write(tasks: [TaskRecord] = [], runs: [TaskRunRecord] = [], now: Date = Date()) throws {
        try transact(now: now) { tx in
            for task in tasks {
                try tx.write(task)
                try tx.post(String(decoding: try Self.encoder.encode(task), as: UTF8.self), to: .tasks)
            }
            for run in runs {
                try tx.write(run, by: "executor")
                try tx.post(String(decoding: try Self.encoder.encode(run), as: UTF8.self), to: .taskRuns)
            }
        }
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
