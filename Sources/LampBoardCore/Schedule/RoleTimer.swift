// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/heartbeat/timer-policy.ts, `parseHeartbeatPolicy`,
// `heartbeatTimerPolicyIsWellFormed`, `heartbeatDailyCapFromTotals` and
// `projectTimerHeartbeatSchedule`, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: tokens in place of cents; a person's day is the one of a zone; kept in lampd's state.
// See Ported/PAPERCLIP.md.
import Foundation

/// How often a role wakes by itself, and at most how much in a day. Off until
/// the person says otherwise; one that cannot be read never wakes.
public struct RoleTimer: Codable, Sendable, Equatable {

    /// Nothing looks more often than this.
    public static let floor: TimeInterval = 30
    public static let concurrentDefault = 1, concurrentMost = 50

    public var enabled: Bool
    public var every: Int
    public var wakeOnDemand: Bool
    public var concurrent: Int
    public var skipWhenNothingToDo: Bool
    public var dailyRuns: Int?
    public var dailyTokens: Int?

    public init(enabled: Bool = false, every: Int = 0, wakeOnDemand: Bool = true, concurrent: Int = concurrentDefault, skipWhenNothingToDo: Bool = false,
                dailyRuns: Int? = nil, dailyTokens: Int? = nil) {
        self.enabled = enabled
        self.every = max(0, every)
        self.wakeOnDemand = wakeOnDemand
        self.concurrent = min(Self.concurrentMost, max(1, concurrent))
        self.skipWhenNothingToDo = skipWhenNothingToDo
        self.dailyRuns = dailyRuns
        self.dailyTokens = dailyTokens
    }

    static let switches = ["enabled", "wakeOnDemand", "skipWhenNothingToDo"], numbers = ["every", "concurrent", "dailyRuns", "dailyTokens"]

    /// From JSON somebody wrote; nil when any of it is not what it must be.
    // theirs: server/src/services/heartbeat/timer-policy.ts#heartbeatTimerPolicyIsWellFormed at dadbc495
    public static func read(_ json: Engine.JSON?) -> RoleTimer? {
        guard let json else { return RoleTimer() }
        guard case .object(let o) = json, Set(o.keys).isSubset(of: Set(switches + numbers)) else { return nil }
        var flags: [String: Bool] = [:], counts: [String: Int] = [:]
        for key in switches {
            switch o[key] {
            case nil: continue
            case .bool(let b)?: flags[key] = b
            default: return nil
            }
        }
        for key in numbers {
            switch o[key] {
            case nil, .null?: continue
            case .number(let n)? where n.isFinite && n >= 0 && n < 1e15: counts[key] = Int(n)
            default: return nil
            }
        }
        return RoleTimer(enabled: flags["enabled"] ?? false, every: counts["every"] ?? 0, wakeOnDemand: flags["wakeOnDemand"] ?? true,
                         concurrent: counts["concurrent"] ?? concurrentDefault, skipWhenNothingToDo: flags["skipWhenNothingToDo"] ?? false,
                         dailyRuns: counts["dailyRuns"], dailyTokens: counts["dailyTokens"])
    }

    /// What a role did today.
    public struct Today: Sendable, Equatable {
        public var runs: Int
        public var tokens: Int
        public init(runs: Int = 0, tokens: Int = 0) {
            self.runs = runs
            self.tokens = tokens
        }
    }

    public enum Cap: String, Sendable, Equatable { case runs = "daily_run_limit", tokens = "daily_token_limit" }

    // theirs: server/src/services/heartbeat/timer-policy.ts#heartbeatDailyCapFromTotals at dadbc495
    public func cap(_ today: Today) -> Cap? {
        if let dailyRuns, today.runs >= dailyRuns { return .runs }
        if let dailyTokens, today.tokens >= dailyTokens { return .tokens }
        return nil
    }

    /// When it is next due, or nil: never by itself.
    /// - Parameters:
    ///   - last: when it last woke, or was made.
    ///   - workToDo: whether it has any; nil when nobody looked.
    ///   - tomorrow: when the day it counts in ends.
    // theirs: server/src/services/heartbeat/timer-policy.ts#projectTimerHeartbeatSchedule at dadbc495
    public func due(last: Date, workToDo: Bool?, today: Today, tomorrow: Date) -> Date? {
        guard enabled, every > 0, dailyRuns != 0, dailyTokens != 0 else { return nil }
        if skipWhenNothingToDo, workToDo == false { return nil }
        let at = last.addingTimeInterval(max(Self.floor, Double(every)))
        return cap(today) == nil ? at : max(at, tomorrow)
    }

    /// The day `now` is in, in a zone: where it begins and where it ends.
    public static func day(_ now: Date, zone: TimeZone) -> (start: Date, end: Date) {
        let local = Int(now.timeIntervalSince1970.rounded(.down)) + zone.secondsFromGMT(for: now)
        let today = (local >= 0 ? local : local - 86_399) / 86_400
        func midnight(_ number: Int) -> Date {
            let tick = (try? CronClock(Cron("0 0 * * *"), zone: zone.identifier))?.ticks(CivilDay(number: number)).first
            return Date(timeIntervalSince1970: TimeInterval(tick ?? number * 86_400 - zone.secondsFromGMT(for: now)))
        }
        return (midnight(today), midnight(today + 1))
    }
}
