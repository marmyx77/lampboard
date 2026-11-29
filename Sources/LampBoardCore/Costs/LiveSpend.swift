// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/budget-live-usage.ts and budget-exposure.ts
// (`knownRunCostCents`) at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: tokens beside the dollars, since a plan's caps are in tokens.
// See Ported/PAPERCLIP.md.
import Foundation

/// What a run that goes on has spent so far, attempt by attempt. A later
/// checkpoint that says less never takes back what an earlier one said.
public struct LiveSpend: Codable, Sendable, Equatable {
    public struct Attempt: Codable, Sendable, Equatable {
        public var microUsd: Int?
        public var tokens: Int
    }
    public private(set) var attempts: [String: Attempt] = [:]

    public init() {}

    /// What a receipt is known to owe now: nothing for what a plan includes, nil
    /// for what has no price of this run's own.
    // theirs: server/src/services/budget-live-usage.ts#liveRunUsageCostCents at dadbc495
    public static func microUsd(_ r: CostReceipt) -> Int? {
        if let known = owed(r) { return known }
        guard r.basis == .perRun else { return nil }
        var whole = r
        whole.complete = true
        return owed(RateCard.priced(whole))
    }

    // theirs: server/src/services/budget-exposure.ts#knownRunCostCents at dadbc495
    static func owed(_ r: CostReceipt) -> Int? {
        if r.billing == .subscriptionIncluded { return 0 }
        if r.basis == .sessionCumulative { return nil }
        return r.knownMicroUsd
    }

    /// Takes a checkpoint of an attempt.
    // theirs: server/src/services/budget-live-usage.ts#createLiveRunUsageProjection at dadbc495
    public mutating func observe(_ attempt: String, _ r: CostReceipt) {
        let before = attempts[attempt]
        let money = Self.microUsd(r)
        let counted = r.basis == .sessionCumulative ? nil : r.tokens?.total
        var after = before ?? Attempt(microUsd: nil, tokens: 0)
        // A complete one is the truth of its attempt, whatever was seen of it.
        if let money, r.complete || (before?.microUsd).map({ money > $0 }) ?? true { after.microUsd = money }
        if let counted, r.complete || counted > after.tokens { after.tokens = counted }
        attempts[attempt] = after
    }

    /// Nil when no attempt has a known price.
    public var microUsd: Int? {
        let known = attempts.values.compactMap(\.microUsd)
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    public var tokens: Int { attempts.values.reduce(0) { $0 + $1.tokens } }
}
