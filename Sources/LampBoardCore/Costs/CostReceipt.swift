// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapter-utils/src (`AdapterUsageCheckpoint`),
// server/src/services/heartbeat/run-state.ts (`resolveLedgerCostStatus`,
// `resolveCacheAdjustedCostUsd`) at dadbc495. MIT, Copyright (c) 2025 Paperclip
// AI. Changed: the cache written kept apart from the input, money in millionths
// of a dollar, a split per model that is all or none. See Ported/PAPERCLIP.md.
import Foundation

/// What a source says one piece of work took: the run's own result, a
/// checkpoint of it, a transcript. Nil is «it did not say», and is neither zero
/// nor free.
public struct CostReceipt: Codable, Sendable, Equatable {

    /// What the counters count: this run alone, or the session since its birth.
    public enum Basis: String, Codable, Sendable { case perRun, sessionCumulative }

    /// What one model of it took.
    public struct Share: Codable, Sendable, Equatable {
        public var model: String
        public var tokens: TaskTokens
        public var microUsd: Int?
        public init(model: String, tokens: TaskTokens, microUsd: Int? = nil) {
            self.model = model
            self.tokens = tokens
            self.microUsd = microUsd
        }
    }

    /// Where a price comes from.
    public struct Price: Codable, Sendable, Equatable {
        public enum Source: String, Codable, Sendable { case rateCard = "rate_card", producer }
        public var source: Source
        public var version: String?
        public var evidence: String
        /// Millionths of a dollar per million tokens: input, cache read, cache write, output.
        public var rates: [Int]?
        public var serviceTier: String?
        public var contextTier: String?
        public init(source: Source, version: String? = nil, evidence: String, rates: [Int]? = nil, serviceTier: String? = nil, contextTier: String? = nil) {
            self.source = source; self.version = version; self.evidence = evidence
            self.rates = rates; self.serviceTier = serviceTier; self.contextTier = contextTier
        }
    }

    /// False while it may still grow: a partial count is never promoted to the whole.
    public var complete: Bool
    public var basis: Basis?
    public var provider: String
    public var biller: String
    public var billing: Engine.BillingType
    public var model: String
    public var tokens: TaskTokens?
    /// The cache's two counters were said apart: without them a price would be a guess.
    public var cacheSaid: Bool
    public var microUsd: Int?
    /// What the provider bills when it said a discounted figure too.
    public var billedMicroUsd: Int?
    public var serviceTier: String?
    public var contextTier: String?
    /// Every model with its part, when there is more than one.
    public var split: [Share]
    public var price: Price?
    /// Set by a rate card; a source's own price says «reported».
    public var estimated: Bool

    public init(complete: Bool, basis: Basis? = .perRun, provider: String = unknown, biller: String = unknown,
                billing: Engine.BillingType = .unknown, model: String = unknown, tokens: TaskTokens?, cacheSaid: Bool = true,
                microUsd: Int? = nil, billedMicroUsd: Int? = nil, serviceTier: String? = nil, contextTier: String? = nil,
                split: [Share] = [], price: Price? = nil, estimated: Bool = false) {
        self.complete = complete; self.basis = basis; self.provider = provider; self.biller = biller
        self.billing = billing; self.model = model; self.tokens = tokens; self.cacheSaid = cacheSaid
        self.microUsd = microUsd; self.billedMicroUsd = billedMicroUsd
        self.serviceTier = serviceTier; self.contextTier = contextTier
        self.split = split; self.price = price; self.estimated = estimated
    }

    public static let unknown = "unknown"
    /// The model of a run of several, when nothing says how they divide.
    public static let mixed = "mixed"

    /// What it cost: the discounted figure before the list one; nil when none is.
    // theirs: server/src/services/heartbeat/run-state.ts#resolveCacheAdjustedCostUsd at dadbc495
    public var knownMicroUsd: Int? { billedMicroUsd ?? microUsd }

    /// How sure its cost is. A zero that was said is a price; tokens with none are not.
    // theirs: server/src/services/heartbeat/run-state.ts#resolveLedgerCostStatus at dadbc495
    public var state: CostState {
        knownMicroUsd == nil ? .unpriced : estimated ? .estimated : .reported
    }

    /// The parts it divides into: one per model when they were all said, the
    /// whole otherwise. A split whose tokens do not add up is not used; what the
    /// source billed over the parts' prices is a part of its own, and one part
    /// with no price is the rest of the whole: what was billed is never less, and
    /// never more, than what was said.
    public var shares: [Share] {
        let whole = Share(model: model, tokens: tokens ?? TaskTokens(), microUsd: knownMicroUsd)
        guard !split.isEmpty, Set(split.map(\.model)).count == split.count else { return [whole] }
        if let tokens, split.reduce(0, { $0 + $1.tokens.total }) != tokens.total { return [whole] }
        guard let billed = knownMicroUsd else { return split }
        let left = billed - split.reduce(0) { $0 + ($1.microUsd ?? 0) }
        let unpriced = split.indices.filter { split[$0].microUsd == nil }
        // Each part was rounded to a millionth by itself.
        if unpriced.isEmpty, abs(left) <= split.count { return Self.rounded(split, left: left) }
        guard left >= 0, unpriced.count <= 1 else { return [Share(model: Self.mixed, tokens: whole.tokens, microUsd: billed)] }
        var out = split
        if let one = unpriced.first { out[one].microUsd = left } else {
            guard !split.contains(where: { $0.model == Self.unattributed }) else { return [Share(model: Self.mixed, tokens: whole.tokens, microUsd: billed)] }
            out.append(Share(model: Self.unattributed, tokens: TaskTokens(), microUsd: left))
        }
        return out
    }

    /// The millionths rounding left over, on the largest part.
    private static func rounded(_ split: [Share], left: Int) -> [Share] {
        guard left != 0, let most = split.indices.max(by: { (split[$0].microUsd ?? 0) < (split[$1].microUsd ?? 0) }) else { return split }
        var out = split
        out[most].microUsd = max(0, (out[most].microUsd ?? 0) + left)
        return out
    }

    /// What was billed of a run and no model says is its own.
    public static let unattributed = "unattributed"

    /// Dollars as a source says them, in millionths; nil for what is no price.
    public static func micro(_ usd: Double?) -> Int? {
        guard let usd, usd.isFinite, usd >= 0, usd < 1e12 else { return nil }
        return Int((usd * 1_000_000).rounded())
    }
}
