import Foundation

/// A wake (E-W1): a receipt written before anything runs. What it carried is
/// delivered only when a run that read it ends well.
public enum WakeState: String, EngineState {
    case requested
    /// Waits for what holds it: STOP, a pause, a quota, a budget, the gathering.
    case held
    /// A run has it, not started.
    case queued
    /// The run read it into its prompt.
    case claimed
    /// The run that read it did not end well: it goes to the successor.
    case returned
    case delivered, skipped, coalesced, cancelled

    public static let noun = "wake"

    public enum Event: String, CaseIterable, Sendable {
        case skip, hold, coalesce, queue, claim, deliver
        case giveBack = "give_back"
        case cancel
    }

    public static let moves: [Event: [WakeState: WakeState]] = [
        .skip: [.requested: .skipped, .held: .skipped, .skipped: .skipped],
        .hold: [.requested: .held, .held: .held, .queued: .held, .returned: .held],
        .coalesce: [.requested: .coalesced, .held: .coalesced, .returned: .coalesced, .coalesced: .coalesced],
        // Queued again is the same wake on the successor of a run cancelled before its start.
        .queue: [.requested: .queued, .held: .queued, .returned: .queued, .queued: .queued],
        .claim: [.queued: .claimed, .claimed: .claimed],
        .deliver: [.claimed: .delivered, .delivered: .delivered],
        .giveBack: [.claimed: .returned, .returned: .returned],
        .cancel: .all([.requested, .held, .queued, .returned], to: .cancelled).also([.cancelled: .cancelled]),
    ]

    /// Somebody still has to do something about it.
    public static let open: [WakeState] = [.requested, .held, .queued, .claimed, .returned]
}

extension Engine {

    public enum WakeSource: String, Codable, Sendable, CaseIterable {
        case timer, assignment
        case onDemand = "on_demand"
        case automation
    }

    public struct Wake: EngineRow {
        public static let table = "wakes"
        public static let key = ["id"]
        public static let columns: [String: Column] = [
            "version": .int, "coalescedCount": .int, "payload": .json, "holdUntil": .date,
            "requestedAt": .date, "claimedAt": .date, "endedAt": .date, "updatedAt": .date,
        ]

        public var id: String
        public var project: String
        public var role: String
        public var source: WakeSource
        /// The closed vocabulary is E-W2's (lane 2); text here.
        public var reason: String
        public var item: String?
        /// What it carries: the comments, the answers, the snapshot.
        public var payload: JSON?
        /// `person`, `role`, `lampd`, `adapter`.
        public var actorKind: String
        public var actor: String
        /// Two open or delivered wakes never share one.
        public var idempotencyKey: String?
        public var state: WakeState
        public var version: Int
        public var holdReason: String?
        public var holdUntil: Date?
        public var run: String?
        /// The wake it folded into.
        public var into: String?
        public var coalescedCount: Int
        public var error: String?
        public var requestedAt: Date
        public var claimedAt: Date?
        public var endedAt: Date?
        public var updatedAt: Date

        public init(id: String, project: String, role: String, source: WakeSource, reason: String, item: String? = nil,
                    payload: JSON? = nil, actorKind: String, actor: String, idempotencyKey: String? = nil, at: Date) {
            self.id = id; self.project = project; self.role = role; self.source = source; self.reason = reason
            self.item = item; self.payload = payload; self.actorKind = actorKind; self.actor = actor
            self.idempotencyKey = idempotencyKey
            state = .requested; version = 1; coalescedCount = 0
            requestedAt = at; updatedAt = at
        }
    }

    /// An item's place in the work (no second task object): whose it is, where it
    /// stands, and the one run that has it checked out.
    public struct Work: EngineRow {
        public static let table = "work"
        public static let key = ["item"]
        public static let columns: [String: Column] = ["version": .int, "lockedAt": .date, "createdAt": .date, "updatedAt": .date]

        /// The Registro's item id. Its words, its answers and its history stay there.
        public var item: String
        public var project: String
        public var role: String?
        public var state: WorkState
        /// `critical`, `high`, `medium`, `low`.
        public var priority: String
        /// The run that holds it: one at a time, taken and left by compare-and-set.
        public var run: String?
        public var lockedAt: Date?
        public var version: Int
        public var createdAt: Date
        public var updatedAt: Date

        public init(item: String, project: String, role: String? = nil, state: WorkState = .todo, priority: String = "medium", at: Date) {
            self.item = item; self.project = project; self.role = role; self.state = state; self.priority = priority
            version = 1; createdAt = at; updatedAt = at
        }
    }
}

/// Where an assigned item stands. Paperclip lets any status follow any other;
/// here the events are named, so that «who may say done» has a place to be refused.
public enum WorkState: String, EngineState {
    case backlog, todo
    case inProgress = "in_progress"
    case inReview = "in_review"
    case blocked, done, cancelled

    public static let noun = "piece of work"

    public enum Event: String, CaseIterable, Sendable {
        case plan, checkout, release, review, block, finish, cancel, reopen
    }

    public static let moves: [Event: [WorkState: WorkState]] = [
        .plan: [.backlog: .todo, .todo: .todo],
        .checkout: [.backlog: .inProgress, .todo: .inProgress, .blocked: .inProgress, .inReview: .inProgress, .inProgress: .inProgress],
        // Out of review back to its role too: the person's yes to what it asked (A-I26).
        .release: [.inProgress: .todo, .inReview: .todo, .todo: .todo],
        .review: [.inProgress: .inReview, .inReview: .inReview],
        .block: [.todo: .blocked, .inProgress: .blocked, .inReview: .blocked, .blocked: .blocked],
        .finish: [.todo: .done, .inProgress: .done, .inReview: .done, .blocked: .done, .done: .done],
        .cancel: [.backlog: .cancelled, .todo: .cancelled, .inProgress: .cancelled, .inReview: .cancelled, .blocked: .cancelled, .cancelled: .cancelled],
        .reopen: [.done: .todo, .cancelled: .todo],
    ]
}
