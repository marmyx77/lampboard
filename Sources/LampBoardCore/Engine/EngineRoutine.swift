import Foundation

/// A routine (T-R01). One with no assignee is a draft whatever its state: it
/// never fires.
public enum RoutineState: String, EngineState {
    case active, paused, archived

    public static let noun = "routine"

    public enum Event: String, CaseIterable, Sendable { case pause, resume, archive, restore }

    public static let moves: [Event: [RoutineState: RoutineState]] = [
        .pause: [.active: .paused, .paused: .paused],
        .resume: [.paused: .active, .active: .active],
        .archive: [.active: .archived, .paused: .archived, .archived: .archived],
        // Back, and never firing by itself.
        .restore: [.archived: .paused],
    ]
}

/// One firing of a routine.
public enum RoutineRunState: String, EngineState {
    case received, coalesced, skipped
    /// Its item exists (their `issue_created`).
    case itemCreated = "item_created"
    case completed, failed

    public static let noun = "routine's run"

    public enum Event: String, CaseIterable, Sendable {
        case coalesce, skip
        case create
        case complete, fail
    }

    public static let moves: [Event: [RoutineRunState: RoutineRunState]] = [
        .coalesce: [.received: .coalesced, .coalesced: .coalesced],
        .skip: [.received: .skipped, .skipped: .skipped],
        .create: [.received: .itemCreated, .itemCreated: .itemCreated],
        .complete: [.received: .completed, .itemCreated: .completed, .completed: .completed],
        .fail: [.received: .failed, .itemCreated: .failed, .failed: .failed],
    ]
}

extension Engine {

    public struct Routine: EngineRow {
        public static let table = "routines"
        public static let key = ["id"]
        public static let columns: [String: Column] = [
            "version": .int, "revision": .int, "variables": .json, "lastTriggeredAt": .date, "lastEnqueuedAt": .date,
            "createdAt": .date, "updatedAt": .date,
        ]

        public enum Concurrency: String, Codable, Sendable, CaseIterable {
            case coalesceIfActive = "coalesce_if_active", alwaysEnqueue = "always_enqueue", skipIfActive = "skip_if_active"
        }

        public enum CatchUp: String, Codable, Sendable, CaseIterable {
            case skipMissed = "skip_missed", enqueueMissedWithCap = "enqueue_missed_with_cap"
        }

        public enum ActivityGate: String, Codable, Sendable, CaseIterable {
            case always, requireExternalActivity = "require_external_activity"
        }

        public var id: String
        public var project: String
        public var title: String
        public var description: String?
        /// The role it goes to; nil is a draft.
        public var role: String?
        public var goal: String?
        public var parent: String?
        public var priority: String
        public var state: RoutineState
        public var concurrency: Concurrency
        public var catchUp: CatchUp
        public var activityGate: ActivityGate
        public var variables: JSON?
        public var revision: Int
        public var lastTriggeredAt: Date?
        public var lastEnqueuedAt: Date?
        public var createdBy: String
        public var version: Int
        public var createdAt: Date
        public var updatedAt: Date

        public init(id: String, project: String, title: String, role: String? = nil, state: RoutineState = .active,
                    createdBy: String, at: Date) {
            self.id = id; self.project = project; self.title = title; self.role = role; priority = "medium"; self.state = state
            concurrency = .coalesceIfActive; catchUp = .skipMissed; activityGate = .always
            revision = 1; self.createdBy = createdBy; version = 1; createdAt = at; updatedAt = at
        }

        /// Without a role it never fires.
        public var isDraft: Bool { role == nil }
    }

    /// When a routine fires. A tick is claimed by compare-and-set on `nextAt`.
    public struct RoutineTrigger: EngineRow {
        public static let table = "routineTriggers"
        public static let key = ["id"]
        public static let columns: [String: Column] = [
            "version": .int, "enabled": .bool, "nextAt": .date, "lastFiredAt": .date, "createdAt": .date, "updatedAt": .date,
        ]

        public enum Kind: String, Codable, Sendable, CaseIterable { case schedule, manual, api, webhook }

        public var id: String
        public var routine: String
        public var kind: Kind
        public var label: String?
        public var enabled: Bool
        public var cron: String?
        public var timezone: String?
        public var nextAt: Date?
        public var lastFiredAt: Date?
        public var lastResult: String?
        public var version: Int
        public var createdAt: Date
        public var updatedAt: Date

        public init(id: String, routine: String, kind: Kind, cron: String? = nil, timezone: String? = nil, nextAt: Date? = nil, at: Date) {
            self.id = id; self.routine = routine; self.kind = kind; enabled = true
            self.cron = cron; self.timezone = timezone; self.nextAt = nextAt
            version = 1; createdAt = at; updatedAt = at
        }
    }

    public struct RoutineRun: EngineRow {
        public static let table = "routineRuns"
        public static let key = ["id"]
        public static let columns: [String: Column] = [
            "version": .int, "payload": .json, "dueAt": .date, "createdAt": .date, "endedAt": .date, "updatedAt": .date,
        ]

        public var id: String
        public var routine: String
        public var trigger: String?
        public var state: RoutineRunState
        /// The tick it answers; with the trigger, one run.
        public var dueAt: Date?
        public var payload: JSON?
        public var idempotencyKey: String?
        /// The item it made.
        public var item: String?
        /// The run it folded into.
        public var into: String?
        public var error: String?
        public var version: Int
        public var createdAt: Date
        public var endedAt: Date?
        public var updatedAt: Date

        public init(id: String, routine: String, trigger: String? = nil, dueAt: Date? = nil, idempotencyKey: String? = nil, at: Date) {
            self.id = id; self.routine = routine; self.trigger = trigger; state = .received; self.dueAt = dueAt
            self.idempotencyKey = idempotencyKey; version = 1; createdAt = at; updatedAt = at
        }
    }
}
