import Foundation
import LampBoardCore
import TestKit

/// Schedules (R02, R04, R27): the five fields, the next tick in a zone, what a
/// change of the clocks does, and the ticks missed while nothing ran.
enum CronSuite {

    static let iso: ISO8601DateFormatter = ISO8601DateFormatter()
    static func at(_ s: String) -> Date { iso.date(from: s)! }
    static func said(_ d: Date?) -> String? { d.map { iso.string(from: $0) } }
    static func fires(_ cron: String, _ count: Int, after: String, zone: String = "UTC") -> [String] {
        guard let clock = try? CronClock(Cron(cron), zone: zone), let ticks = try? clock.next(count, after: at(after)) else { return ["?"] }
        return ticks.map { iso.string(from: $0) }
    }
    static func missed(_ cron: String, due: String, now: String, catchUp: Schedule.CatchUp = .each, suppressed: Bool = false) -> (Int, String?) {
        let s = Schedule(cron: cron, zone: "UTC", catchUp: catchUp)
        guard let m = try? MissedTicks.after(s, due: at(due), now: at(now), suppressed: suppressed) else { return (-1, nil) }
        return (m.runs, said(m.next))
    }

    static let suite = TestSuite("Schedules", [

        // MARK: ui/src/lib/cron-fires.test.ts (Paperclip, MIT)

        TestCase("cron-fires :5 parses a standard 5-field expression") { t in
            let parsed = try? Cron("0 14 * * 1-5")
            t.expectEqual(parsed?.minutes, [0])
            t.expectEqual(parsed?.hours, [14])
            t.expectEqual(parsed?.daysOfWeek, [1, 2, 3, 4, 5])
        },
        TestCase("cron-fires :13 returns null for malformed expressions") { t in
            for bad in ["not a cron", "0 14 * *", "", "   "] { t.expectNotNil(Cron.problem(bad), bad) }
        },
        TestCase("cron-fires :22 computes the next N daily fires in UTC") { t in
            t.expectEqual(fires("0 14 * * *", 3, after: "2026-06-09T10:00:00Z"),
                          ["2026-06-09T14:00:00Z", "2026-06-10T14:00:00Z", "2026-06-11T14:00:00Z"])
        },
        TestCase("cron-fires :32 skips weekends for a weekday schedule") { t in
            t.expectEqual(fires("0 14 * * 1-5", 2, after: "2026-06-12T15:00:00Z"), ["2026-06-15T14:00:00Z", "2026-06-16T14:00:00Z"])
        },
        TestCase("cron-fires :42 uses OR semantics when day-of-month and day-of-week are both restricted") { t in
            t.expectEqual(fires("0 9 15 * 5", 3, after: "2026-06-09T10:00:00Z"),
                          ["2026-06-12T09:00:00Z", "2026-06-15T09:00:00Z", "2026-06-19T09:00:00Z"])
            // A field written out in full is not a restriction: `1-31` with a weekday is the weekday alone.
            t.expectEqual(fires("0 9 1-31 * 5", 2, after: "2026-06-09T10:00:00Z"), ["2026-06-12T09:00:00Z", "2026-06-19T09:00:00Z"])
        },
        TestCase("cron-fires :52 interprets cron fields in the trigger timezone") { t in
            t.expectEqual(fires("0 14 * * *", 1, after: "2026-06-09T10:00:00Z", zone: "America/New_York"), ["2026-06-09T18:00:00Z"])
        },
        TestCase("cron-fires :59 returns an empty list for an unparseable expression") { t in
            t.expectNotNil(Cron.problem("garbage"))
            t.expectEqual(fires("0 14 * * *", 0, after: "2026-06-09T10:00:00Z"), [])
        },

        // MARK: server/src/services/routines-formatter-cache.test.ts

        TestCase("formatter-cache :10 :23 a sparse schedule is found by its date, not by its minutes") { t in
            t.expectEqual(fires("0 12 1 1 *", 1, after: "2020-01-01T12:00:00Z"), ["2021-01-01T12:00:00Z"])
            // Theirs counts parses and formats. Here a search of five years that ends in nothing is the budget: it
            // visits months, not minutes (2.6 million of them a search in theirs).
            let start = Date()
            for _ in 0..<50 { t.expectEqual(fires("0 12 31 2 *", 1, after: "2020-01-01T12:00:00Z"), []) }
            t.expect(Date().timeIntervalSince(start) < 2, "fifty impossible schedules took \(Date().timeIntervalSince(start)) s")
        },
        TestCase("formatter-cache :36 rejects invalid search dates in every zone") { t in
            for zone in ["UTC", "America/New_York"] {
                let clock = try? CronClock(Cron("0 12 1 1 *"), zone: zone)
                t.expectNotNil(clock)
                for bad in [Double.nan, .infinity, -.infinity, 1e300] {
                    t.expectThrows(Cron.Problem.date) { _ = try clock?.next(after: Date(timeIntervalSince1970: bad)) }
                }
            }
        },
        TestCase("formatter-cache :41 computes the next occurrence of a sparse monthly cron correctly") { t in
            t.expectEqual(fires("30 6 1 * *", 1, after: "2026-06-02T00:00:00Z", zone: "America/New_York"), ["2026-07-01T10:30:00Z"])
        },
        TestCase("formatter-cache :52 a month's search in a zone, and two hundred of them, stay under a second") { t in
            t.expectEqual(fires("0 12 1 * *", 1, after: "2026-06-01T12:01:00Z", zone: "Pacific/Kiritimati"), ["2026-06-30T22:00:00Z"])
            let start = Date()
            for _ in 0..<200 { _ = fires("0 12 1 * *", 1, after: "2026-06-01T12:01:00Z", zone: "Pacific/Kiritimati") }
            t.expect(Date().timeIntervalSince(start) < 1, "two hundred took \(Date().timeIntervalSince(start)) s")
        },

        // MARK: routine-trigger-patch.test.ts, routines-service.test.ts

        TestCase("routine-trigger-patch :34 preserves an existing schedule timezone when saving edits") { t in
            t.expectEqual(Schedule.edited(zone: "UTC", cron: "0 10 * * *", label: "Daily label edit", fallbackZone: "America/Chicago"),
                          Schedule(cron: "0 10 * * *", zone: "UTC", label: "Daily label edit"))
        },
        TestCase("routine-trigger-patch :53 falls back to the local timezone when a schedule has none") { t in
            t.expectEqual(Schedule.edited(zone: nil, cron: " 15 9 * * 1-5 ", label: "", fallbackZone: "America/Chicago"),
                          Schedule(cron: "15 9 * * 1-5", zone: "America/Chicago", label: nil))
        },
        TestCase("routines-service :1537 persists custom schedule cron expressions exactly") { t in
            let s = Schedule(cron: "0 8-18/2 * * 1-5", zone: "UTC", label: "Business hours")
            let back = (try? JSONEncoder().encode(s)).flatMap { try? JSONDecoder().decode(Schedule.self, from: $0) }
            t.expectEqual(back, s)
            t.expectEqual(try? back?.clock().cron.expression, "0 8-18/2 * * 1-5")
            t.expectEqual(fires("0 8-18/2 * * 1-5", 6, after: "2026-06-12T09:00:00Z"),
                          ["10", "12", "14", "16", "18"].map { "2026-06-12T\($0):00:00Z" } + ["2026-06-15T08:00:00Z"])
        },

        // MARK: the refusals, each by name

        TestCase("cron.ts: every refusal names its field and its reason") { t in
            for (cron, why) in [
                ("60 * * * *", "Value 60 out of range [0–59] for cron minute field"),
                ("* 24 * * *", "Value 24 out of range [0–23] for cron hour field"),
                ("* * 0 * *", "Value 0 out of range [1–31] for cron day of month field"),
                ("* * * 13 *", "Value 13 out of range [1–12] for cron month field"),
                ("* * * * 7", "Value 7 out of range [0–6] for cron day of week field"),
                ("1,,2 * * * *", "Empty element in cron minute field"),
                ("*/0 * * * *", "Invalid step \"0\" in cron minute field"),
                ("*/x * * * *", "Invalid step \"x\" in cron minute field"),
                ("x/5 * * * *", "Invalid start \"x\" in cron minute field"),
                ("9-5 * * * *", "Invalid range 9-5 in cron minute field (start > end)"),
                ("1-2-3 * * * *", "Invalid range \"1-2-3\" in cron minute field"),
                ("5x * * * *", "Invalid value \"5x\" in cron minute field"),
                ("-1 * * * *", "Invalid range \"-1\" in cron minute field"),
                ("0 0 * *", "Cron expression must have exactly 5 fields, got 4: \"0 0 * *\""),
                ("", "Cron expression must not be empty"),
            ] { t.expectEqual(Cron.problem(cron), why) }
            t.expectEqual((try? Cron("5/20,1-9/4 * ? * ?"))?.minutes, [1, 5, 9, 25, 45])
        },
        TestCase("cron: a zone that is not one is refused, an abbreviation included") { t in
            for bad in ["", "Nowhere/City", "CET", "GMT+3"] {
                t.expectThrows(Cron.Problem.zone(bad)) { _ = try CronClock(Cron("* * * * *"), zone: bad) }
            }
            for good in ["UTC", "GMT", "Europe/Rome", "Etc/GMT-5"] { t.expectNoThrow { _ = try CronClock(Cron("* * * * *"), zone: good) } }
        },

        // MARK: when the clocks change (D225)

        TestCase("DST: the hour the clocks skip runs once, as soon as they have jumped") { t in
            // Europe/Rome, 29 March 2026: 02:00 becomes 03:00, at 01:00Z.
            t.expectEqual(fires("30 2 * * *", 3, after: "2026-03-28T00:00:00Z", zone: "Europe/Rome"),
                          ["2026-03-28T01:30:00Z", "2026-03-29T01:00:00Z", "2026-03-30T00:30:00Z"])
            t.expectEqual(fires("0,15,30 2 29 3 *", 2, after: "2026-03-28T00:00:00Z", zone: "Europe/Rome"),
                          ["2026-03-29T01:00:00Z", "2027-03-29T00:00:00Z"])
            // A quarter of an hour on every hour is elapsed time: nothing is added, nothing is lost.
            t.expectEqual(fires("*/30 * * * *", 4, after: "2026-03-29T00:15:00Z", zone: "Europe/Rome"),
                          ["2026-03-29T00:30:00Z", "2026-03-29T01:00:00Z", "2026-03-29T01:30:00Z", "2026-03-29T02:00:00Z"])
        },
        TestCase("DST: the hour that comes twice runs once, the first time; every hour runs both") { t in
            // Europe/Rome, 25 October 2026: 03:00 becomes 02:00, at 01:00Z.
            t.expectEqual(fires("30 2 * * *", 2, after: "2026-10-24T12:00:00Z", zone: "Europe/Rome"),
                          ["2026-10-25T00:30:00Z", "2026-10-26T01:30:00Z"])
            t.expectEqual(fires("0 * * * *", 4, after: "2026-10-24T23:30:00Z", zone: "Europe/Rome"),
                          ["2026-10-25T00:00:00Z", "2026-10-25T01:00:00Z", "2026-10-25T02:00:00Z", "2026-10-25T03:00:00Z"])
            // Asked in the middle of the second one, the daily one does not run again.
            t.expectEqual(fires("30 2 * * *", 1, after: "2026-10-25T01:10:00Z", zone: "Europe/Rome"), ["2026-10-26T01:30:00Z"])
        },
        TestCase("DST: half-hour changes, a midnight that is skipped, a day that never was") { t in
            // Lord Howe moves by thirty minutes: 02:00 becomes 02:30 on 4 October 2026 (15:30Z the day before).
            t.expectEqual(fires("15 2 4 10 *", 1, after: "2026-10-01T00:00:00Z", zone: "Australia/Lord_Howe"), ["2026-10-03T15:30:00Z"])
            // Beirut's clocks jump at midnight on 29 March 2026: 00:00 becomes 01:00, at 22:00Z.
            t.expectEqual(fires("0 0 29 3 *", 1, after: "2026-03-28T00:00:00Z", zone: "Asia/Beirut"), ["2026-03-28T22:00:00Z"])
            // Samoa had no 30 December 2011: the day's run is the first moment of the 31st.
            t.expectEqual(fires("0 9 30 12 *", 1, after: "2011-12-29T00:00:00Z", zone: "Pacific/Apia"), ["2011-12-30T10:00:00Z"])
        },
        TestCase("cron: a leap day, a minute asked at its own instant, and the end of the search") { t in
            t.expectEqual(fires("0 0 29 2 *", 1, after: "2026-06-01T00:00:00Z"), ["2028-02-29T00:00:00Z"])
            t.expectEqual(fires("0 14 * * *", 1, after: "2026-06-09T14:00:00Z"), ["2026-06-10T14:00:00Z"])
            t.expectEqual(fires("0 14 * * *", 1, after: "2026-06-09T13:59:59Z"), ["2026-06-09T14:00:00Z"])
            t.expectEqual(fires("0 0 29 2 *", 1, after: "2096-03-01T00:00:00Z"), [])
            t.expectEqual(fires("59 23 31 12 *", 1, after: "1969-06-01T00:00:00Z"), ["1969-12-31T23:59:00Z"])
        },

        // MARK: routines-service.test.ts, the catch-up

        TestCase("routines-service :3193 coalesces multiple missed sub-hourly ticks into one catch-up run") { t in
            let m = missed("*/10 * * * *", due: "2026-07-16T00:00:00Z", now: "2026-07-16T01:05:00Z")
            t.expectEqual(m.0, 1)
            t.expectEqual(m.1, "2026-07-16T01:10:00Z")
        },
        TestCase("routines-service :3217 continues replaying each missed hourly tick") { t in
            let m = missed("0 * * * *", due: "2026-07-16T00:00:00Z", now: "2026-07-16T02:30:00Z")
            t.expectEqual(m.0, 3)
            t.expectEqual(m.1, "2026-07-16T03:00:00Z")
        },
        TestCase("routines-service :3242 continues replaying missed ticks for daily schedules with multiple minute values") { t in
            let m = missed("0,30 9 * * *", due: "2026-07-14T09:00:00Z", now: "2026-07-15T10:00:00Z")
            t.expectEqual(m.0, 4)
            t.expectEqual(m.1, "2026-07-16T09:00:00Z")
        },
        TestCase("routines-service :3267 coalesces sub-hourly schedules restricted to weekdays") { t in
            let m = missed("*/10 * * * 1-5", due: "2026-07-13T00:00:00Z", now: "2026-07-13T01:05:00Z")
            t.expectEqual(m.0, 1)
            t.expectEqual(m.1, "2026-07-13T01:10:00Z")
        },
        TestCase("catch-up: the default runs once and waits for the next; not due, nothing; paused, nothing is replayed") { t in
            var m = missed("0 * * * *", due: "2026-07-16T00:00:00Z", now: "2026-07-18T02:30:00Z", catchUp: .skip)
            t.expectEqual(m.0, 1)
            t.expectEqual(m.1, "2026-07-18T03:00:00Z")
            m = missed("0 * * * *", due: "2026-07-16T03:00:00Z", now: "2026-07-16T02:30:00Z")
            t.expectEqual(m.0, 0)
            t.expectEqual(m.1, "2026-07-16T03:00:00Z")
            m = missed("0 * * * *", due: "2026-07-16T00:00:00Z", now: "2026-07-18T02:30:00Z", suppressed: true)
            t.expectEqual(m.0, 1)
            t.expectEqual(m.1, "2026-07-18T03:00:00Z")
        },
        TestCase("catch-up: the cap is 25, and the tick after it is still to come") { t in
            let m = missed("0 * * * *", due: "2026-07-16T00:00:00Z", now: "2026-07-18T02:30:00Z")
            t.expectEqual(m.0, 25)
            t.expectEqual(m.1, "2026-07-17T01:00:00Z")
        },
    ])
}
