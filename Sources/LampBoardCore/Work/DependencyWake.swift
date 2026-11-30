// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495:
// server/src/services/issue-dependency-wakeups.ts (`buildIssueBlockersResolvedWakeStateKey`,
// `shouldWakeOnRestoredBlockedDependency`), server/src/services/recovery/
// dependency-wake-circuit-breaker.ts and the limits of server/src/services/recovery/
// blocker-stall-wakeups.ts. MIT, Copyright (c) 2025 Paperclip AI. Changed: one form of the
// key, for no store here has an older one; the cycle is the moment the piece of work was
// said to wait. See Ported/PAPERCLIP.md.
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// A piece of work that waited for others, when they have ended (E-W16).
public enum DependencyWake {

    /// Looked at in one pass, the longest waiting first.
    public static let candidates = 500

    static func digest(_ lines: [String]) -> String {
        String(SHA256.hash(data: Data(lines.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined().prefix(32))
    }

    static func cycle(_ at: Date?) -> String { at.map(WakeKey.stamp) ?? "none" }

    /// One ready state is one key: the piece of work, all it waited for, and the time it
    /// began to wait. The same state seen again is the same wake; another cycle is another.
    // theirs: server/src/services/issue-dependency-wakeups.ts#buildIssueBlockersResolvedWakeStateKey at dadbc495
    public static func key(_ item: String, blockers: [String], blockedAt: Date?) -> String {
        let all = Array(Set(blockers.filter { !$0.isEmpty })).sorted()
        return WakeKey.dependency(item, state: "\(all.count):\(digest([all.joined(separator: ","), cycle(blockedAt)]))")
    }

    /// The same of a piece of work whose parts have all ended (E-W17).
    /// - Parameter parts: each part and how it stands, with when it ended.
    public static func key(parent: String, parts: [(item: String, state: WorkState, at: Date?)]) -> String {
        let lines = parts.map { "\($0.item) \($0.state.rawValue) \(cycle($0.at))" }.sorted()
        return "children:\(parent):\(lines.count):\(digest(lines))"
    }

    /// Who said that a piece of work waits.
    public struct Restored: Sendable {
        public var before: WorkState
        public var after: WorkState
        public var ownerBefore: String?
        public var ownerAfter: String?
        public var edited: Bool
        /// The role that said it; nil for the person.
        public var by: String?
        public init(before: WorkState, after: WorkState, ownerBefore: String?, ownerAfter: String?, edited: Bool, by: String?) {
            self.before = before; self.after = after; self.ownerBefore = ownerBefore; self.ownerAfter = ownerAfter; self.edited = edited; self.by = by
        }
    }

    /// Whether one said to wait, when all it waits for has ended, wakes its role at once. A
    /// role that says so of its own work waits for something that is not in the graph: woken
    /// straight back it would say it again, for ever.
    // theirs: server/src/services/issue-dependency-wakeups.ts#shouldWakeOnRestoredBlockedDependency at dadbc495
    public static func wakes(_ r: Restored) -> Bool {
        guard r.after == .blocked, let owner = r.ownerAfter else { return false }
        let changed = r.ownerBefore != owner
        if r.before == .blocked, !r.edited, !changed { return false }
        return !(r.by == owner && !changed)
    }

    /// The backstop's own look at one that waits and is ready: not one its own role said to
    /// wait, unless something moved after it said so.
    public static func heals(owner: String, blockedBy: String?, blockedAt: Date?, changedAt: Date?) -> Bool {
        guard blockedBy == owner, let blockedAt else { return true }
        return changedAt.map { $0 > blockedAt } ?? false
    }

    /// Whether the checkout of a piece of work wakes whoever it is checked out for (E-W15).
    // theirs: server/src/routes/issues-checkout-wakeup.ts#shouldWakeAssigneeOnCheckout at dadbc495
    public static func wakesOnCheckout(byRole actor: String?, isRole: Bool, owner: String, run: String?) -> Bool {
        guard isRole, let actor, actor == owner, run != nil else { return true }
        return false
    }
}

/// A wake whose run always fails is asked later and later (E-W19): never given up, for the
/// cause may be mended by somebody else.
public enum DependencyBreaker {

    public static let base: TimeInterval = 60
    public static let factor = 5.0
    public static let most: TimeInterval = 24 * 3600
    /// Failed this many times in a row, it is said.
    public static let reported = 3
    public static let sample = 12

    public struct Run: Equatable, Sendable {
        public var id: String
        public var state: RunState
        public var endedAt: Date?
        public init(id: String, state: RunState, endedAt: Date?) { self.id = id; self.state = state; self.endedAt = endedAt }
    }

    public enum Verdict: Equatable, Sendable {
        case closed(failures: Int)
        case backoff(failures: Int, until: Date)
        public var failures: Int { switch self { case .closed(let n), .backoff(let n, _): return n } }
    }

    // theirs: server/src/services/recovery/dependency-wake-circuit-breaker.ts#dependencyWakeBackoffMs at dadbc495
    public static func wait(_ failures: Int) -> TimeInterval {
        guard failures > 0 else { return 0 }
        return min(base * pow(factor, Double(min(failures - 1, 16))), most)
    }

    /// - Parameter changed: the last moment anything it waits for changed: only what was
    ///   tried against that counts.
    // theirs: server/src/services/recovery/dependency-wake-circuit-breaker.ts#decideDependencyWakeCircuit at dadbc495
    public static func decide(_ runs: [Run], changed: Date?, now: Date) -> Verdict {
        var seen: Set<String> = [], failures = 0, last: Date?
        for run in runs.sorted(by: { ($0.endedAt ?? .distantPast) > ($1.endedAt ?? .distantPast) }) {
            guard seen.insert(run.id).inserted, let ended = run.endedAt else { continue }
            if let changed, ended <= changed { break }
            if run.state == .interrupted { continue }
            guard run.state == .failed || run.state == .timedOut else { break }
            failures += 1
            last = last ?? ended
        }
        guard let last, failures > 0 else { return .closed(failures: failures) }
        let until = last.addingTimeInterval(wait(failures))
        return until > now ? .backoff(failures: failures, until: until) : .closed(failures: failures)
    }
}

/// Who waits for a piece of work that is itself stuck on the person (E-W18).
public enum StallWake {
    public static let stalls = 200
    public static let waiters = 100
    /// Not delivered this many times, it is not tried again for that stall.
    public static let failures = 3
    public static let again: TimeInterval = 600

    /// One stall and one who waits are one wake; tried again after a delivery that failed.
    public static func key(_ item: String, since: Date?, waiter: String, attempt: Int = 0) -> String {
        "stall:\(item):\(DependencyWake.cycle(since)):\(waiter)" + (attempt > 0 ? "#\(attempt)" : "")
    }
}
