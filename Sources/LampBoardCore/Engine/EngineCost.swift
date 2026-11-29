import Foundation

/// How sure a cost is (T-K01). An event is never changed: a better word is an
/// event that takes its place.
public enum CostState: String, EngineState {
    case unpriced, estimated, reported

    public static let noun = "cost"

    /// The status of the event that takes its place.
    public enum Event: String, CaseIterable, Sendable { case estimate, report }

    public static let moves: [Event: [CostState: CostState]] = [
        .estimate: [.unpriced: .estimated, .estimated: .estimated],
        .report: [.unpriced: .reported, .estimated: .reported],
    ]
}

extension Engine {

    public enum BillingType: String, Codable, Sendable, CaseIterable {
        case meteredApi = "metered_api"
        case subscriptionIncluded = "subscription_included"
        case subscriptionOverage = "subscription_overage"
        case credits, fixed, unknown
    }

    /// Append-only: the store refuses a change and a deletion by trigger.
    public struct CostEvent: EngineRow {
        public static let table = "costEvents"
        public static let key = ["id"]
        public static let columns: [String: Column] = [
            "input": .int, "cacheWrite": .int, "cacheRead": .int, "output": .int, "microUsd": .int,
            "occurredAt": .date, "createdAt": .date,
        ]

        public var id: String
        /// The same key with another receipt is refused (their 409).
        public var idempotencyKey: String
        /// Of what the event says, apart from the times.
        public var receiptHash: String
        /// The event it takes the place of.
        public var supersedes: String?
        public var run: String?
        public var execution: String?
        public var item: String?
        public var project: String?
        public var role: String?
        public var goal: String?
        /// The account or subscription.
        public var account: String
        public var provider: String
        public var biller: String
        public var billing: BillingType
        public var state: CostState
        public var model: String
        public var input: Int
        public var cacheWrite: Int
        public var cacheRead: Int
        public var output: Int
        /// Millionths of a dollar; nil when nothing priced it. Zero is a price.
        public var microUsd: Int?
        /// `run`, `transcript`, `import`.
        public var source: String
        public var providerRequest: String?
        public var occurredAt: Date
        public var createdAt: Date

        public init(id: String, idempotencyKey: String, receiptHash: String, account: String, provider: String, biller: String,
                    billing: BillingType, state: CostState, model: String, tokens: TaskTokens, microUsd: Int?, source: String,
                    occurredAt: Date, createdAt: Date) {
            self.id = id; self.idempotencyKey = idempotencyKey; self.receiptHash = receiptHash
            self.account = account; self.provider = provider; self.biller = biller; self.billing = billing
            self.state = state; self.model = model
            input = tokens.input; cacheWrite = tokens.cacheWrite; cacheRead = tokens.cacheRead; output = tokens.output
            self.microUsd = microUsd; self.source = source; self.occurredAt = occurredAt; self.createdAt = createdAt
        }
    }
}
