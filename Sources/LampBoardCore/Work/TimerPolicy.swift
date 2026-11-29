// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495:
// server/src/services/heartbeat/timer-policy.ts (`parseHeartbeatPolicy`,
// `heartbeatDailyCapFromTotals`, `projectTimerHeartbeatSchedule`). MIT, Copyright (c) 2025
// Paperclip AI. Changed: one name for each knob; money in millionths of a dollar; how many
// runs of a role at once is the engine's (E-Q3), not the timer's. See Ported/PAPERCLIP.md.
import Foundation

/// When a role looks by itself at what there is (E-W21): off until the person says how often.
public struct TimerPolicy: Codable, Equatable, Sendable {
    public var enabled: Bool
    /// Seconds between two looks.
    public var every: Int
    public var onDemand: Bool
    /// Only with work of its own to be done or in progress.
    public var onlyWithWork: Bool
    /// Of a day, in UTC. Zero is never.
    public var dailyRuns: Int?
    public var dailyMicroUsd: Int?

    public init(enabled: Bool = false, every: Int = 0, onDemand: Bool = true, onlyWithWork: Bool = false, dailyRuns: Int? = nil, dailyMicroUsd: Int? = nil) {
        self.enabled = enabled; self.every = max(0, every); self.onDemand = onDemand; self.onlyWithWork = onlyWithWork
        self.dailyRuns = dailyRuns.map { max(0, $0) }; self.dailyMicroUsd = dailyMicroUsd.map { max(0, $0) }
    }

    public static let off = TimerPolicy()

    /// A look is never sooner than this after the one before, whatever is asked.
    public static let least = 60

    /// Nothing of it is ever due.
    public var isQuiet: Bool { !enabled || every <= 0 || dailyRuns == 0 || dailyMicroUsd == 0 }

    public enum Cap: String, Equatable, Sendable {
        case runs = "daily_run_limit", cost = "daily_cost_limit"
    }

    /// The cap of the day that is reached.
    // theirs: server/src/services/heartbeat/timer-policy.ts#heartbeatDailyCapFromTotals at dadbc495
    public func cap(runs: Int, microUsd: Int) -> Cap? {
        if let dailyRuns, runs >= dailyRuns { return .runs }
        if let dailyMicroUsd, microUsd >= dailyMicroUsd { return .cost }
        return nil
    }

    /// The day `now` is in, in UTC.
    // theirs: server/src/services/heartbeat/timer-policy.ts#currentUtcDayWindow at dadbc495
    public static func day(_ now: Date) -> (start: Date, end: Date) {
        let start = (now.timeIntervalSince1970 / 86400).rounded(.down) * 86400
        return (Date(timeIntervalSince1970: start), Date(timeIntervalSince1970: start + 86400))
    }

    /// When the next look is due; nil for never as things stand.
    /// - Parameters:
    ///   - last: its last look, or its last run's end, whichever is later; else when it was set.
    ///   - hasWork: asked only where the policy asks it.
    // theirs: server/src/services/heartbeat/timer-policy.ts#projectTimerHeartbeatSchedule at dadbc495
    public func due(last: Date, hasWork: Bool, cap: Cap?, now: Date) -> Date? {
        guard !isQuiet else { return nil }
        if onlyWithWork && !hasWork { return nil }
        let at = last.addingTimeInterval(Double(max(every, Self.least)))
        return cap == nil ? at : max(at, Self.day(now).end)
    }
}
