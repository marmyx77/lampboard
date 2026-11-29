// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/routines.ts, the catch-up of `tickScheduledTriggers` and
// `isSubHourlyCronExpression`, and ui/src/lib/routine-trigger-patch.ts, at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: pure, with no trigger and no claim; a tick not due yet dispatches nothing.
// See Ported/PAPERCLIP.md.
import Foundation

/// A schedule as it is kept: the expression as it was written, and its zone.
public struct Schedule: Codable, Sendable, Equatable {
    /// What happens to the ticks that passed while this machine slept.
    public enum CatchUp: String, Codable, Sendable, CaseIterable {
        /// They are skipped: one run, at the next tick reached. The default.
        case skip
        /// Each is run, up to a cap; a schedule of more than one an hour runs once.
        case each
    }

    public var cron: String
    public var zone: String
    public var label: String?
    public var catchUp: CatchUp

    public init(cron: String, zone: String, label: String? = nil, catchUp: CatchUp = .skip) {
        self.cron = cron
        self.zone = zone
        self.label = label
        self.catchUp = catchUp
    }

    public func clock() throws -> CronClock { try CronClock(Cron(cron), zone: zone) }

    /// An edit from a sheet: the zone stays the one it has; without one, the
    /// sheet's own.
    public static func edited(zone: String?, cron: String, label: String, fallbackZone: String) -> Schedule {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return Schedule(cron: cron.trimmingCharacters(in: .whitespacesAndNewlines), zone: zone ?? fallbackZone,
                        label: name.isEmpty ? nil : name)
    }
}

/// How many runs a tick that has come due is worth, and the tick after.
public struct MissedTicks: Sendable, Equatable {
    public static let cap = 25

    public var runs: Int
    /// The next tick to wait for: claimed before anything runs.
    public var next: Date?

    /// - Parameters:
    ///   - due: the tick that was being waited for.
    ///   - suppressed: the project is paused: the tick is claimed, and nothing
    ///     missed is run when it goes on.
    public static func after(_ schedule: Schedule, due: Date, now: Date, suppressed: Bool = false) throws -> MissedTicks {
        let clock = try schedule.clock()
        guard due <= now else { return MissedTicks(runs: 0, next: due) }
        guard schedule.catchUp == .each, !suppressed, try !subHourly(clock, after: now) else {
            return MissedTicks(runs: 1, next: try clock.next(after: now))
        }
        var walk = try CronWalk(clock, after: due)
        var runs = 1
        var next = walk.next()
        while let tick = next, tick <= now, runs < cap {
            runs += 1
            next = walk.next()
        }
        return MissedTicks(runs: runs, next: next)
    }

    /// More than one tick an hour, on a day it runs: more than 24 in the day
    /// that starts at its next tick.
    public static func subHourly(_ clock: CronClock, after: Date) throws -> Bool {
        var walk = try CronWalk(clock, after: after)
        guard let first = walk.next() else { return false }
        let end = first.addingTimeInterval(86_400)
        var count = 1
        while count <= 24 {
            guard let tick = walk.next(), tick < end else { return false }
            count += 1
        }
        return true
    }
}
