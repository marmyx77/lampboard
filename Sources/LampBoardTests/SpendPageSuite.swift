import Foundation
import LampBoardCore
import TestKit

/// What the Usage page says (approved mock 5), read off the mock's own words.
enum SpendPageSuite {

    static let t0 = CrewWordsSuite.t0
    static let clock = CrewWordsSuite.clock
    /// The Monday after `t0`.
    static let monday = Date(timeIntervalSince1970: 1_796_601_600)

    static func card(_ scope: BudgetScope = .role("shop", "qa"), _ amount: Int = 600_000, spent: Int = 600_000, state: String = "reached", metric: BudgetPolicy.Metric = .tokens,
                     window: CostWindow = .week, live: Int = 0, held: Int = 0, known: Bool = true, end: Date? = nil) -> SpendCaps.Card {
        let policy = BudgetPolicy(id: "\(scope.id)|\(metric.rawValue)|\(window.rawValue)", scope: scope, metric: metric, window: window, zone: "UTC", amount: amount)
        return SpendCaps.Card(policy: policy, observed: BudgetObserved(ledger: spent, live: live, held: held, known: known, windowStart: t0, windowEnd: end ?? monday),
                              state: state, suggested: 900_000)
    }

    static func shown(_ c: SpendCaps.Card) -> SpendPage.Card { SpendPage.card(c, now: t0, clock: clock) }

    static func totals(_ tokens: Int, owed: Int = 0, unseen: Int = 0) -> CostTotals {
        var t = CostTotals()
        t.input = tokens; t.owedMicroUsd = owed; t.unseen = unseen; t.events = tokens > 0 ? 1 : 0
        return t
    }

