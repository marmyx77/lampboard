import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The executor's two files under the state directory, `tasks.jsonl` and
/// `task-runs.jsonl`: JSON lines, appended under one lock and synced, never
/// rewritten — the same discipline as the Registro's.
public struct TaskLedger {

    public let tasksPath: String
    public let runsPath: String
    public let lockPath: String

    public init(paths: LampDPaths) {
        tasksPath = paths.stateDirectory + "/tasks.jsonl"
        runsPath = paths.stateDirectory + "/task-runs.jsonl"
        lockPath = paths.stateDirectory + "/tasks.lock"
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

    public func snapshot() -> Snapshot {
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

    /// Reads, decides and writes under the lock: what `body` returns is written
    /// before the lock is let go.
    public func update<T>(_ body: (Snapshot) throws -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: T)) throws -> T {
        try LampDPaths.makeDirectory((tasksPath as NSString).deletingLastPathComponent)
        return try FileLock.with(lockPath) {
            let (tasks, runs, value) = try body(snapshot())
            try Self.append(tasks, to: tasksPath)
            try Self.append(runs, to: runsPath)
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

    static func append<T: Encodable>(_ records: [T], to path: String) throws {
        guard !records.isEmpty else { return }
        var data = Data()
        for record in records {
            data.append(try encoder.encode(record))
            data.append(0x0A)
        }
        let fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
        guard fd >= 0 else { throw LampDError.io("could not open \(path)") }
        defer { close(fd) }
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

/// `write(2)`, named apart from the ledger's own `write`.
@inline(__always)
func posixWrite(_ fd: Int32, _ buffer: UnsafeRawPointer, _ count: Int) -> Int {
    write(fd, buffer, count)
}
