// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/services/inbox-dismissals.ts, the obligation's own key for a personal hide;
// ui/src/lib/attention-obligations.ts `inboxCardMatchesFilters`. MIT, Copyright (c) 2025
// Paperclip AI. Changed: one person, a card's id for its key. See Ported/PAPERCLIP.md.
import Foundation

/// What a hide of a card hides, and what a search of it finds (A-A22).
public enum AttentionHide {

    /// A hide of evidence is a hide of its lead: they go and come back together.
    public static func target(_ card: AttentionCard) -> String { card.obligationLeadId ?? card.id }

    public static func shown(_ cards: [AttentionCard], hidden: Set<String>) -> [AttentionCard] {
        cards.filter { !hidden.contains(target($0)) }
    }

    /// A card matches when it, or any of its evidence, does.
    // theirs: ui/src/lib/attention-obligations.ts#inboxCardMatchesFilters at dadbc495
    public static func matches(_ folded: AttentionObligation.Folded, _ card: AttentionCard, _ query: String) -> Bool {
        let words = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !words.isEmpty else { return true }
        return ([card] + (folded.evidence[card.id] ?? [])).contains { member in
            [member.title, member.identifier ?? "", member.detail ?? "", member.whyNow ?? ""].joined(separator: " ").lowercased().contains(words)
        }
    }
}
