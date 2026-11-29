import Foundation

/// The trip of an answer to the agent that asked (A-I24): a row written with
/// the answer, claimed under a lease, fenced by its generation.
public enum DeliveryState: String, EngineState {
    case pending
    /// Claimed: one worker has it until its lease ends.
    case delivering
    /// The agent took it up.
    case delivered
    /// A wake carries it; not delivered until a run that read it ends well.
    case fallbackQueued = "fallback_queued"
    case failed

    public static let noun = "delivery"

    public enum Event: String, CaseIterable, Sendable {
        case claim
        /// Picked up, by proof: the transcript, the run that read it.
        case deliver
        /// Handed to a wake.
        case fallBack = "fall_back"
        /// Given back: an error, or the world not ready (which spends no budget).
        case release
        /// The lease passed with no word.
        case expireLease = "expire_lease"
        /// The wake's run did not end well.
        case wakeReturned = "wake_returned"
        /// The budget of errors is spent, or it can never go.
        case fail
        /// The person sends it again.
        case retry
    }

    public static let moves: [Event: [DeliveryState: DeliveryState]] = [
        .claim: [.pending: .delivering],
        .deliver: [.delivering: .delivered, .fallbackQueued: .delivered, .delivered: .delivered],
        .fallBack: [.delivering: .fallbackQueued, .fallbackQueued: .fallbackQueued],
        .release: [.delivering: .pending, .pending: .pending],
        .expireLease: [.delivering: .pending],
        .wakeReturned: [.fallbackQueued: .pending, .pending: .pending],
        .fail: [.pending: .failed, .delivering: .failed, .fallbackQueued: .failed, .failed: .failed],
        .retry: [.failed: .pending],
    ]
}

extension Engine {

    public enum DeliveryMode: String, Codable, Sendable, CaseIterable {
        /// Into a conversation running now, never the run that asked.
        case steered
        /// Folded into a run that had not started.
        case coalesced
        case wakeFallback = "wake_fallback"
    }

    public struct AnswerDelivery: EngineRow {
        public static let table = "answerDeliveries"
        public static let key = ["id"]
        public static let columns: [String: Column] = [
            "generation": .int, "errors": .int, "version": .int, "leaseUntil": .date, "lastAttemptAt": .date,
            "acknowledgedAt": .date, "createdAt": .date, "updatedAt": .date,
        ]

        /// What goes: the same four trips `RegistroEvent` knows.
        public enum Kind: String, Codable, Sendable, CaseIterable { case answer, undo, message, gift }

        public var id: String
        public var item: String
        public var kind: Kind
        /// Of the item's answers: an answer changed is another delivery. For a message, its id.
        public var subject: String
        /// What the agent's message carries, to find it again in a transcript.
        public var correlation: String
        /// Of the words as they go: a delivery never changes its message.
        public var payloadSha256: String
        public var state: DeliveryState
        public var mode: DeliveryMode?
        /// The fence: one more at every claim. A write names the one it claimed.
        public var generation: Int
        /// Real errors only; waiting spends nothing.
        public var errors: Int
        public var leaseOwner: String?
        public var leaseUntil: Date?
        public var lastAttemptAt: Date?
        public var targetSession: String?
        public var targetRun: String?
        public var sourceRun: String?
        public var wake: String?
        public var errorCode: String?
        public var acknowledgedAt: Date?
        public var version: Int
        public var createdAt: Date
        public var updatedAt: Date

        public init(id: String, item: String, kind: Kind, subject: String, correlation: String, payloadSha256: String, at: Date) {
            self.id = id; self.item = item; self.kind = kind; self.subject = subject
            self.correlation = correlation; self.payloadSha256 = payloadSha256
            state = .pending; generation = 0; errors = 0; version = 1
            createdAt = at; updatedAt = at
        }
    }
}