    static let suite = TestSuite("Usage page: what a cap and a line say", [

        TestCase("a cap's card: what it is over, what was spent of what, when it starts again (T-B01, T-B02)") { t in
            var one = card()
            one.incident = "i1"
            let c = shown(one)
            t.expectEqual([c.name, c.kind, c.tag, c.spent, c.of, c.ends], ["qa", "role, shop", "Reached, stopped", "600k", "of 600k tokens a week", "starts again Monday 00:00"])
            t.expectEqual(c.look, .over)
            t.expect(c.asks)
            let coder = shown(card(.role("shop", "coder"), 1_500_000, spent: 1_210_000, state: "warning", live: 40_000, held: 160_000))
            t.expectEqual(coder.tag, "Near")
            t.expectEqual(coder.live, "40k")
            t.expectEqual(coder.held, "120k")
            t.expectEqual(coder.spent, "1.2 M")
            t.expect(abs(coder.fill - 1.21 / 1.5) < 0.001 && abs(coder.reserve - 0.16 / 1.5) < 0.001, "\(coder.fill) \(coder.reserve)")
            t.expectEqual(coder.mark, 0.8)
            t.expectEqual(shown(card(.project("shop"), state: "ok", window: .lifetime, end: CostWindow.never)).ends, "never starts again")
            t.expectEqual(shown(card(.account("claude:default"), 85, spent: 62, state: "ok", metric: .percent, window: .fiveHours)).of, "of 85% of the 5 h limit in 5 h")
            t.expectEqual(shown(card(.account("api"), 40_000_000, spent: 11_000_000, state: "ok", metric: .owed, window: .month)).spent, "11 $")
            // A month starts again on a date, as the mock says it; a week on its day and hour.
            let december = Date(timeIntervalSince1970: 1_796_083_200)  // 1 December, 00:00 UTC
            t.expectEqual(shown(card(.account("api"), 40_000_000, spent: 11_000_000, state: "ok", metric: .owed, window: .month, end: december)).ends, "starts again 1 December")
            var keptMonth = card(window: .month, end: december)
            keptMonth.kept = true
            keptMonth.keptUntil = december
            t.expectEqual(shown(keptMonth).keptWords, "Not asked again for this cap until 1 December.")
        },

        TestCase("off, gone, kept, only telling, not known: each said, none of them a zero (T-B10, T-B16, T-B18)") { t in
            t.expectEqual(shown(card(state: "off")).tag, "Off")
            t.expectEqual(shown(card(state: "closed")).tag, "Left the team")
            t.expectEqual(shown(card(state: "closed")).ends, "never starts again")
            var kept = card()
            kept.kept = true
            kept.keptUntil = monday
            t.expectEqual(shown(kept).tag, "Kept paused")
            t.expectEqual(shown(kept).keptWords, "Not asked again for this cap until Monday 00:00.")
            t.expect(!shown(kept).asks)
            let blind = shown(card(state: "unknown", known: false))
            t.expectEqual(blind.spent, "not known")
            var uncounted = card(state: "ok")
            uncounted.observed.uncounted = 2
            t.expectEqual(shown(uncounted).blind, "2 runs not counted")
        },

        TestCase("a raise must be more than what is spent, and says what goes on (T-B09, T-B11, T-B13)") { t in
            var c = card()
            t.expectEqual(SpendPage.raiseProblem("500", c), "It must be more than what is spent, 600k.")
            t.expectEqual(SpendPage.raiseProblem("600", c), "It must be more than what is spent, 600k.")
            t.expectNil(SpendPage.raiseProblem("900", c))
            t.expectEqual(SpendPage.raiseProblem("", c), "A number.")
            t.expectEqual(SpendPage.raiseProblem("-1", c), "A number.")
            c.stopped = ["Refund test"]
            t.expectEqual(SpendPage.resumes(c), "\u{201C}Refund test\u{201D} goes on, once.")
            c.pausedByYou = true
            t.expectEqual(SpendPage.resumes(c), "\u{201C}Refund test\u{201D} goes on, once. qa stays paused by you until you resume it.")
        },

        TestCase("what a person types is thousands, dollars or a percent, and stands in the field as it was typed") { t in
            t.expectEqual(SpendPage.typed("900", .tokens)?.words, "900000")
            t.expectEqual(SpendPage.typed("1.5M", .tokens)?.words, "1500000")
            t.expectEqual(SpendPage.typed("300k", .tokens)?.words, "300000")
            t.expectEqual(SpendPage.typed("12,50", .owed)?.words, "12.50")
            t.expectEqual(SpendPage.typed("12.5 $", .owed)?.value, 12_500_000)
            t.expectEqual(SpendPage.typed("85%", .percent)?.words, "85")
            for bad in ["", "x", "-3", "101"] { t.expectNil(SpendPage.typed(bad, .percent)?.words, bad) }
            for metric in BudgetPolicy.Metric.allCases {
                let n = metric == .percent ? 85 : 12_500_000
                t.expectEqual(SpendPage.typed(SpendPage.field(n, metric), metric)?.value, n, metric.rawValue)
            }
        },

        TestCase("a change of a cap: zero turns it off, less than what is spent stops now, a wrong number is not saved (T-B16)") { t in
            let c = card(.role("shop", "coder"), 1_500_000, spent: 1_210_000, state: "warning")
            var form = SpendPage.Form(c.policy)
            t.expectEqual(form.amount, "1500")
            t.expectNil(form.says(c)?.text)
            form.amount = "1000"
            t.expectEqual(form.says(c)?.text, "1.2 M is already spent: with this cap it stops now and asks you.")
            form.amount = "0"
            t.expectEqual(form.says(c)?.text, "Zero turns the cap off. Its numbers stay.")
            t.expectEqual(form.words(c.policy.scope)["active"], "off")
            form.amount = "nine"
            t.expectEqual(form.problem(c.policy.scope), "A number, zero or more.")
            form.metric = .percent
            form.amount = "80"
            t.expectNotNil(form.problem(c.policy.scope), "a percent is of an account")
            let new = SpendPage.Form(scope: .account("claude:default"))
            t.expectNil(new.problem(.account("claude:default")))
            t.expectEqual(new.words(.account("claude:default"))["scope"], "account:claude:default")
            t.expect(Set(new.words(.machine).keys).isSubset(of: SpendAsk.capFields))
        },

        TestCase("the link at the column's foot is red only when a cap has stopped something (choice 2)") { t in
            t.expectEqual(SpendPage.link([]).text, "Usage")
            t.expectEqual(SpendPage.link([card(state: "warning")]).red, false)
            t.expectEqual(SpendPage.link([card(), card(state: "ok")]).text, "Usage · 1 stopped")
            var kept = card()
            kept.kept = true
            t.expectEqual(SpendPage.link([kept]).red, false, "kept by the person asks nothing")
            t.expectEqual(SpendPage.ordered([card(state: "off"), card(state: "closed"), card(state: "ok"), card(state: "warning"), card()]).map(\.state),
                          ["reached", "warning", "ok", "off", "closed"])
            t.expectEqual(SpendPage.counts([card(), card(state: "warning")]), "1 stopped, 1 near. Order when several apply: account, project, role. The first one reached stops.")
        },

        TestCase("the lines: tokens, money apart, runs; nothing known is never a zero (T-K07, T-K16)") { t in
            let report = CostReport(range: .init(), zone: "UTC", by: .role, total: totals(1800, unseen: 1),
                                    rows: [.init(key: "shop/coder", model: nil, totals: totals(1_210_000)), .init(key: "shop/photos", model: nil, totals: totals(60_000, owed: 4_100_000)),
                                           .init(key: "shop/qa", model: nil, totals: totals(0, unseen: 2))], waitingRuns: 1, debts: 0)
            let u = SpendUsage(at: t0, report: report, runs: 214, seconds: 31 * 3600, runsBy: ["shop/coder": 31])
            let lines = SpendPage.lines(u, by: .role)
            t.expectEqual(lines.map(\.name), ["coder", "photos", "qa"])
            t.expectEqual(lines.map(\.small), ["shop", "shop", "shop"])
            t.expectEqual(lines.map(\.tokens), ["1.2 M", "60k", "not known"])
            t.expectEqual(lines[1].money, "4.10 $")
            t.expectEqual(lines[0].runs, "31")
            t.expectEqual(lines[0].fraction, 1)
            t.expectEqual(SpendPage.kpis(u).map(\.value), ["at least 1k", "0.00 $", "214", "31 h"])
            t.expectEqual(SpendPage.missing(u), "Not the whole: 1 run with nothing counted.")
            for kind in CostKind.allCases { t.expect(!SpendPage.kind(kind.rawValue).0.isEmpty) }
            t.expectEqual(SpendPage.time(6720), "1 h 52 min")
        },

        TestCase("by task: a task with its sub-tasks once, its time, its parts (T-K09)") { t in
            let task = SpendUsage.Task(item: "i", title: "Checkout retry", cost: ItemCost(items: 3, runs: 7, seconds: 6720, totals: totals(640_000)), parts: [.init(title: "Tests", tokens: 210_000)])
            let u = SpendUsage(at: t0, report: CostReport(range: .init(), zone: "UTC", by: nil, total: totals(640_000), rows: [], waitingRuns: 0, debts: 0), tasks: [task])
            let line = SpendPage.lines(u, by: .item).first
            t.expectEqual(line?.small, "2 sub-tasks, 1 h 52 min")
            t.expectEqual(line?.parts.first?.name, "Tests")
            t.expectEqual(line?.runs, "7")
        },

        TestCase("the days: a round top over the busiest, and which it is") { t in
            let days = [SpendUsage.Day(day: "2026-11-28", tokens: 260_000), .init(day: "2026-11-29", tokens: 980_000)]
            let (top, bars) = SpendPage.bars(days)
            t.expectEqual(top, 1_000_000)
            t.expectEqual(bars.map(\.short), ["28", "29"])
            t.expectEqual(bars[1].long, "29 November")
            t.expectEqual(SpendPage.daysHint(days), "last 2 days, busiest the 29th")
            t.expectEqual(SpendPage.daysHint(days, chosen: "2026-11-28"), "28 November: 260k")
            t.expectEqual(SpendPage.bars([]).top, 1000)
            t.expectEqual(SpendPage.daysHint([.init(day: "2026-11-29", tokens: 0)]), "last 1 days")
        },

        TestCase("what is not counted, why, and what only waits (T-K10)") { t in
            func gap(_ reason: CostQuality.Reason, _ at: Date) -> CostQuality.Gap { .init(id: reason.rawValue, run: "r", project: "shop", role: "coder", at: at, provider: nil, model: "m", reason: reason) }
            let q = CostQuality(events: [gap(.missingPrice, t0 - 60)], runs: [gap(.waitingForReceipt, t0)], moreEvents: false, moreRuns: false)
            let lines = SpendPage.gaps(q, now: t0, clock: clock)
            t.expectEqual(lines.map(\.title), ["coder, today 09:27", "coder, today 09:26"])
            t.expectEqual(lines.map(\.waiting), [true, false])
            t.expectEqual(lines[1].why, "The price list has no price for m.")
        },

        TestCase("two machines' figures are one, with what is missing of both") { t in
            func u(_ tokens: Int, unseen: Int) -> SpendUsage {
                SpendUsage(at: t0, report: CostReport(range: .init(), zone: "UTC", by: .role, total: totals(tokens, unseen: unseen), rows: [.init(key: "shop/coder", model: nil, totals: totals(tokens))],
                                                      waitingRuns: unseen, debts: 0), runs: 2, seconds: 60, runsBy: ["shop/coder": 2], days: [.init(day: "2026-11-29", tokens: tokens)])
            }
            let both = SpendMath.usage([u(100, unseen: 1), u(200, unseen: 0)])
            t.expectEqual(both?.report.total.tokens, 300)
            t.expectEqual(both?.report.total.unseen, 1)
            t.expectEqual(both?.report.rows.count, 1)
            t.expectEqual(both?.runsBy["shop/coder"], 4)
            t.expectEqual(both?.days.first?.tokens, 300)
            t.expectNil(SpendMath.usage([])?.runs)
        },

        TestCase("an ask says what is wrong with it") { t in
            t.expectNil(SpendAsk(.usage, period: "7d", by: .role, zone: "Europe/Rome").problem)
            t.expectNotNil(SpendAsk(.usage, zone: "Nowhere/Else").problem)
            t.expectNotNil(SpendAsk(.set, cap: ["scope": "role:shop/qa", "reserve": "1"]).problem)
            t.expectNotNil(SpendAsk(.set, cap: ["scope": "everything"]).problem)
            t.expectNotNil(SpendAsk(.raise, incident: "i").problem)
            t.expectNotNil(SpendAsk(.fee, account: "a").problem)
            let line = MacNodeLink.encode(MacToNode(spend: SpendAsk(id: "1", .caps), at: t0)) ?? ""
            t.expectEqual(MacNodeLink.decode(MacToNode.self, line)?.spend?.verb, .caps)
            t.expectNil(MacNodeLink.decode(MacToNode.self, line.replacingOccurrences(of: #""verb""#, with: #""only":"x","verb""#)))
        },
    ])
}
