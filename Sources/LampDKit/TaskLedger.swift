import Foundation
import LampBoardCore
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// One task the executor knows (§10, the `tasks` table): its spec, who started
/// it, the team it wakes for, and where it stands. The latest line for an id wins.
public struct TaskRecord: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        /// Written, a run on its way.
        case ready
        /// It waits on the person: no process is alive (`defer`); `task resume` starts it again.
        case deferred
        /// Held by a cap, or a quota: `task resume` starts it again.
        case suspended
        case done
        case failed
        /// Its start or its run was cut short: it may have run, it may not. Never started again by itself.
        case unknown
    }

    public enum Origin: String, Codable, Sendable {
        /// The person started it.
        case person
        /// A rule did: a director's wake, a timer. Counted against the cumulative cap.
        case auto
    }

    public struct TeamRef: Codable, Equatable, Sendable {
        public var project: String
        public var role: String
        public init(project: String, role: String) {
            self.project = project
            self.role = role
        }
    }

    public var id: String
    public var spec: TaskSpec
    public var origin: Origin
    public var team: TeamRef?
    public var status: Status
    public var reason: String?
    /// The items it waits on, when deferred.
    public var waitingOn: [String]
    /// A rotation: the session it left, relinked to the new one when the run ends.
    public var rotatedFrom: String?
    /// A fingerprint of CLAUDE.md and AGENTS.md when its session started (`SessionRotation`).
    public var instructionsAtStart: String?
    public var at: Date

    public init(id: String, spec: TaskSpec, origin: Origin, team: TeamRef? = nil, status: Status, reason: String? = nil,
                waitingOn: [String] = [], rotatedFrom: String? = nil, instructionsAtStart: String? = nil, at: Date) {
        self.id = id
        self.spec = spec
        self.origin = origin
        self.team = team
        self.status = status
        self.reason = reason
        self.waitingOn = waitingOn
        self.rotatedFrom = rotatedFrom
        self.instructionsAtStart = instructionsAtStart
        self.at = at
    }
}

/// One run of a task (§10, the `task_runs` table). Its row is written before
/// `systemd-run` is called, and each phase after it is a new line.
public struct TaskRunRecord: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable {
        /// Written before the launch: if nothing follows, the launch never said how it went.
        case launching
        case launched
        case started
        case finished
        case launchFailed = "launch_failed"
        /// `systemd-run` did not answer in time: the run may exist. Never launched again by itself.
        case launchTimedOut = "launch_timed_out"
        /// Never said it ended, long past its deadline.
        case lost

        public var isLive: Bool { self == .launching || self == .launched || self == .started }
    }

    public var task: String
    public var run: Int
    public var unit: String
    public var phase: Phase
    public var at: Date
    public var account: String
    public var outcome: TaskOutcome?
    public var failure: TaskFailure?
    public var session: String?
    public var tokens: TaskTokens?
    public var costUsd: Double?
    public var items: [String]
    public var detail: String?

    public init(task: String, run: Int, unit: String, phase: Phase, at: Date, account: String,
                outcome: TaskOutcome? = nil, failure: TaskFailure? = nil, session: String? = nil, tokens: TaskTokens? = nil,
                costUsd: Double? = nil, items: [String] = [], detail: String? = nil) {
        self.task = task
        self.run = run
        self.unit = unit
        self.phase = phase
        self.at = at
        self.account = account
        self.outcome = outcome
        self.failure = failure
        self.session = session
        self.tokens = tokens
        self.costUsd = costUsd
        self.items = items
        self.detail = detail
    }

    /// The spending a cap counts: the dollars said, the tokens counted.
    public var spend: ExecutorCaps.Spend? {
        guard phase == .finished else { return nil }
        return ExecutorCaps.Spend(at: at, usd: costUsd ?? 0, tokens: tokens?.total ?? 0)
    }
}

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
