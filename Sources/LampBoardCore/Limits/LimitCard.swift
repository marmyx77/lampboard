// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/services/attention-provider-limits.ts `providerLimitForHold`,
// `groupProviderLimits`. MIT, Copyright (c) 2025 Paperclip AI. Changed: the episode is the
// item's identity key, so that the Registro itself keeps one; one person, so no audience.
// See Ported/PAPERCLIP.md.
import Foundation

/// One card per account and reset, whoever meets it (E-L5).
public enum LimitCard {

    public enum State: String, Sendable { case scheduled, retryRequested = "retry_requested", needsRetry = "needs_retry" }
    public enum Grouping: String, Sendable { case accountWindow = "account_window", retryChain = "retry_chain" }

    public struct Hold: Equatable, Sendable {
        public var run: String
        /// Nil when nobody knows whose it was.
        public var account: String?
        public var resetsAt: Date?
        public var estimated: Bool
        public var automatic: Bool
        public var requested: Bool
        public init(run: String, account: String?, resetsAt: Date?, estimated: Bool = false, automatic: Bool = false, requested: Bool = false) {
            self.run = run; self.account = account; self.resetsAt = resetsAt
            self.estimated = estimated; self.automatic = automatic; self.requested = requested
        }
    }

    public struct Limit: Equatable, Sendable {
        public var episode: String
        public var grouping: Grouping
        /// As the provider said it; an estimate is none.
        public var resetsAt: Date?
        public var retryAt: Date?
        public var state: State
        public var run: String
    }

    public static let prefix = "executor:quota:"

    // theirs: server/src/services/attention-provider-limits.ts#providerLimitForHold at dadbc495
    public static func of(_ hold: Hold) -> Limit {
        let state: State = hold.requested ? .retryRequested : hold.automatic ? .scheduled : .needsRetry
        let reported = hold.estimated ? nil : hold.resetsAt
        let shared = hold.account != nil && reported != nil
        return Limit(episode: shared ? key(hold.account ?? "", resetsAt: reported) : prefix + "run:" + hold.run,
                     grouping: shared ? .accountWindow : .retryChain, resetsAt: reported,
                     retryAt: state == .scheduled ? hold.resetsAt : nil, state: state, run: hold.run)
    }

    /// The window of an account: what a window's reading says and what the provider's
    /// words say are seconds, or a minute, apart.
    public static func key(_ account: String, resetsAt: Date?) -> String {
        guard let resetsAt else { return prefix + account }
        return prefix + account + "@" + String(Int((resetsAt.timeIntervalSince1970 / 300).rounded()) * 300)
    }

    /// The reset a card's key names; nil for a bare one.
    public static func reset(of key: String) -> Date? {
        guard key.hasPrefix(prefix), let at = key.split(separator: "@").last.flatMap({ Double($0) }), key.contains("@") else { return nil }
        return Date(timeIntervalSince1970: at)
    }

    /// Two readings of one window are this far apart at most, rounding and all.
    public static let tolerance: TimeInterval = 300

    /// The key of the card for a limit, given the cards of the account that are open: the
    /// one of the same reset, read a little apart; else a bare one, which the reset takes
    /// over; else its own (D369).
    public static func resolve(_ account: String, resetsAt: Date?, open: [String]) -> String {
        let mine = open.filter { self.account(of: $0) == account }
        let bare = prefix + account
        guard let resetsAt else { return mine.first ?? bare }
        if let near = mine.first(where: { reset(of: $0).map { abs($0.timeIntervalSince(resetsAt)) <= tolerance } ?? false }) { return near }
        if mine.contains(bare) { return bare }
        return key(account, resetsAt: resetsAt)
    }

    /// The account a card is of; nil for another's.
    public static func account(of key: String) -> String? {
        guard key.hasPrefix(prefix), !key.hasPrefix(prefix + "run:") else { return nil }
        let rest = key.dropFirst(prefix.count)
        return String(rest.lastIndex(of: "@").map { rest[..<$0] } ?? rest)
    }

    /// Which of a card's holds speaks for it: one that needs a hand before one that does not.
    // theirs: server/src/services/attention-provider-limits.ts#groupProviderLimits at dadbc495
    public static func leads(_ limits: [Limit]) -> [String: String] {
        Dictionary(grouping: limits, by: \.episode).mapValues { members in (members.first { $0.state == .needsRetry } ?? members[0]).run }
    }
}
