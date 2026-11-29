import Foundation
import LampBoardCore
import TestKit

/// A role's own clock (E-W21), by rule.
enum TimerPolicySuite {

    private static let t0 = Date(timeIntervalSince1970: 1_800_000_000)   // 2027-01-15 08:00 UTC
    private static let end = TimerPolicy.day(t0).end
    private static func due(_ p: TimerPolicy, last: Date = t0 - 100, work: Bool = true, runs: Int = 0, cost: Int = 0, now: Date = t0) -> Date? {
        p.due(last: last, hasWork: work, cap: p.cap(runs: runs, microUsd: cost), now: now)
    }

    static let suite = TestSuite("A role's own clock", [
        // theirs: server/src/__tests__/agent-timer-deadlines.test.ts › agent timer deadlines › derives a real interval deadline from the last checked heartbeat
        TestCase("due an interval after its last look") { t in t.expectEqual(due(.init(enabled: true, every: 900)), t0 - 100 + 900) },
        // theirs: server/src/__tests__/agent-timer-deadlines.test.ts › agent timer deadlines › is quiet for inactive timer policy %j
        TestCase("quiet when it is off, has no interval, or a cap of nothing") { t in
            for p in [TimerPolicy.off, .init(enabled: false, every: 900), .init(enabled: true), .init(enabled: true, every: -5), .init(enabled: true, every: 900, dailyRuns: 0),
                      .init(enabled: true, every: 900, dailyMicroUsd: 0)] { t.expectEqual(due(p), nil, "\(p)") }
        },
        // theirs: server/src/__tests__/agent-timer-deadlines.test.ts › agent timer deadlines › uses the next UTC day for a reached daily run cap, and no deadline for a zero cap
        TestCase("the day's runs reached: the next day; a cap of none: never") { t in
            t.expectEqual(due(.init(enabled: true, every: 900, dailyRuns: 3), runs: 3), end)
            t.expectEqual(due(.init(enabled: true, every: 900, dailyRuns: 3), runs: 2), t0 + 800)
            t.expectEqual(due(.init(enabled: true, every: 900, dailyRuns: 0), runs: 3), nil)
        },
        // theirs: server/src/__tests__/agent-timer-deadlines.test.ts › agent timer deadlines › defers a reached daily cost cap until UTC midnight
        TestCase("the day's money reached: the next day") { t in
            t.expectEqual(due(.init(enabled: true, every: 900, dailyMicroUsd: 500), cost: 500), end)
            t.expectEqual(due(.init(enabled: true, every: 900, dailyMicroUsd: 500), cost: 499), t0 + 800)
        },
        // theirs: server/src/__tests__/agent-timer-deadlines.test.ts › agent timer deadlines › rearms before midnight when an accounting correction lowers today's cost
        TestCase("a correction that lowers what was spent moves it back") { t in
            let p = TimerPolicy(enabled: true, every: 900, dailyMicroUsd: 500)
            t.expectEqual([due(p, cost: 600), due(p, cost: 400)], [end, t0 + 800])
        },
        // theirs: server/src/__tests__/agent-timer-deadlines.test.ts › agent timer deadlines › keeps a zero cost cap quiet even when today's positive run cap was also reached
        TestCase("a cap of no money is never, whatever else is reached") { t in t.expectEqual(due(.init(enabled: true, every: 900, dailyRuns: 1, dailyMicroUsd: 0), runs: 5), nil) },
        // theirs: server/src/__tests__/agent-timer-deadlines.test.ts › agent timer deadlines › moves the deadline back from midnight when suppression releases a counted run claim
        TestCase("a run given back to the day moves it back") { t in
            let p = TimerPolicy(enabled: true, every: 900, dailyRuns: 1)
            t.expectEqual([due(p, runs: 1), due(p, runs: 0)], [end, t0 + 800])
        },
        TestCase("only with work, when that is asked; an interval past midnight stays; the floor; a day is UTC's whatever the clock does") { t in
            t.expectEqual(due(.init(enabled: true, every: 900, onlyWithWork: true), work: false), nil)
            t.expectEqual(due(.init(enabled: true, every: 900, onlyWithWork: true)), t0 + 800)
            t.expectEqual(due(.init(enabled: true, every: 86400 * 3, dailyRuns: 1), runs: 1), t0 - 100 + 86400 * 3)
            t.expectEqual(due(.init(enabled: true, every: 5)), t0 - 100 + 60)
            // Europe/Rome's hour that happens twice, and the one that does not: the day is still twenty-four hours.
            for at in [1_792_886_400.0, 1_774_742_400.0] {
                let d = TimerPolicy.day(Date(timeIntervalSince1970: at))
                t.expectEqual(d.end.timeIntervalSince(d.start), 86400)
            }
        },
    ])
}
