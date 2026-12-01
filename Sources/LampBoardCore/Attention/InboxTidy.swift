// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/services/inbox-agent-policy.ts (the modes, open as it comes) and
// server/src/services/authorization.ts (`inbox:manage`, its typed denials and their words);
// server/src/services/decision-retention.ts and decisions.ts (the archive proposal: at most fifty,
// each pinned, all or nothing). MIT, Copyright (c) 2025 Paperclip AI. Changed: one person; an agent
// is a role of a project (`project/role`) or a conversation of the person's account; their low-trust
// agent is ours that nothing says whose it is. See Ported/PAPERCLIP.md.
import Foundation

/// Whether an agent may put away the person's cards, and how (D420, which takes the place of D368).
public enum InboxTidy {

    public enum Mode: String, Codable, Sendable, CaseIterable { case open, allowlist, disabled }

    /// The person's word, kept by lampd: an agent reads it and never writes it.
    public struct Policy: Codable, Sendable, Equatable {
        public var mode: Mode
        /// `project/role`, only in an allowlist.
        public var allowed: [String]

        // theirs: server/src/services/inbox-agent-policy.ts#update at dadbc495
        public init(mode: Mode, allowed: [String] = []) {
            self.mode = mode
            self.allowed = mode == .allowlist ? Array(Set(allowed.map(\.trimmed).filter { !$0.isEmpty })).sorted() : []
        }

        /// Theirs is open when the person said nothing, and so is ours.
        public static let standard = Policy(mode: .open)

        /// As the person reads it.
        public var words: String {
            switch mode {
            case .open: return "Any agent may put your cards away. Each says why, and comes back when it changes."
            case .allowlist: return allowed.isEmpty ? "Only the agents you name may put your cards away: none is named."
                : "Only \(allowed.joined(separator: ", ")) may put your cards away."
            case .disabled: return "No agent puts your cards away. An agent may still propose it, and you choose."
            }
        }

        public var json: String { (try? String(decoding: JSONEncoder.sorted.encode(self), as: UTF8.self)) ?? #"{"mode":"open","allowed":[]}"# }

        /// What was kept; the standard one where nothing, or nothing readable, was.
        public static func read(_ text: String?) -> Policy {
            guard let text, let read = try? JSONDecoder().decode(Policy.self, from: Data(text.utf8)) else { return .standard }
            return Policy(mode: read.mode, allowed: read.allowed)
        }
    }

    /// Who asks, as lampd tells it.
    public enum Agent: Equatable, Sendable {
        /// A role of a team, `project/role`.
        case role(String)
        /// A conversation of the person's account that is no role's.
        case conversation
        /// An agent's program of which nothing says whose it is: theirs would say low trust.
        case unknown

        /// As a card's history names it.
        public var name: String {
            switch self {
            case .role(let key): return key
            case .conversation: return "a conversation"
            case .unknown: return "an agent"
            }
        }
    }

    // theirs: server/src/services/authorization.ts (inbox_management_disabled, inbox_agent_not_allowed) at dadbc495
    public enum Denial: String, Error, Sendable, CaseIterable {
        case disabled = "inbox_management_disabled"
        case notAllowed = "inbox_agent_not_allowed"
        case tooMany = "archive_proposal_too_large"
        case empty = "archive_proposal_empty"
        case stale = "archive_proposal_stale"
        case notOffered = "archive_selection_not_offered"
        case notOpen = "inbox_card_not_open"
        case away = "inbox_card_already_archived"
        case notAway = "inbox_card_not_archived"
        case kept = "inbox_card_kept_by_person"
        case another = "inbox_card_of_another_project"

        /// Their words where they have them; ours where they do not.
        public var words: String {
            switch self {
            case .disabled: return "This person has turned off agent management of their inbox."
            case .notAllowed: return "This agent is not on the list of agents this person allows to manage their inbox."
            case .tooMany: return "An archive proposal names at most \(InboxTidy.proposalMost) cards."
            case .empty: return "An archive proposal names at least one card, each with its reason."
            case .stale: return "A card changed since it was proposed: nothing was put away."
            case .notOffered: return "Only the cards that were proposed can be chosen."
            case .notOpen: return "The card is closed: there is nothing to put away."
            case .away: return "The card is put away already."
            case .notAway: return "The card is not put away."
            case .kept: return "The person said to keep this card: no agent puts it away."
            case .another: return "The card is of another project: a run puts away its own project's."
            }
        }

        /// The line an agent reads: the code first, then why.
        public var line: String { "\(rawValue): \(words)" }
    }

    /// At most this many cards in one proposal.
    public static let proposalMost = 50
    /// What counts a proposal's acceptance.
    public static let ruleKey = "attention.bulk_archive"
    /// The input that carries the cards the person left out of a proposal.
    public static let leftOut = "keep"
    /// The two options of a proposal.
    public static let archiveOption = "archive", keepOption = "keep"

    // theirs: server/src/services/authorization.ts#decide (inbox:manage) at dadbc495
    /// May this agent put away the person's cards by itself, under this policy? Nil: it may.
    public static func refusal(_ agent: Agent, under policy: Policy) -> Denial? {
        switch policy.mode {
        case .disabled: return .disabled
        case .allowlist:
            guard case .role(let key) = agent, policy.allowed.contains(key) else { return .notAllowed }
            return nil
        case .open:
            // Theirs refuses a low-trust agent whatever the mode.
            return agent == .unknown ? .notAllowed : nil
        }
    }

    /// Why a card is not one an agent puts away, or nil.
    public static func refusal(card entry: RegistroState.Entry) -> Denial? {
        guard entry.isOpen else { return .notOpen }
        if entry.archive != nil { return .away }
        if entry.keptAt != nil { return .kept }
        return nil
    }

    /// What a proposal pins of each card: an accepted one archives exactly that set, or nothing.
    // theirs: server/src/services/decision-retention.ts#archiveReviewedManifest at dadbc495
    public static func stillTheSame(pinned: [String: Int], now: [String: Int]) -> [String] {
        pinned.filter { now[$0.key] != $0.value }.map(\.key).sorted()
    }
}

extension JSONEncoder {
    /// Keys in order, so that the same value is the same text.
    static var sorted: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}
