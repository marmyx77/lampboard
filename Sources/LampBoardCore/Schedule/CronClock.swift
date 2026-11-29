// Follows Paperclip's `nextCronTickInTimeZone` (server/src/services/routines.ts at dadbc495,
// MIT, Copyright (c) 2025 Paperclip AI) in what it answers, not in how: theirs tries every
// minute of five years through a formatter. See Ported/PAPERCLIP.md.
import Foundation

/// A day of the calendar, with no clock and no zone (Howard Hinnant's civil
/// days: whole numbers, so no formatter is asked for a date).
struct CivilDay: Equatable {
    var year: Int
    var month: Int
    var day: Int
    /// Days since 1 January 1970.
    let number: Int

    init(number: Int) {
        self.number = number
        let z = number + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        day = doy - (153 * mp + 2) / 5 + 1
        month = mp < 10 ? mp + 3 : mp - 9
        year = yoe + era * 400 + (month <= 2 ? 1 : 0)
    }

    /// 0 is Sunday.
    var weekday: Int { ((number + 4) % 7 + 7) % 7 }

    /// How many days its month has.
    var monthLength: Int {
        switch month {
        case 4, 6, 9, 11: return 30
        case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        default: return 31
        }
    }

    var firstOfNextMonth: CivilDay { CivilDay(number: number + monthLength - day + 1) }
}

/// The instants of a cron in a zone.
public struct CronClock {
    public let cron: Cron
    public let zone: TimeZone
    /// What a zone is asked, and nothing else is asked of it: the seconds it is ahead at an instant.
    private let ahead: (Int) -> Int

    /// How far ahead a tick is looked for: an impossible date ends the search.
    public static let years = 5

    public init(_ cron: Cron, zone name: String) throws {
        self.cron = cron
        guard let zone = Self.zone(name) else { throw Cron.Problem.zone(name) }
        self.zone = zone
        ahead = { zone.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval($0))) }
    }

    /// For a case: what is asked of the zone goes by `ahead`, which may count it.
    public init(_ cron: Cron, zone: TimeZone, ahead: @escaping (Int) -> Int) {
        self.cron = cron
        self.zone = zone
        self.ahead = ahead
    }

    /// A zone by its name; an abbreviation Foundation would guess is refused.
    public static func zone(_ name: String) -> TimeZone? {
        guard name.range(of: #"^(UTC|GMT|[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)+)\z"#, options: .regularExpression) != nil else { return nil }
        return TimeZone(identifier: name)
    }

    /// The next tick after an instant, or nil when there is none within the search.
    public func next(after: Date) throws -> Date? {
        var walk = try CronWalk(self, after: after)
        return walk.next()
    }

    /// Up to `count` ticks after an instant.
    public func next(_ count: Int, after: Date) throws -> [Date] {
        var walk = try CronWalk(self, after: after)
        var out: [Date] = []
        while out.count < count, let tick = walk.next() { out.append(tick) }
        return out
    }

    private func offset(_ epoch: Int) -> Int { ahead(epoch) }

    /// The instants a wall clock shows `wall` (seconds of the local civil time,
    /// counted as if it were UTC): none in an hour the clocks skip, two in an
    /// hour that comes twice, in order.
    func instants(wall: Int) -> [Int] {
        let offsets = Set([offset(wall - 86_400), offset(wall + 86_400)])
        return offsets.map { wall - $0 }.filter { offset($0) == wall - $0 }.sorted()
    }

    /// The instant the clocks jump over `wall`.
    func afterGap(wall: Int) -> Int {
        let before = offset(wall - 86_400), after = offset(wall + 86_400)
        var low = wall - max(before, after), high = wall - min(before, after)
        let old = offset(low)
        while high - low > 1 {
            let middle = (low + high) / 2
            if offset(middle) == old { low = middle } else { high = middle }
        }
        return high
    }

    /// A day's ticks, in order, each once.
    func ticks(_ day: CivilDay) -> [Int] {
        let midnight = day.number * 86_400
        var out: Set<Int> = []
        for hour in cron.hours {
            for minute in cron.minutes {
                let wall = midnight + hour * 3600 + minute * 60
                let found = instants(wall: wall)
                if cron.everyHour {
                    out.formUnion(found)
                } else {
                    // By the wall clock: once a day, and an hour that is skipped
                    // runs as soon as the clocks have jumped (D225).
                    out.insert(found.first ?? afterGap(wall: wall))
                }
            }
        }
        return out.sorted()
    }

    func today(_ epoch: Int) -> Int {
        let local = epoch + offset(epoch)
        return local >= 0 ? local / 86_400 : (local - 86_399) / 86_400
    }
}

/// The ticks one after the other: each day is worked out once, however many
/// ticks it has and however many are asked.
public struct CronWalk {
    /// Days looked at.
    public private(set) var days = 0

    private let clock: CronClock
    private var day: CivilDay
    private let last: Int
    private var pending: ArraySlice<Int> = []
    private var after: Int

    public init(_ clock: CronClock, after: Date) throws {
        let seconds = after.timeIntervalSince1970
        guard seconds.isFinite, abs(seconds) < 1e11 else { throw Cron.Problem.date }
        self.clock = clock
        self.after = Int(seconds.rounded(.down))
        // The day before too: a tick the clocks skipped at midnight falls on the next.
        let first = clock.today(self.after) - 1
        day = CivilDay(number: first)
        last = first + 366 * CronClock.years
    }

    public mutating func next() -> Date? {
        while true {
            while let tick = pending.popFirst() {
                guard tick > after else { continue }
                after = tick
                return Date(timeIntervalSince1970: TimeInterval(tick))
            }
            guard day.number <= last else { return nil }
            days += 1
            if !clock.cron.months.contains(day.month) {
                day = day.firstOfNextMonth
                continue
            }
            if clock.cron.matches(day) {
                pending = clock.ticks(day)[...]
            }
            day = CivilDay(number: day.number + 1)
        }
    }
}
