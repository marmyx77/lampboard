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

    /// The headline, and what a `tokenBudget` and a cap in tokens are held against: what
    /// was read new, written to the cache, and written out (row 37). The cache read is
    /// apart: a conversation reads its whole context again on every call, so it grows
    /// with the square of the turns, and it is billed at a tenth of the input. The
    /// dollars weigh it at its price already; in tokens it was 84% of a first task's
    /// 1.6 M shown, and said nothing of the work. A record keeps the four counters as
    /// they were: an old one reads the same, its headline counted this way.
    public var total: Int { input + cacheWrite + output }
    /// Every counter, the cache read included: whether anything at all was spent.
    public var all: Int { total + cacheRead }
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
    /// The class, finer than the category; nil in what another adapter answers.
    public var code: RunErrorClass?
    /// Where the class comes from.
    public var source: RunDiagnosis.Source?
    /// The cause as one closed token (`RunFailureCause`).
    public var cause: String?
    /// Where to sign in, on the provider's own site.
    public var link: String?

    public init(category: Category, detail: String, resetsAt: Date? = nil) {
        self.category = category
        self.detail = detail
        self.resetsAt = resetsAt
    }

    public init(code: RunErrorClass, detail: String, resetsAt: Date? = nil, source: RunDiagnosis.Source = .process,
                cause: String? = nil, link: String? = nil) {
        self.init(category: code.category, detail: detail, resetsAt: resetsAt)
        self.code = code
        self.source = source
        self.cause = cause ?? (code == .unclassified ? nil : code.rawValue)
        self.link = link
    }

    /// The family of its class; of its category, when another adapter said only that.
    public var family: RunErrorFamily {
        if let code { return code.family }
        switch category {
        case .loginRequired: return .authentication
        case .quotaExhausted: return .providerQuota
        case .transient: return .transientUpstream
        case .modelNotFound: return .configuration
        case .maxTurns: return .limit
        case .refusal: return .modelRefusal
        case .unknownSession, .imageProcessing: return .session
        case .other: return .unclassified
        }
    }

    enum CodingKeys: String, CodingKey { case category, detail, resetsAt, code, family, source, cause, link }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        category = try c.decode(Category.self, forKey: .category)
        detail = try c.decode(String.self, forKey: .detail)
        resetsAt = try c.decodeIfPresent(Date.self, forKey: .resetsAt)
        code = try c.decodeIfPresent(RunErrorClass.self, forKey: .code)
        // A word this version does not know is left out, not a row lost.
        source = (try? c.decodeIfPresent(RunDiagnosis.Source.self, forKey: .source)) ?? nil
        cause = RunFailureCause.normalize(try c.decodeIfPresent(String.self, forKey: .cause))
        link = try c.decodeIfPresent(String.self, forKey: .link).flatMap { RunFailure.isProvider($0) ? $0 : nil }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(category, forKey: .category)
        try c.encode(detail, forKey: .detail)
        try c.encodeOrNull(resetsAt, forKey: .resetsAt)
        try c.encodeOrNull(code, forKey: .code)
        try c.encode(family, forKey: .family)
        try c.encodeOrNull(source, forKey: .source)
        try c.encodeOrNull(cause, forKey: .cause)
        try c.encodeOrNull(link, forKey: .link)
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
    /// What the run left beside its answer; nil for a command's.
    public var run: RunEvidence?

    public init(id: String, adapter: TaskAdapter, outcome: TaskOutcome, text: String, session: String?, tokens: TaskTokens,
                failure: TaskFailure?, costUsd: Double? = nil, items: [RegistroItem], products: [String],
                startedAt: Date, endedAt: Date, run: RunEvidence? = nil) {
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
        self.run = run
    }

    enum CodingKeys: String, CodingKey {
        case id, adapter, outcome, text, session, tokens, failure, costUsd, items, products, startedAt, endedAt, run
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
        try c.encodeOrNull(run, forKey: .run)
    }
}
