// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/heartbeat/issue-monitor-deferral.ts and the monitors of
// server/src/services/heartbeat/scheduling.ts at dadbc495. MIT, Copyright (c) 2025
// Paperclip AI. Changed: an item of the Registro in place of an issue; what a due
// one asks for is said to its caller, and starts nothing. See Ported/PAPERCLIP.md.
import Foundation

/// «Look at this again at six»: one check at a time on an item, that an agent or the
/// person sets (E-M4).
public struct ItemMonitor: Codable, Equatable, Sendable {

    /// What is done when its checks, or its time, are over.
    public enum AtTheEnd: String, Codable, Sendable, CaseIterable {
        case wakeOwner = "wake_owner"
        case raiseProblem = "raise_problem"
        case askPerson = "ask_person"
    }

    public var item: String
    public var project: String
    public var role: String?
    public var nextAt: Date
    public var note: String
    /// The outside thing it looks at, by name; never an address with a key in it.
    public var service: String?
    public var timeoutAt: Date?
    public var maxAttempts: Int?
    public var atTheEnd: AtTheEnd
    public var setBy: String
    public var attempts: Int
    /// Who looks at it now, and since when.
    public var claimedAt: Date?
    public var deferral: MonitorDeferral?

    public init(item: String, project: String, role: String?, nextAt: Date, note: String = "", service: String? = nil, timeoutAt: Date? = nil,
                maxAttempts: Int? = nil, atTheEnd: AtTheEnd = .wakeOwner, setBy: String, attempts: Int = 0, claimedAt: Date? = nil, deferral: MonitorDeferral? = nil) {
        self.item = item; self.project = project; self.role = role; self.nextAt = nextAt; self.note = note; self.service = service
        self.timeoutAt = timeoutAt; self.maxAttempts = maxAttempts; self.atTheEnd = atTheEnd; self.setBy = setBy
        self.attempts = attempts; self.claimedAt = claimedAt; self.deferral = deferral
    }

    /// How long one who took it up and died keeps it from the others.
    public static let claimFor: TimeInterval = 5 * 60
    public static let soonest: TimeInterval = 60
    public static let latest: TimeInterval = 365 * 86_400

    /// Why it cannot be set, or nil.
    public func problem(now: Date) -> String? {
        if item.isEmpty { return "a monitor is of an item" }
        if !nextAt.timeIntervalSince1970.isFinite || nextAt < now.addingTimeInterval(Self.soonest) { return "a check is at least a minute from now" }
        if nextAt > now.addingTimeInterval(Self.latest) { return "a check is within a year" }
        if note.utf8.count > 2000 { return "a note is at most 2000 bytes" }
        if let maxAttempts, !(1...100).contains(maxAttempts) { return "--max is from 1 to 100" }
        if let timeoutAt, timeoutAt < nextAt { return "its end is before its first check" }
        if let service, service.utf8.count > 80 || service.contains("://") || service.contains(where: \.isNewline) { return "a service is a name, and no address" }
        return nil
    }

    public enum Due: Equatable, Sendable {
        case no
        case check
        /// Its checks, or its time, are over.
        case over(reason: String)
    }

    /// - Parameter hold: what stops its project or its role now, and since when.
    // theirs: server/src/services/heartbeat/issue-monitor-deferral.ts#eligibleDeferredMonitorCondition at dadbc495
    public func due(now: Date, hold: MonitorHold? = nil) -> Due {
        if let claimedAt, now.timeIntervalSince(claimedAt) <= Self.claimFor { return .no }
        let timedOut = timeoutAt.map { $0 <= now } ?? false
        if let parked = matching, parked.retryAt == nil, let hold, parked.hold == hold.id, hold.since.timeIntervalSince(parked.holdSince ?? .distantPast) < 1 {
            // Parked until the hold changes; only an end that is not its owner's comes before.
            return timedOut && atTheEnd != .wakeOwner ? .over(reason: "its time is over") : .no
        }
        if timedOut { return .over(reason: "its time is over") }
        if let maxAttempts, attempts >= maxAttempts, nextAt <= now { return .over(reason: "its \(maxAttempts) checks are done") }
        guard nextAt <= now else { return .no }
        if let retryAt = matching?.retryAt, retryAt > now { return .no }
        return .check
    }

    /// Its deferral, when it is of this check and not of one that was replaced.
    // theirs: server/src/services/heartbeat/issue-monitor-deferral.ts#readIssueMonitorDeferral at dadbc495
    var matching: MonitorDeferral? { deferral.flatMap { abs($0.of.timeIntervalSince(nextAt)) < 0.001 ? $0 : nil } }

    /// It could not be looked at now: it stays, and waits longer each time; held, it
    /// is parked until the hold changes.
    public func deferred(reason: String, now: Date, hold: MonitorHold?) -> ItemMonitor {
        var out = self
        out.claimedAt = nil
        out.deferral = MonitorDeferral.next(after: matching, of: nextAt, now: now, timeoutAt: timeoutAt, reason: reason, hold: hold)
        return out
    }

    /// It was looked at: one shot, over unless somebody sets another.
    public func looked() -> ItemMonitor {
        var out = self
        out.attempts += 1
        out.claimedAt = nil
        out.deferral = nil
        return out
    }
}

/// What holds a project or a role: STOP, a pause, a recovery under way.
public struct MonitorHold: Equatable, Sendable {
    public var id: String
    public var since: Date
    public init(id: String, since: Date) {
        self.id = id
        self.since = since
    }
}

/// How often a check was put off, and until when (E-M5).
// theirs: server/src/services/heartbeat/issue-monitor-deferral.ts#IssueMonitorDeferralState at dadbc495
public struct MonitorDeferral: Codable, Equatable, Sendable {
    public var of: Date
    public var count: Int
    /// Nil is parked: until what holds it changes.
    public var retryAt: Date?
    public var hold: String?
    public var holdSince: Date?
    public var reason: String

    public init(of: Date, count: Int, retryAt: Date?, hold: String? = nil, holdSince: Date? = nil, reason: String) {
        self.of = of; self.count = max(0, count); self.retryAt = retryAt; self.hold = hold; self.holdSince = holdSince; self.reason = reason
    }

    public static let base: TimeInterval = 30
    public static let longest: TimeInterval = 60 * 60
    /// Between two diagnostics of one monitor, at least.
    public static let quiet: TimeInterval = 5 * 60

    // theirs: server/src/services/heartbeat/issue-monitor-deferral.ts#issueMonitorDeferralDelayMs at dadbc495
    public static func delay(_ count: Int) -> TimeInterval {
        min(base * pow(2, Double(max(0, min(count - 1, 30)))), longest)
    }

    // theirs: server/src/services/heartbeat/issue-monitor-deferral.ts#buildIssueMonitorDeferralState at dadbc495
    public static func next(after: MonitorDeferral?, of: Date, now: Date, timeoutAt: Date?, reason: String, hold: MonitorHold?) -> MonitorDeferral {
        let count = (after?.count ?? 0) + 1
        if let hold { return MonitorDeferral(of: of, count: count, retryAt: nil, hold: hold.id, holdSince: hold.since, reason: reason) }
        var retryAt = now.addingTimeInterval(delay(count))
        if let timeoutAt, timeoutAt > now, timeoutAt < retryAt { retryAt = timeoutAt }
        return MonitorDeferral(of: of, count: count, retryAt: retryAt, reason: reason)
    }

    /// How long until its next diagnostic may be said.
    public var silence: TimeInterval { retryAt == nil ? Self.quiet : max(Self.quiet, Self.delay(count)) }
}
