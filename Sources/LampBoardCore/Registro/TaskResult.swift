import Foundation

public enum TaskOutcome: String, Codable, Sendable {
    case pass, fail, cantTell

    /// `lampd task run`'s exit code.
    public var exitCode: Int32 {
        switch self {
        case .pass: return 0
        case .fail: return 1
        case .cantTell: return 3
        }
    }
}

/// What a run cost: four counters apart, and the calls (the assistant messages
/// the stream showed: a sub-agent's are not all in it).
public struct TaskTokens: Codable, Sendable, Equatable {
    public var input = 0
    public var cacheWrite = 0
    public var cacheRead = 0
    public var output = 0
    public var calls = 0

    public init(input: Int = 0, cacheWrite: Int = 0, cacheRead: Int = 0, output: Int = 0, calls: Int = 0) {
        self.input = input
        self.cacheWrite = cacheWrite
        self.cacheRead = cacheRead
        self.output = output
        self.calls = calls
    }

    public init(_ t: TranscriptTokens) {
        self.init(input: t.input, cacheWrite: t.cacheWrite, cacheRead: t.cacheRead, output: t.output, calls: t.calls)
    }

    /// What a `tokenBudget` is held against.
    public var total: Int { input + cacheWrite + cacheRead + output }
}

/// Why a run did not pass.
public struct TaskFailure: Codable, Sendable, Equatable {
    public enum Category: String, Codable, Sendable, CaseIterable {
        case loginRequired, quotaExhausted, transient, modelNotFound, maxTurns, refusal, unknownSession, imageProcessing, other
    }

    public var category: Category
    public var detail: String
    /// When an exhausted quota comes back, when the provider said.
    public var resetsAt: Date?

    public init(category: Category, detail: String, resetsAt: Date? = nil) {
        self.category = category
        self.detail = detail
        self.resetsAt = resetsAt
    }

    enum CodingKeys: String, CodingKey { case category, detail, resetsAt }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(category, forKey: .category)
        try c.encode(detail, forKey: .detail)
        try c.encodeOrNull(resetsAt, forKey: .resetsAt)
    }
}

/// What every adapter answers.
public struct TaskResult: Codable, Sendable, Equatable {
    public var id: String
    public var adapter: TaskAdapter
    public var outcome: TaskOutcome
    public var text: String
    /// The session the run used: the one to resume next time.
    public var session: String?
    public var tokens: TaskTokens
    public var failure: TaskFailure?
    /// What the run cost in dollars, as Claude Code said it; nil when it did not.
    public var costUsd: Double?
    /// The Registro items the run raised, as `TurnCapture` makes them from the
    /// blocks in its final text.
    public var items: [RegistroItem]
    /// The files it wrote, absolute, in the order it first wrote them.
    public var products: [String]
    public var startedAt: Date
    public var endedAt: Date

    public init(id: String, adapter: TaskAdapter, outcome: TaskOutcome, text: String, session: String?, tokens: TaskTokens,
                failure: TaskFailure?, costUsd: Double? = nil, items: [RegistroItem], products: [String],
                startedAt: Date, endedAt: Date) {
        self.id = id
        self.adapter = adapter
        self.outcome = outcome
        self.text = text
        self.session = session
        self.tokens = tokens
        self.failure = failure
        self.costUsd = costUsd
        self.items = items
        self.products = products
        self.startedAt = startedAt
        self.endedAt = endedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, adapter, outcome, text, session, tokens, failure, costUsd, items, products, startedAt, endedAt
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(adapter, forKey: .adapter)
        try c.encode(outcome, forKey: .outcome)
        try c.encode(text, forKey: .text)
        try c.encodeOrNull(session, forKey: .session)
        try c.encode(tokens, forKey: .tokens)
        try c.encodeOrNull(failure, forKey: .failure)
        try c.encodeOrNull(costUsd, forKey: .costUsd)
        try c.encode(items, forKey: .items)
        try c.encode(products, forKey: .products)
        try c.encode(startedAt, forKey: .startedAt)
        try c.encode(endedAt, forKey: .endedAt)
    }
}
