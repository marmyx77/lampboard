import Foundation

/// One try of an execution (E-Q1). Every change is a compare-and-set from the
/// state its writer saw, with an event of a monotone `seq` in the same
/// transaction; the one that lost is written down.
public enum RunState: String, EngineState {
    /// Admitted, waiting for a slot; holds its wakes.
    case queued
    /// Waits for `notBefore`, in its lane.
    case scheduled
    /// Its row is written; `systemd-run` not asked yet.
    case launching
    /// systemd took the unit.
    case launched
    /// No answer in time: the unit may exist.
    case launchUnsure = "launch_unsure"
    /// The unit's exec claimed it.
    case running
    /// A Stop is written; the kill is in progress.
    case stopping
    /// The process is gone; the result is being read.
    case settling
    case succeeded, failed
    case timedOut = "timed_out"
    case cancelled, interrupted
    /// Cannot be proven dead or finished.
    case unknown

    public static let noun = "run"

    public enum Event: String, CaseIterable, Sendable {
        /// Its time came, or the person said now.
        case due
        case dispatch
        case accepted
        case unanswered
        /// `systemd-run` said no: nothing ran.
        case launchRefused = "launch_refused"
        /// The unit's exec takes it.
        case claim
        case stop
        /// The process group is empty.
        case exited
        case succeed, fail
        case timeOut = "time_out"
        case cancel
        /// The machine is shutting down.
        case interrupt
        /// The unit is inactive, or the boot id changed, and there is no result.
        case provenDead = "proven_dead"
        /// No proof either way.
        case unsure
        /// The person says it was not working, or proof came that it never ran.
        case requeue
    }

    static let waiting: [RunState] = [.queued, .scheduled]
    static let starting: [RunState] = [.launching, .launched, .launchUnsure]
    /// A process may be alive.
    public static let live: [RunState] = [.launching, .launched, .launchUnsure, .running, .stopping, .settling]
    public static let ended: [RunState] = [.succeeded, .failed, .timedOut, .cancelled, .interrupted]

    public var isLive: Bool { Self.live.contains(self) }
    public var isEnded: Bool { Self.ended.contains(self) }

    public static let moves: [Event: [RunState: RunState]] = [
        .due: [.scheduled: .queued],
        .dispatch: [.queued: .launching],
        .accepted: [.launching: .launched, .launched: .launched],
        .unanswered: [.launching: .launchUnsure],
        .launchRefused: [.launching: .failed],
        .claim: .all(starting, to: .running),
        // A Stop of one that never started ends it; a second Stop changes nothing.
        .stop: .all(waiting, to: .cancelled).also(.all(starting + [.running, .stopping], to: .stopping)),
        .exited: [.running: .settling, .stopping: .settling, .settling: .settling],
        .succeed: [.settling: .succeeded, .unknown: .succeeded],
        .fail: [.settling: .failed, .unknown: .failed],
        .timeOut: [.settling: .timedOut, .unknown: .timedOut],
        .cancel: .all(waiting + [.settling, .unknown], to: .cancelled).also([.cancelled: .cancelled]),
        .interrupt: .all(starting + [.running, .settling, .unknown], to: .interrupted),
        .provenDead: .all(starting + [.running, .settling], to: .failed).also([.stopping: .cancelled]),
        .unsure: .all(live, to: .unknown).also([.unknown: .unknown]),
        .requeue: [.unknown: .queued],
    ]
}

extension Engine {

    /// The executor's task: an item, or a spec of the person's, being carried out.
    public struct Execution: EngineRow {
        public static let table = "executions"
        public static let key = ["id"]
        public static let columns: [String: Column] = ["spec": .json, "waitingOn": .json, "createdAt": .date, "updatedAt": .date, "version": .int]

