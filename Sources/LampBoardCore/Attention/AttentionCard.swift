// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/services/attention.ts `SEVERITY_RANK`, `SOURCE_RANK`, `compareAttentionItems`,
// `obligationLeadRank`, `assignAttentionObligations`, `keepObligationsTogether`;
// ui/src/lib/attention-obligations.ts `foldAttentionObligations`, `attentionEvidenceLabel`,
// `attentionEvidenceText`. MIT, Copyright (c) 2025 Paperclip AI. Changed: one person, so an
// audience is the person, a role, or nobody; one value instead of a mutated array. See
// Ported/PAPERCLIP.md.
import Foundation

/// A card of the person's attention, whatever it is made from (A-A01, A-A22).
public struct AttentionCard: Equatable, Sendable {

    public enum Source: String, Sendable, CaseIterable {
        case failedRun = "failed_run", recovery = "recovery_action", blocker = "blocker_attention", budget = "budget_alert"
        case agentError = "agent_error_alert", approval, decision, interaction = "issue_thread_interaction", review
        case productivity = "productivity_review", joinRequest = "join_request"

        // theirs: server/src/services/attention.ts#SOURCE_RANK at dadbc495
        var rank: Int { Self.allCases.firstIndex(of: self) ?? 99 }

        public var label: String {
            switch self {
            case .failedRun: return "Run failure"
            case .recovery: return "Recovery"
            case .blocker: return "Blocked work"
            case .budget: return "Budget"
            case .agentError: return "Agent error"
            case .approval: return "Approval"
            case .decision: return "Decision"
            case .interaction: return "Request"
            case .review: return "Review"
            case .productivity: return "Productivity"
            case .joinRequest: return "Join request"
            }
        }
    }

    // theirs: server/src/services/attention.ts#SEVERITY_RANK at dadbc495
    public enum Severity: Int, Sendable, Comparable {
        case critical, high, medium, low
        public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }

    /// Where it is shown: to a person, to everyone who looks (the company), or to nobody yet.
    public enum Audience: Equatable, Sendable {
        case person(String, reason: String)
        case company
        case pool
        var isPerson: Bool { if case .person = self { return true }; return false }
    }

    public var id: String
    public var source: Source
    public var dedupKey: String
    public var audience: Audience
    public var required = false
    public var activityAt: Date
    public var severity: Severity = .medium
    public var title = ""
    public var identifier: String?
    public var whyNow: String?
    public var detail: String?
    public var obligationKey: String?
    public var obligationLeadId: String?

    public init(id: String, source: Source, dedupKey: String, audience: Audience, activityAt: Date) {
        self.id = id; self.source = source; self.dedupKey = dedupKey; self.audience = audience; self.activityAt = activityAt
    }

    /// The newest first, then the gravest, then by source, then by key.
    // theirs: server/src/services/attention.ts#compareAttentionItems at dadbc495
    public static func before(_ a: AttentionCard, _ b: AttentionCard) -> Bool {
        if a.activityAt != b.activityAt { return a.activityAt > b.activityAt }
        if a.severity != b.severity { return a.severity < b.severity }
        if a.source.rank != b.source.rank { return a.source.rank < b.source.rank }
        return a.dedupKey < b.dedupKey
    }

    public var isEvidence: Bool { obligationLeadId != nil && obligationLeadId != id }
}

/// One obligation, one card (A-A22).
public enum AttentionObligation {

    /// What a card says of the obligation it is part of: `anchor` is the card that makes it real.
    public struct Hint: Equatable, Sendable {
        public var key: String
        public var anchor: Bool
        public init(key: String, anchor: Bool) { self.key = key; self.anchor = anchor }
    }

    // theirs: server/src/services/attention.ts#obligationLeadRank at dadbc495
    static func leadRank(_ card: AttentionCard) -> Int {
        switch card.source {
        case .budget: return 0
        case .approval: return 1
        case .failedRun: return 2
        case .blocker: return card.dedupKey.hasPrefix("blocked-owner:") ? 3 : 4
        default: return 5
        }
    }

