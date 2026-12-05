// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/costs.ts (the summaries) and cost-data-quality.ts at
// dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: four counters, what a
// plan includes beside what is owed and never added to it, seconds of work told
// by the runs themselves. See Ported/PAPERCLIP.md.
import Foundation

/// The sum of some cost events. Nothing here is a stored counter (T-K17).
public struct CostTotals: Codable, Sendable, Equatable {
    public var events = 0
    public var input = 0
    public var cacheWrite = 0
    public var cacheRead = 0
    public var output = 0
    /// Millionths of a dollar that somebody is owed: the known part.
    public var owedMicroUsd = 0
    /// What the plans included, at the list price. Not owed, and not free: their fee is.
    public var includedMicroUsd = 0
    /// Owed, and with no price: the sum above is a part of the whole.
    public var unpriced = 0
    /// Included, and with no list price.
    public var unvalued = 0
    public var estimated = 0
    public var unknownBilling = 0
    /// Counted from what was seen of a run that left no receipt: a lower bound.
    public var partial = 0

    /// Runs in the range that nothing is known of: they are in no figure here.
    public var unseen = 0

    public init() {}

    /// The headline: the cache read apart (`TaskTokens.total`, row 37).
    public var tokens: Int { input + cacheWrite + output }
    /// Every event it sums has a price, and says how it is billed.
    public var isPriced: Bool { unpriced == 0 && unknownBilling == 0 && unseen == 0 }

    /// The figure and what is missing of it: never a bare zero for what nobody knows.
    private static func words(_ known: Int, missing: [String]) -> String {
        let said = dollars(known)
        guard !missing.isEmpty else { return said }
        return known == 0 ? "not known (\(missing.joined(separator: ", ")))" : "at least \(said) (\(missing.joined(separator: ", ")))"
    }

    private var unseenWords: [String] { unseen == 0 ? [] : ["\(unseen) run\(unseen == 1 ? "" : "s") nothing is known of"] }

    public var owedWords: String { Self.words(owedMicroUsd, missing: (unpriced == 0 ? [] : ["\(unpriced) with no price"]) + unseenWords) }
    public var includedWords: String { Self.words(includedMicroUsd, missing: unvalued == 0 ? [] : ["\(unvalued) with no list price"]) }
    public var tokensWords: String {
        guard unseen > 0 else { return "\(tokens) tokens" }
        return tokens == 0 ? "tokens not known (\(unseenWords[0]))" : "at least \(tokens) tokens (\(unseenWords[0]))"
    }

    enum CodingKeys: String, CodingKey {
        case events, input, cacheWrite, cacheRead, output, owedMicroUsd, includedMicroUsd, unpriced, unvalued, estimated, unknownBilling, partial, unseen
    }

    /// What is not known is null, never a zero; a part of the whole has beside it what is missing.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        let blind = unseen > 0 && events == 0
        try c.encode(events, forKey: .events)
        for (key, value) in [(CodingKeys.input, input), (.cacheWrite, cacheWrite), (.cacheRead, cacheRead), (.output, output)] { try c.encode(blind ? nil : value, forKey: key) }
        try c.encode(owedMicroUsd == 0 && (unpriced > 0 || unseen > 0) ? nil : owedMicroUsd, forKey: .owedMicroUsd)
        try c.encode(includedMicroUsd == 0 && unvalued > 0 ? nil : includedMicroUsd, forKey: .includedMicroUsd)
        for (key, value) in [(CodingKeys.unpriced, unpriced), (.unvalued, unvalued), (.estimated, estimated), (.unknownBilling, unknownBilling), (.partial, partial), (.unseen, unseen)] {
            try c.encode(value, forKey: key)
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func n(_ key: CodingKeys) throws -> Int { try c.decodeIfPresent(Int.self, forKey: key) ?? 0 }
        events = try n(.events); input = try n(.input); cacheWrite = try n(.cacheWrite); cacheRead = try n(.cacheRead); output = try n(.output)
        owedMicroUsd = try n(.owedMicroUsd); includedMicroUsd = try n(.includedMicroUsd); unpriced = try n(.unpriced); unvalued = try n(.unvalued)
        estimated = try n(.estimated); unknownBilling = try n(.unknownBilling); partial = try n(.partial); unseen = try n(.unseen)
    }

    public static func dollars(_ micro: Int) -> String { String(format: "$%.2f", Double(micro) / 1_000_000) }
}