        public var id: String
        /// The Registro item it carries out; nil for a spec alone, and for the rows from before the store.
        public var item: String?
        public var project: String?
        public var role: String?
        /// `person` or `auto`.
        public var origin: String
        /// `ready`, `deferred`, `suspended`, `done`, `failed`, `unknown`, `dropped` (the person's «Drop it»).
        public var status: String
        public var reason: String?
        public var waitingOn: [String]
        public var spec: TaskSpec
        public var rotatedFrom: String?
        public var instructionsAtStart: String?
        public var version: Int
        public var createdAt: Date
        public var updatedAt: Date

        public init(id: String, item: String? = nil, project: String? = nil, role: String? = nil, origin: String, status: String,
                    reason: String? = nil, waitingOn: [String] = [], spec: TaskSpec, rotatedFrom: String? = nil,
                    instructionsAtStart: String? = nil, version: Int = 1, createdAt: Date, updatedAt: Date) {
            self.id = id; self.item = item; self.project = project; self.role = role
            self.origin = origin; self.status = status; self.reason = reason; self.waitingOn = waitingOn
            self.spec = spec; self.rotatedFrom = rotatedFrom; self.instructionsAtStart = instructionsAtStart
            self.version = version; self.createdAt = createdAt; self.updatedAt = updatedAt
        }
    }

    /// Which kind of start a scheduled run waits for (E-T1…T18): each lane has
    /// its own budget.
    public enum RetryLane: String, Codable, Sendable, CaseIterable {
        case transient, quota
        case maxTurns = "max_turns"
        case restart, preparation
        case workspaceBusy = "workspace_busy"
        case monitor
        /// The machine's disk could not hold what a run needs (E-T18): a wait of its own, no failure.
        case storage

