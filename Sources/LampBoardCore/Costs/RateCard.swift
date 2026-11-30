// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/anthropic-pricing.ts and codex-pricing.ts at dadbc495. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: integers of a millionth of a dollar,
// the input without the cache written, the list value of what a plan includes
// (never owed) priced by the same cards. See Ported/PAPERCLIP.md.
import Foundation

/// What a million tokens cost at the list price, by model, with the day it was
/// read. A model that is not here has no price: never another model's.
public struct RateCard: Sendable, Equatable {
    public var model: String
    /// Millionths of a dollar a million tokens: input, cache read, cache write, output.
    public var input: Int
    public var cacheRead: Int
    public var cacheWrite: Int
    public var output: Int
    public var version: String

    var rates: [Int] { [input, cacheRead, cacheWrite, output] }

    static let anthropicPage = "https://platform.claude.com/docs/en/about-claude/pricing"
    static let openaiPage = "https://developers.openai.com/api/docs/pricing"

    /// The cache written is at the one-hour rate: the counters do not say for how long.
    public static let anthropic: [RateCard] = [
        RateCard(model: "claude-sonnet-5", input: 2_000_000, cacheRead: 200_000, cacheWrite: 4_000_000, output: 10_000_000, version: "anthropic-standard-2026-10-07"),
        RateCard(model: "claude-opus-5-5", input: 4_000_000, cacheRead: 200_000, cacheWrite: 8_000_000, output: 20_000_000, version: "anthropic-standard-2026-10-12"),
    ]

    public static let openaiVersion = "openai-standard-2026-09-30"
    public static let openai: [RateCard] = [
        RateCard(model: "gpt-6-astra", input: 10_000_000, cacheRead: 1_000_000, cacheWrite: 12_500_000, output: 50_000_000, version: openaiVersion),
        RateCard(model: "gpt-6-sol", input: 2_000_000, cacheRead: 200_000, cacheWrite: 2_500_000, output: 10_000_000, version: openaiVersion),
        RateCard(model: "gpt-6.1-sol", input: 2_000_000, cacheRead: 100_000, cacheWrite: 2_500_000, output: 10_000_000, version: openaiVersion),
        RateCard(model: "gpt-6-luna", input: 100_000, cacheRead: 10_000, cacheWrite: 125_000, output: 500_000, version: openaiVersion),
        RateCard(model: "gpt-5.6-sol", input: 4_000_000, cacheRead: 400_000, cacheWrite: 5_000_000, output: 20_000_000, version: openaiVersion),
    ]

    /// The cost of these counters, rounded half up; nil when a counter is
    /// negative or the product is too large to be one.
    func cost(_ t: TaskTokens, numerator: (Int) -> Int = { _ in 1 }, denominator: Int = 1) -> Int? {
        let counts = [t.input, t.cacheRead, t.cacheWrite, t.output]
        guard counts.allSatisfy({ $0 >= 0 }) else { return nil }
        var sum = 0
        for (i, count) in counts.enumerated() {
            let (a, over) = count.multipliedReportingOverflow(by: rates[i] * numerator(i))
            let (b, more) = sum.addingReportingOverflow(a)
            guard !over, !more else { return nil }
            sum = b
        }
        let divisor = 1_000_000 * denominator
        let (up, over) = sum.addingReportingOverflow(divisor / 2)
        return over ? nil : up / divisor
    }

    // MARK: pricing a receipt

    /// A complete receipt with no price of its own, estimated from its card; any
    /// other comes back as it was. An estimate, never an invoice.
    public static func priced(_ receipt: CostReceipt) -> CostReceipt { pricedAnthropic(pricedOpenAI(receipt)) }

    private static func mayBePriced(_ r: CostReceipt, _ provider: String) -> Bool {
        r.complete && r.tokens != nil && r.basis == .perRun && r.provider == provider && r.biller == provider
            && r.billing == .meteredApi && r.split.isEmpty && r.microUsd == nil && r.billedMicroUsd == nil
    }

    // theirs: server/src/services/anthropic-pricing.ts#priceAnthropicReceipt at dadbc495
    static func pricedAnthropic(_ r: CostReceipt) -> CostReceipt {
        guard mayBePriced(r, "anthropic"), r.cacheSaid, let tokens = r.tokens,
              let card = anthropic.first(where: { $0.model == r.model }),
              [nil, "standard", "default"].contains(r.serviceTier), let cost = card.cost(tokens) else { return r }
        var out = r
        out.microUsd = cost
        out.estimated = true
        out.price = .init(source: .rateCard, version: card.version,
                          evidence: noted("\(anthropicPage); standard global API pricing assumed; cache-write TTL unavailable, one-hour upper rate used; not an invoice", r),
                          rates: card.rates, serviceTier: "standard")
        return out
    }

    static let openaiTiers: [String: (Int, Int)] = ["standard": (1, 1), "default": (1, 1), "priority": (2, 1), "fast": (2, 1), "flex": (1, 2), "batch": (1, 2)]

    // theirs: server/src/services/codex-pricing.ts#priceCodexReceipt at dadbc495
    static func pricedOpenAI(_ r: CostReceipt) -> CostReceipt {
        guard mayBePriced(r, "openai"), let tokens = r.tokens, let card = openai.first(where: { $0.model == r.model }),
              let tier = r.serviceTier.map({ openaiTiers[$0] }) ?? (1, 1) else { return r }
        let long = r.contextTier == "long"
        // A long context is twice the price, half as much again for the output.
        guard let cost = card.cost(tokens, numerator: { tier.0 * (long ? ($0 == 3 ? 3 : 4) : 2) }, denominator: tier.1 * 2) else { return r }
        let assumed = [r.serviceTier.map { "\($0) processing" } ?? "standard processing assumed",
                       r.contextTier.map { "\($0) per-request context" } ?? "short per-request context assumed",
                       r.cacheSaid ? "cache writes reported" : "cache writes not separately reported"]
        var out = r
        out.microUsd = cost
        out.estimated = true
        out.price = .init(source: .rateCard, version: card.version, evidence: noted("\(openaiPage); \(assumed.joined(separator: "; "))", r),
                          rates: card.rates, serviceTier: r.serviceTier ?? "standard", contextTier: r.contextTier ?? "short")
        return out
    }

    private static func noted(_ words: String, _ r: CostReceipt) -> String { r.price.map { "\(words); \($0.evidence)" } ?? words }

    /// What these counters are worth at the list price; nil for a model with no card.
    public static func listValue(model: String, tokens: TaskTokens) -> (microUsd: Int, version: String)? {
        guard let card = (anthropic + openai).first(where: { $0.model == model }), let cost = card.cost(tokens) else { return nil }
        return (cost, card.version)
    }
}
