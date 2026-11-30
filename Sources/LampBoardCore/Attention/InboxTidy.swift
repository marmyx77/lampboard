// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/services/inbox-agent-policy.ts its modes and typed denials;
// server/src/services/decision-retention.ts the archive proposal's manifest. MIT, Copyright
// (c) 2025 Paperclip AI. Changed: disabled by default and with no road to another mode:
// here an agent never tidies the person's Inbox (A-A14, A-A32, D368). See Ported/PAPERCLIP.md.
import Foundation

/// Whether an agent may put away the person's cards. It may not.
public enum InboxTidy {

    public enum Mode: String, Sendable, CaseIterable { case open, allowlist, disabled }

    /// Theirs is open by default. Here it is disabled, and nothing writes another mode.
    public static let mode: Mode = .disabled
    /// At most this many cards in one proposal, when one is ever allowed.
    public static let proposalMost = 50

    // theirs: server/src/services/inbox-agent-policy.ts its typed denials at dadbc495
    public enum Denial: String, Error, Sendable { case disabled = "inbox_agent_policy_disabled", notAllowed = "inbox_agent_not_allowlisted", tooMany = "archive_proposal_too_large", stale = "archive_proposal_stale" }

    /// An agent's archive or proposal: refused, with why.
    public static func ask(role: String, cards: Int, mode: Mode = mode, allowed: Set<String> = []) -> Denial {
        switch mode {
        case .disabled: return .disabled
        case .allowlist where !allowed.contains(role): return .notAllowed
        default: return cards > proposalMost ? .tooMany : .disabled
        }
    }

    /// What a proposal pins of each card: an accepted one archives exactly that, or nothing.
    // theirs: server/src/services/decision-retention.ts the signed manifest at dadbc495
    public static func stillTheSame(pinned: [String: Int], now: [String: Int]) -> [String] {
        pinned.filter { now[$0.key] != $0.value }.map(\.key).sorted()
    }
}