public enum CostGrouping: String, Codable, Sendable, CaseIterable {
    case role, project, model, account, provider, biller, kind, item
    case roleModel = "role-model"
}

public struct CostReport: Codable, Sendable, Equatable {
    public struct Row: Codable, Sendable, Equatable {
        /// `project/role`, a model, an account…; empty for what names none.
        public var key: String
        /// The model, in `role-model`.
        public var model: String?
        public var totals: CostTotals
        public init(key: String, model: String?, totals: CostTotals) { self.key = key; self.model = model; self.totals = totals }
    }

    public var range: CostRange
    public var zone: String
    public var by: CostGrouping?
    public var total: CostTotals
    public var rows: [Row]
    /// Runs that ended and nothing says what they took.
    public var waitingRuns: Int
    /// Receipts that say something else than what was charged.
    public var debts: Int

    public init(range: CostRange, zone: String, by: CostGrouping?, total: CostTotals, rows: [Row], waitingRuns: Int, debts: Int) {
        self.range = range; self.zone = zone; self.by = by; self.total = total; self.rows = rows
        self.waitingRuns = waitingRuns; self.debts = debts
    }

    /// The whole is in it.
    public var isComplete: Bool { total.isPriced && total.partial == 0 && waitingRuns == 0 && debts == 0 }
}

/// What is missing of the figures, bounded (T-K10).
public struct CostQuality: Codable, Sendable, Equatable {
    public static let page = 25
    /// A word that changes; never a right to take what is missing as zero.
    public static let receiptWait: TimeInterval = 15 * 60

    public enum Reason: String, Codable, Sendable {
        case unknownBilling = "unknown_billing", missingModel = "missing_model", missingPrice = "missing_price"
        case waitingForReceipt = "waiting_for_receipt", receiptUnavailable = "receipt_unavailable"
        /// Something to look at again by hand: «Count again».
        case retryable

        public var words: String {
            switch self {
            case .unknownBilling: return "nothing says how it is billed"
            case .missingModel: return "nothing says which model"
            case .missingPrice: return "its model has no price here"
            case .waitingForReceipt: return "waits for the run's receipt"
            case .receiptUnavailable: return "the run left no receipt"
            case .retryable: return "a receipt says something else: count again"
            }
        }
    }

    /// No words of a run, no path, no error: whose, when and why.
    public struct Gap: Codable, Sendable, Equatable {
        public var id: String
        public var run: String?
        public var project: String?
        public var role: String?
        public var at: Date
        public var provider: String?
        public var model: String?
        public var reason: Reason
        public init(id: String, run: String?, project: String?, role: String?, at: Date, provider: String?, model: String?, reason: Reason) {
            self.id = id; self.run = run; self.project = project; self.role = role
            self.at = at; self.provider = provider; self.model = model; self.reason = reason
        }
    }

    public var events: [Gap]
    public var runs: [Gap]
    public var moreEvents: Bool
    public var moreRuns: Bool
    public init(events: [Gap], runs: [Gap], moreEvents: Bool, moreRuns: Bool) {
        self.events = events; self.runs = runs; self.moreEvents = moreEvents; self.moreRuns = moreRuns
    }

    // theirs: server/src/services/cost-data-quality.ts#costDataQualityReport at dadbc495
    public static func reason(billing: Engine.BillingType, state: CostState, model: String) -> Reason? {
        if billing == .unknown { return .unknownBilling }
        guard state == .unpriced, billing != .subscriptionIncluded, billing != .fixed else { return nil }
        return model == CostReceipt.unknown || model.isEmpty ? .missingModel : .missingPrice
    }
}

/// What an item and everything under it took (T-K09).
public struct ItemCost: Codable, Sendable, Equatable {
    public var items: Int
    public var runs: Int
    /// The time of its runs: two at once are two, one asked twice is one.
    public var seconds: Int
    public var totals: CostTotals
    public init(items: Int, runs: Int, seconds: Int, totals: CostTotals) {
        self.items = items; self.runs = runs; self.seconds = seconds; self.totals = totals
    }

    /// An item, and every one below it, each once: a loop in the parents ends.
    public static func subtree(_ root: String, parents: [String: String]) -> Set<String> {
        var children: [String: [String]] = [:]
        for (child, parent) in parents { children[parent, default: []].append(child) }
        var out: Set<String> = [], open = [root]
        while let next = open.popLast() {
            guard out.insert(next).inserted else { continue }
            open += children[next] ?? []
        }
        return out
    }
}
