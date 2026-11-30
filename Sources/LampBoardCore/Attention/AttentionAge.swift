// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/services/attention.ts `ATTENTION_STALE_AFTER_DAYS`,
// `ATTENTION_UNOWNED_ESCALATE_AFTER_DAYS`, `resolveAttentionStale`, `escalateStaleAudience`.
// MIT, Copyright (c) 2025 Paperclip AI. Changed: the escalation owner is passed in (here the
// project's director, else the person). See Ported/PAPERCLIP.md.
import Foundation

/// Old cards move, never vanish (A-A06).
public enum AttentionAge {

    public static let staleAfter: TimeInterval = 30 * 86_400
    public static let unownedAfter: TimeInterval = 7 * 86_400
    static let decisionShare = 0.8

    public enum Stale: String, Sendable { case itemClosed = "issue_closed", decisionExpiring = "decision_expiring", aged, unowned }

    /// Why a card is stale; the label moves it to the stale group and withdraws nothing.
    // theirs: server/src/services/attention.ts#resolveAttentionStale at dadbc495
    /// - Parameters:
    ///   - since: when what is important of it last changed; its age counts from then.
    ///   - createdAt: when it was made; a decision's share of its time counts from then, as theirs.
    public static func stale(_ card: AttentionCard, since: Date, createdAt: Date? = nil, itemClosed: Bool = false, expiresAt: Date? = nil, now: Date) -> Stale? {
        if itemClosed { return .itemClosed }
        if card.source == .decision, let expiresAt {
            let created = createdAt ?? since
            let window = expiresAt.timeIntervalSince(created)
            if window > 0, now.timeIntervalSince(created) >= window * decisionShare { return .decisionExpiring }
        }
        let age = now.timeIntervalSince(since)
        if age >= staleAfter { return .aged }
        if card.audience == .pool, age >= unownedAfter { return .unowned }
        return nil
    }

    /// Where an old card goes: nobody's for a week, to everyone; a required one a month
    /// unanswered, to whoever it escalates to, else to everyone. Its gate stays closed.
    // theirs: server/src/services/attention.ts#escalateStaleAudience at dadbc495
    public static func audience(_ card: AttentionCard, since: Date, escalation: AttentionCard.Audience?, now: Date) -> AttentionCard.Audience {
        let age = now.timeIntervalSince(since)
        if card.audience == .pool, age >= unownedAfter { return .company }
        if card.required, card.audience.isPerson, age >= staleAfter { return escalation ?? .company }
        return card.audience
    }
}