    /// The cards with the obligations they are: a lead each, one placement for all its members.
    // theirs: server/src/services/attention.ts#assignAttentionObligations at dadbc495
    public static func assign(_ cards: [AttentionCard], hints: [String: Hint]) -> [AttentionCard] {
        var out = cards
        var groups: [String: (members: [Int], anchored: Bool)] = [:]
        var order: [String] = []
        for (i, card) in cards.enumerated() {
            guard let hint = hints[card.dedupKey] else { continue }
            if groups[hint.key] == nil { order.append(hint.key) }
            groups[hint.key, default: ([], false)].members.append(i)
            if hint.anchor { groups[hint.key]?.anchored = true }
        }
        for key in order {
            guard let group = groups[key], group.anchored, group.members.count >= 2 else { continue }
            let sorted = group.members.sorted { a, b in
                let (l, r) = (cards[a], cards[b])
                return leadRank(l) != leadRank(r) ? leadRank(l) < leadRank(r) : AttentionCard.before(l, r)
            }
            let lead = cards[sorted[0]]
            let evidence = sorted.dropFirst().map { cards[$0] }
            let audience = lead.audience == .company && !lead.required && lead.source != .budget
                ? evidence.first(where: { $0.audience.isPerson })?.audience ?? lead.audience : lead.audience
            for i in group.members {
                out[i].obligationKey = key
                out[i].obligationLeadId = lead.id
                out[i].audience = audience
            }
        }
        return out
    }

    /// Each lead's evidence right after it, in its place; evidence whose lead is not there stays.
    // theirs: server/src/services/attention.ts#keepObligationsTogether at dadbc495
    public static func together(_ cards: [AttentionCard]) -> [AttentionCard] {
        let ids = Set(cards.map(\.id))
        let evidence = Dictionary(grouping: cards.filter(\.isEvidence), by: { $0.obligationLeadId! })
        guard !evidence.isEmpty else { return cards }
        return cards.flatMap { card -> [AttentionCard] in
            if card.isEvidence, ids.contains(card.obligationLeadId!) { return [] }
            return [card] + (evidence[card.id] ?? [])
        }
    }

    public struct Folded: Equatable, Sendable {
        public var cards: [AttentionCard]
        public var evidence: [String: [AttentionCard]]
    }

    /// The cards to show, with the evidence folded into its lead.
    // theirs: ui/src/lib/attention-obligations.ts#foldAttentionObligations at dadbc495
    public static func fold(_ cards: [AttentionCard]) -> Folded {
        let ids = Set(cards.map(\.id))
        var out = Folded(cards: [], evidence: [:])
        for card in cards {
            if card.isEvidence, let lead = card.obligationLeadId, ids.contains(lead) { out.evidence[lead, default: []].append(card) } else { out.cards.append(card) }
        }
        return out
    }

    /// What an evidence card is to its lead.
    // theirs: ui/src/lib/attention-obligations.ts#attentionEvidenceLabel at dadbc495
    public static func label(lead: AttentionCard, evidence: AttentionCard) -> String {
        switch evidence.source {
        case .review: return lead.source == .approval ? "Task waiting on this approval" : "Task in review"
        case .blocker: return lead.source == .failedRun ? "Blocked by this run" : "Blocked work"
        case .failedRun: return "Also failed"
        case .approval where lead.source == .budget: return "Approval this answers"
        default: return evidence.source.label
        }
    }

    /// The one line an evidence card adds.
    // theirs: ui/src/lib/attention-obligations.ts#attentionEvidenceText at dadbc495
    public static func text(_ evidence: AttentionCard) -> (title: String, detail: String?) {
        let title = [evidence.identifier, evidence.title].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " ")
        let detail = evidence.detail ?? evidence.whyNow
        return (title.isEmpty ? evidence.source.label : title, detail == evidence.title ? nil : detail)
    }
}