        /// A lane a later lampd wrote is read as one that counts nothing, never as a failure.
        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = RetryLane(rawValue: raw) ?? .monitor
        }
    }

    public struct Run: EngineRow {
        public static let table = "runs"
        public static let key = ["id"]
        public static let columns: [String: Column] = [
            "n": .int, "version": .int, "attempt": .int, "pid": .int, "pgid": .int, "workStarted": .bool,
            "failure": .json, "tokens": .json, "items": .json, "costUsd": .real,
            "notBefore": .date, "stopRequestedAt": .date, "createdAt": .date, "queuedAt": .date, "launchedAt": .date,
            "startedAt": .date, "lastOutputAt": .date, "endedAt": .date, "updatedAt": .date,
        ]

        public static func id(_ execution: String, _ n: Int) -> String { "\(execution)#\(n)" }

        /// `<execution>#<n>`.
        public var id: String
        public var execution: String
        public var n: Int
        public var project: String?
        public var role: String?
        public var state: RunState
        public var version: Int
        public var lane: RetryLane?
        /// Which try of its lane's chain this is, from 1.
        public var attempt: Int
        public var notBefore: Date?
        /// The run this one follows: a retry, a continuation.
        public var predecessor: String?
        public var unit: String
        public var account: String
        /// systemd's InvocationID.
        public var invocation: String?
        public var pid: Int?
        public var pgid: Int?
        /// The process's start, in the kernel's words: a pid alone is not an identity.
        public var processStart: String?
        public var bootId: String?
        /// The provider was reached. False is proof it was not; nil is no proof.
        public var workStarted: Bool?
        public var stopRequestedAt: Date?
        /// Who asked, and through what.
        public var stopBy: String?
        public var stopSource: String?
        public var stopReason: String?
        public var errorCode: String?
        public var errorFamily: String?
        public var cause: String?
        public var liveness: String?
        public var outcome: TaskOutcome?
        public var failure: TaskFailure?
        /// The session it resumed; the one it ended in.
        public var sessionBefore: String?
        public var session: String?
        /// What was decided of the session for the next run (E-S5).
        public var sessionDecision: String?
        public var tokens: TaskTokens?
        public var costUsd: Double?
        public var items: [String]
        public var detail: String?
        public var createdAt: Date
        public var queuedAt: Date?
        public var launchedAt: Date?
        public var startedAt: Date?
        public var lastOutputAt: Date?
        public var endedAt: Date?
        public var updatedAt: Date

        public init(execution: String, n: Int, project: String? = nil, role: String? = nil, state: RunState, lane: RetryLane? = nil,
                    attempt: Int = 1, notBefore: Date? = nil, predecessor: String? = nil, unit: String, account: String, at: Date) {
            id = Self.id(execution, n)
            self.execution = execution; self.n = n; self.project = project; self.role = role
            self.state = state; version = 1; self.lane = lane; self.attempt = attempt; self.notBefore = notBefore
            self.predecessor = predecessor; self.unit = unit; self.account = account
            items = []
            createdAt = at; updatedAt = at
        }
    }

    /// What happened to a run, in order: `seq` starts at 1 and has no gap.
    public struct RunEvent: EngineRow {
        public static let table = "runEvents"
        public static let key = ["run", "seq"]
        public static let columns: [String: Column] = ["seq": .int, "at": .date, "payload": .json]

        /// The events the contract names. A lane adds its own beside them, prefixed with its name.
        public enum Kind: String, CaseIterable, Sendable {
            /// Payload: `from`, `to`, `event`.
            case state = "run.state"
            case stopAsked = "run.stop_asked"
            /// Payload: `invocation`, `pid`, `bootId`.
            case invocation = "run.invocation"
            case usage = "run.usage"
            case log = "run.log"
            /// Payload: `wanted`, `expected`, `found`.
            case lost = "run.cas_lost"
        }

        public var run: String
        public var seq: Int
        public var at: Date
        public var kind: String
        /// The same event from its source is one event.
        public var sourceEvent: String?
        public var by: String
        public var payload: JSON?

        public init(run: String, seq: Int, at: Date, kind: String, sourceEvent: String? = nil, by: String, payload: JSON? = nil) {
            self.run = run; self.seq = seq; self.at = at; self.kind = kind
            self.sourceEvent = sourceEvent; self.by = by; self.payload = payload
        }
    }

    /// A run's log (E-E19): the NDJSON file is the log, the row is its index.
    public struct RunLog: EngineRow {
        public static let table = "runLogs"
        public static let key = ["run", "attempt"]
        public static let columns: [String: Column] = ["attempt": .int, "bytes": .int, "records": .int, "startedAt": .date, "finalizedAt": .date]

        public var run: String
        /// A run that kept its identity across a restart has a log per attempt.
        public var attempt: Int
        /// Relative to the state folder: `task-logs/<execution>-<n>.ndjson`.
        public var path: String
        public var bytes: Int
        public var records: Int
        /// Of the file, once finalized; nil while it grows.
        public var sha256: String?
        public var startedAt: Date
        public var finalizedAt: Date?

        public init(run: String, attempt: Int = 1, path: String, bytes: Int = 0, records: Int = 0, sha256: String? = nil,
                    startedAt: Date, finalizedAt: Date? = nil) {
            self.run = run; self.attempt = attempt; self.path = path; self.bytes = bytes; self.records = records
            self.sha256 = sha256; self.startedAt = startedAt; self.finalizedAt = finalizedAt
        }
    }

    /// The session a role takes up for a piece of work (E-S5). One per scope.
    public struct Session: EngineRow {
        public static let table = "sessions"
        public static let key = ["scope"]
        public static let columns: [String: Column] = ["version": .int, "updatedAt": .date, "params": .json]

        /// `<project>/<role>`, or `<project>/<role>#<item>` for a session of one item's own.
        public var scope: String
        public var adapter: String
        public var session: String?
        public var params: JSON?
        /// The run that left it so.
        public var run: String?
        public var error: String?
        public var version: Int
        public var updatedAt: Date

        public init(scope: String, adapter: String, session: String?, params: JSON? = nil, run: String? = nil, error: String? = nil,
                    version: Int = 1, updatedAt: Date) {
            self.scope = scope; self.adapter = adapter; self.session = session; self.params = params
            self.run = run; self.error = error; self.version = version; self.updatedAt = updatedAt
        }
    }
}
