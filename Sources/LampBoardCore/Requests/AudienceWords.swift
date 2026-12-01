// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// ui/src/lib/interaction-audience.ts `describeResolverAudience`. MIT, Copyright (c) 2025
// Paperclip AI. Changed: one person in the board's place; a request's addressee is always a
// role; no legacy restriction. See Ported/PAPERCLIP.md.
import Foundation

/// «Who may answer» a request, in words (A-U05): from the rule lampd keeps of it, never guessed
/// by an app. Presentation only: lampd's evaluator decides, and every effect asks it again.
public enum AudienceWords {

    public struct Said: Codable, Sendable, Hashable {
        /// Its badge.
        public var label: String
        /// One sentence naming who may answer this one.
        public var summary: String
        /// The same, short, beside the buttons of a row.
        public var short: String
        /// A narrowing the asker did not ask for, in a sentence.
        public var note: String?
        public var isOpen: Bool
    }

    static func label(_ policy: ResolverPolicy) -> String {
        switch policy {
        case .anyone: return "Anyone"
        case .notCreator: return "Anyone except who asked"
        case .humanOnly: return "Only you"
        }
    }

    // theirs: ui/src/lib/interaction-audience.ts#describeResolverAudience at dadbc495
    public static func said(_ snapshot: ResolverPolicy.Snapshot, creator: String? = nil, addressee: String? = nil) -> Said {
        let policy = snapshot.effective
        let to = addressee?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        let who = to ?? "the agent it is addressed to"
        let maker = creator?.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? "the agent that asked"
        let summary = policy == .humanOnly
            ? (to != nil ? "Addressed to \(who). " : "") + "Only you can answer it: no agent can."
            : to != nil ? "Only \(who) or you can answer it."
            : policy == .notCreator ? "Anyone but \(maker) can answer it: you, or another agent."
            : "Anyone can answer it: you, or any agent, the one that asked too."
        let short = policy == .humanOnly
            ? (to != nil ? "Addressed to \(who) · only you" : "Only you can answer")
            : to != nil ? "Only \(who) or you can answer"
            : policy == .notCreator ? "Anyone but \(maker) can answer"
            : "Anyone can answer"
        let note: String? = snapshot.source == .governed
            ? "What it lets be done needs your own leave, so it stays yours whatever it asked."
            : snapshot.source == .cap ? "The project narrowed it from \(label(snapshot.requested)) to \(label(policy))." : nil
        return Said(label: policy != .humanOnly && to != nil ? "Addressed" : label(policy), summary: summary, short: short, note: note,
                    isOpen: policy == .anyone && to == nil)
    }
}
