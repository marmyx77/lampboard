// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/issue-rewake-throttle.ts at dadbc495. MIT, Copyright (c) 2025
// Paperclip AI. Changed: the actor is a kind of LampBoard's; progress is what the
// Registro and the store say a run left (`RunEnd`), read by the caller. See
// Ported/PAPERCLIP.md.
import Foundation

/// A wake that only says how things stand is slowed after runs that moved nothing
/// (E-W20). One that brings something, the person's, and what follows a failed run
/// always pass.
public enum RewakeThrottle {

    public static let threshold = 2
    public static let baseCooldown: TimeInterval = 120
    public static let maxCooldown: TimeInterval = 30 * 60
    /// Only runs newer than this feed the streak.
    public static let lookback: TimeInterval = 6 * 3600
    public static let sample = 8

    public enum Actor: String, Codable, Sendable, CaseIterable { case person, role, lampd, adapter }

    /// Whether a wake is of the kind that may be slowed at all.
    /// - Parameters:
    ///   - reason: nil for one asked with no reason.
    ///   - comment: it carries somebody's words.
    ///   - resume: said to take the work up again: the person's alone counts.
    // theirs: server/src/services/issue-rewake-throttle.ts#isThrottleCandidateIssueRewake at dadbc495
    public static func applies(reason: WakeReason?, comment: Bool = false, by actor: Actor, freshSession: Bool = false, resume: Bool = false) -> Bool {
        if freshSession { return false }
        if resume, actor != .role { return false }
        if comment { return actor == .role }
        guard let reason else { return true }
        return reason.isThrottled
    }

    /// A run that ended, newest end first.
    public struct Sample: Equatable, Sendable {
        public var id: String
        public var succeeded: Bool
        public var finishedAt: Date?
        /// It left something anybody can see: an item, a note, a product, a continuation.
        public var progress: Bool
        public init(id: String, succeeded: Bool, finishedAt: Date?, progress: Bool) {
            self.id = id
            self.succeeded = succeeded
            self.finishedAt = finishedAt
            self.progress = progress
        }
    }

    public enum Decision: Equatable, Sendable {
        case go(streak: Int)
        case wait(streak: Int, cooldown: TimeInterval, until: Date)
    }

    // theirs: server/src/services/issue-rewake-throttle.ts#computeIssueRewakeCooldownMs at dadbc495
    public static func cooldown(streak: Int) -> TimeInterval {
        let doublings = max(0, streak - threshold)
        // The exponent is bounded, so that an absurd streak is not infinity.
        return min(baseCooldown * pow(2, Double(min(doublings, 16))), maxCooldown)
    }

    /// Consecutive runs, newest first, that succeeded and moved nothing. A failed one
    /// breaks it: what follows is recovery.
    public static func streak(_ runs: [Sample], now: Date) -> Int {
        var n = 0
        for run in runs.prefix(sample) {
            guard run.succeeded, let ended = run.finishedAt, now.timeIntervalSince(ended) <= lookback, !run.progress else { break }
            n += 1
        }
        return n
    }

    /// - Parameter newInput: something came since the newest run ended, from outside it.
    // theirs: server/src/services/issue-rewake-throttle.ts#evaluateIssueRewakeThrottle at dadbc495
    public static func decide(_ runs: [Sample], newInput: Bool, now: Date) -> Decision {
        guard let last = runs.first else { return .go(streak: 0) }
        if newInput { return .go(streak: 0) }
        let n = streak(runs, now: now)
        guard n >= threshold, let ended = last.finishedAt else { return .go(streak: n) }
        let wait = cooldown(streak: n)
        let until = ended.addingTimeInterval(wait)
        return now < until ? .wait(streak: n, cooldown: wait, until: until) : .go(streak: n)
    }
}
