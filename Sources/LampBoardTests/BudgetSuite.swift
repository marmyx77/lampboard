import Foundation
import LampBoardCore
import TestKit

/// The caps, pure: what refuses, what warns, what opens and closes an incident,
/// what goes on after a raise.
enum BudgetSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let start = t0.addingTimeInterval(-1000), end = t0.addingTimeInterval(1000)

    static func policy(_ amount: Int = 100, scope: BudgetScope = .role("shop", "ceo"), metric: BudgetPolicy.Metric = .tokens, window: CostWindow = .week,
                       warn: Int = 80, hard: Bool = true, notify: Bool = true, unpriced: BudgetPolicy.Unpriced = .block, active: Bool = true, closed: Bool = false) -> BudgetPolicy {
        BudgetPolicy(id: "p", scope: scope, metric: metric, window: window, zone: "Europe/Rome", amount: amount, warnPercent: warn, hardStop: hard, notify: notify,
                     unpriced: unpriced, isActive: active, closed: closed)
    }

    static func seen(_ ledger: Int, live: Int = 0, held: Int = 0, unpriced: Int = 0, uncounted: Int = 0, known: Bool = true) -> BudgetObserved {
        BudgetObserved(ledger: ledger, live: live, held: held, unpriced: unpriced, uncounted: uncounted, known: known, windowStart: start, windowEnd: end)
    }

    static func incident(_ threshold: BudgetIncident.Threshold, _ state: BudgetIncident.State, limit: Int = 100, from: Date = start, to: Date = end, id: String = "i") -> BudgetIncident {
        BudgetIncident(id: id, policy: "p", threshold: threshold, state: state, amountLimit: limit, observed: 100, windowStart: from, windowEnd: to)
    }

    static func plan(_ p: BudgetPolicy, _ o: BudgetObserved, _ incidents: [BudgetIncident] = []) -> [BudgetIncident.Action] {
        BudgetIncident.plan(p, o, incidents: incidents, now: t0)
    }

    static let suite = TestSuite("budgets", [

        TestCase("a scope says its name and reads it back; what is no scope is none") { t in
            for scope in [BudgetScope.machine, .account("claude:work"), .project("shop"), .role("shop", "ceo")] { t.expectEqual(BudgetScope(scope.id), scope, scope.id) }
            t.expectEqual(BudgetScope("account:claude:work")?.account, "claude:work")
            t.expectEqual(BudgetScope("role:acme/shop/ceo"), .role("acme/shop", "ceo"))
            for odd in ["", "machine:x", "role:shop", "role:shop/", "role:/ceo", "project:", "team:shop", "role:"] { t.expectNil(BudgetScope(odd), odd) }
            let work = BudgetWork(project: "shop", role: "ceo", account: "claude:default")
            func covers(_ s: BudgetScope, _ w: BudgetWork = work) -> Bool { s.covers(w) }
            t.expectEqual([covers(.machine), covers(.account("claude:default")), covers(.project("shop")), covers(.role("shop", "ceo"))], [true, true, true, true])
            t.expectEqual([covers(.account("claude:work")), covers(.project("other")), covers(.role("shop", "cto")), covers(.role("other", "ceo"))], [false, false, false, false])
            t.expect(!covers(.role("shop", "ceo"), BudgetWork(project: "shop", role: nil, account: "a")), "work of no role")
            t.expect(!covers(.project("shop"), BudgetWork(project: nil, role: nil, account: "a")), "work of no project")
        },
        TestCase("a policy that cannot be is refused with a sentence") { t in
            t.expectNil(policy().problem)
            t.expectNil(policy(0).problem, "zero is off")
            t.expectNil(policy(100, scope: .account("a"), metric: .percent, window: .fiveHours).problem)
            t.expectNil(policy(100, scope: .account("a"), metric: .percent, window: .sevenDays).problem)
            let odd: [BudgetPolicy] = [policy(-1), policy(1_000_000_000_000_001), policy(warn: 0), policy(warn: 101), policy(window: .day),
                                       policy(50, scope: .account("a"), metric: .percent, window: .week), policy(50, metric: .percent, window: .fiveHours),
                                       policy(101, scope: .account("a"), metric: .percent, window: .sevenDays)]
            for p in odd { t.expectNotNil(p.problem, "\(p.amount) \(p.metric) \(p.window) \(p.warnPercent)") }
            var zone = policy(); zone.zone = "Mars/Base"
            t.expectNotNil(zone.problem)
            var reserve = policy(); reserve.reservation = -1
            t.expectNotNil(reserve.problem)
        },
        TestCase("the warning is at the first whole unit past its percent, and never at the cap; off, it says nothing (budgets.ts :249)") { t in
            t.expectEqual(policy(100).warnAt, 80)
            t.expectEqual(policy(101).warnAt, 81)
            t.expectEqual(policy(3, warn: 50).warnAt, 2)
            t.expectEqual(policy(100, warn: 75).warnAt, 75)
            let p = policy()
            t.expectEqual([79, 80, 99, 100, 101].map { p.warns(seen($0)) }, [false, true, true, false, false])
            t.expect(p.warns(seen(70, live: 10)), "what goes on counts")
            t.expectEqual([policy(notify: false), policy(active: false), policy(0), policy(closed: true)].map { $0.warns(seen(90)) }, [false, false, false, false])
            t.expect(policy(hard: false).warns(seen(200)), "with no stop it only ever warns")
            t.expect(!p.warns(seen(90, known: false)), "unknown")
        },
        TestCase("the cap is reached at it, live and ledger together; off, unknown or with no stop it is not (budgets.ts :256)") { t in
            let p = policy()
            t.expectEqual([99, 100, 101].map { p.reached(seen($0)) }, [false, true, true])
            t.expectEqual([p.reached(seen(40, live: 59)), p.reached(seen(40, live: 60))], [false, true])
            t.expect(!p.reached(seen(0, held: 500)), "what is held is not spent")
            t.expect(!p.reached(seen(50, uncounted: 9)), "what is not counted gates nothing")
            t.expectEqual([policy(hard: false), policy(active: false), policy(0), policy(closed: true)].map { $0.reached(seen(500)) }, [false, false, false, false])
            t.expect(!p.reached(seen(500, known: false)), "unknown is not reached")
        },
        TestCase("usage with no price blocks a cap in dollars unless the person lets it; never one in tokens (T-B14)") { t in
            for metric in [BudgetPolicy.Metric.owed, .worth] {
                t.expect(policy(metric: metric).reached(seen(0, unpriced: 1)), "\(metric)")
                t.expect(!policy(metric: metric).reached(seen(0)), "\(metric)")
                t.expect(!policy(metric: metric, unpriced: .allow).reached(seen(0, unpriced: 1)), "\(metric) allowed")
                t.expect(policy(metric: metric).refusal(seen(0, unpriced: 1))?.contains("no price") == true, "\(metric) says why")
                t.expect(policy(metric: metric).refusal(seen(100, unpriced: 1))?.contains("reached its cap") == true, "\(metric) reached says that")
            }
            t.expect(!policy().reached(seen(0, unpriced: 1)), "tokens need no price")
            t.expect(!policy(hard: false).reached(seen(0, unpriced: 1)), "no stop, no block")
        },
        TestCase("new work: refused at the cap and when what is left is held; a hold refuses nobody already admitted (budget-enforcement-scoping :103)") { t in
            // theirs: server/src/__tests__/budget-enforcement-scoping.test.ts › counts the maximum of a reservation and live spend once at final dispatch
            let p = policy()
            t.expectNil(p.refusal(seen(99)))
            t.expectNotNil(p.refusal(seen(100)))
            t.expectNil(p.refusal(seen(0, held: 60), reserve: 40))
            t.expectNotNil(p.refusal(seen(0, held: 60), reserve: 41))
            t.expectNotNil(p.refusal(seen(40, held: 60)), "with no reservation it needs some room")
            t.expectNil(p.refusal(seen(39, held: 60)))
            t.expectNil(p.refusal(seen(40, held: 60), admitted: true), "admitted goes on")
            t.expectNotNil(p.refusal(seen(100), admitted: true), "not past the cap")
            t.expectNil(policy(hard: false).refusal(seen(500, held: 500), reserve: 5))
            t.expectNil(policy(90, scope: .account("a"), metric: .percent, window: .fiveHours).refusal(seen(50, held: 500), reserve: 70), "a percent holds nothing")
            t.expectEqual(p.refusal(seen(0), reserve: 200), "it may spend 200 tokens, and 100 tokens is left of shop/ceo's cap of 100 tokens", "nothing holds it: its own budget is too much")
            t.expectEqual(p.refusal(seen(0, held: 60), reserve: 41), "what is left of shop/ceo's cap (100 tokens) is held by runs that go on")
            t.expectEqual(p.refusal(seen(100)), "shop/ceo reached its cap: 100 tokens of 100 tokens over this week")
        },
        TestCase("a raise offers half as much again, past what was spent, in round figures") { t in
            t.expectEqual(policy(100).suggested(seen(100)), 150)
            t.expectEqual(policy(100).suggested(seen(1000)), 1300, "1250 up to two figures")
            t.expectEqual(policy(1).suggested(seen(1)), 2)
            t.expectEqual(policy(90, scope: .account("a"), metric: .percent, window: .fiveHours).suggested(seen(95)), 100)
            t.expectEqual(policy(50, scope: .account("a"), metric: .percent, window: .fiveHours).suggested(seen(52)), 62)
            for spent in [1, 7, 99, 101, 12_345, 99_999_999] { t.expect(policy(50).suggested(seen(spent)) > spent, "\(spent)") }
        },
        TestCase("budgets-service :260 one warning a window, then one stop; the warning closes when the cap is reached") { t in
            // theirs: server/src/__tests__/budgets-service.test.ts › raises one soft incident per window before hard-stopping and preserving safe local audit details
            let p = policy()
            t.expectEqual(plan(p, seen(79)), [])
            t.expectEqual(plan(p, seen(80)), [.open(.soft)])
            t.expectEqual(plan(p, seen(90), [incident(.soft, .open)]), [])
            t.expectEqual(plan(p, seen(100), [incident(.soft, .open)]), [.resolve("i"), .open(.hard)])
            t.expectEqual(plan(p, seen(125), [incident(.hard, .open)]), [])
            t.expectEqual(plan(p, seen(79), [incident(.soft, .resolved)]), [])
            t.expectEqual(plan(p, seen(85), [incident(.soft, .resolved)]), [], "said once in this window")
            t.expectEqual(plan(policy(106), seen(85), [incident(.soft, .resolved)]), [.open(.soft)], "another cap says it again")
            t.expectEqual(plan(p, seen(85), [incident(.soft, .resolved, from: start - 5000, to: start)]), [.open(.soft)], "another window too")
            t.expectEqual(plan(p, seen(85), [incident(.soft, .dismissed)]), [], "the person put it away")
        },
        TestCase("budgets-service :236 an obsolete incident closes: the window ended, the cap was raised, put off, corrected down") { t in
            // theirs: server/src/__tests__/budgets-service.test.ts › resolves an obsolete %s incident even when the scope no longer has a budget hold
            for threshold in [BudgetIncident.Threshold.hard, .soft] {
                let spent = threshold == .hard ? 100 : 85
                t.expectEqual(plan(policy(), seen(10), [incident(threshold, .open)]), [.resolve("i")], "\(threshold) corrected")
                t.expectEqual(plan(policy(500), seen(spent), [incident(threshold, .open)]), [.resolve("i")], "\(threshold) raised")
                t.expectEqual(plan(policy(active: false), seen(spent), [incident(threshold, .open)]), [.resolve("i")], "\(threshold) off")
                t.expectEqual(plan(policy(), seen(spent), [incident(threshold, .open, from: start - 9, to: start)]), [.resolve("i"), .open(threshold)], "\(threshold) of a window that ended, and reached in this one")
                t.expectEqual(plan(policy(), seen(0), [incident(threshold, .open, from: start - 9, to: start)]), [.resolve("i")], "\(threshold) of a window that ended")
            }
            t.expectEqual(plan(policy(notify: false), seen(85), [incident(.soft, .open)]), [.resolve("i")])
            t.expectEqual(plan(policy(), seen(500, known: false), [incident(.hard, .open)]), [], "unknown closes nothing")
            t.expectEqual(plan(policy(), seen(0, known: false), []), [])
            t.expectEqual(plan(policy(0), seen(0, known: false), [incident(.hard, .open)]), [.resolve("i")], "off, it holds nothing, read or not")
            func json(_ o: BudgetObserved) -> [String: Any] { ((try? JSONSerialization.jsonObject(with: JSONEncoder().encode(o))) as? [String: Any]) ?? [:] }
            t.expect(json(seen(0, known: false))["ledger"] is NSNull && json(seen(0))["ledger"] as? Int == 0, "null, never zero")
            let back = try? JSONDecoder().decode(BudgetObserved.self, from: JSONEncoder().encode(seen(5, live: 6, held: 7, unpriced: 8, uncounted: 9)))
            t.expectEqual(back, seen(5, live: 6, held: 7, unpriced: 8, uncounted: 9))
        },
        TestCase("kept stopped: the same cap in the same window does not ask again; another cap or another window does (T-B10)") { t in
            let kept = incident(.hard, .dismissed)
            t.expectEqual(plan(policy(), seen(120), [kept]), [])
            t.expectEqual(plan(policy(110), seen(120), [kept]), [.open(.hard)])
            t.expectEqual(plan(policy(), seen(120), [incident(.hard, .dismissed, from: start - 9, to: start)]), [.open(.hard)])
            t.expectEqual(plan(policy(), seen(120), [incident(.hard, .resolved)]), [.open(.hard)], "a raise that was not enough asks again")
        },
        TestCase("a rolling window: an open incident stands while the cap is reached; «keep» holds for one span") { t in
            let p = policy(window: .fiveHours)
            t.expectEqual(plan(p, seen(100), [incident(.hard, .open, to: t0 - 1)]), [])
            t.expectEqual(plan(p, seen(99), [incident(.hard, .open, to: t0 + 1)]), [.open(.soft), .resolve("i")])
            t.expectEqual(plan(p, seen(100), [incident(.hard, .dismissed, to: t0 + 1)]), [])
            t.expectEqual(plan(p, seen(100), [incident(.hard, .dismissed, to: t0)]), [.open(.hard)])
            t.expectEqual(plan(p, seen(85), [incident(.soft, .resolved, to: t0 + 1)]), [])
            t.expectEqual(plan(p, seen(85), [incident(.soft, .resolved, to: t0)]), [.open(.soft)])
        },
        TestCase("going on: once, not what a person stopped, not what a person paused, not what ended otherwise (budget-resume-continuation)") { t in
            // theirs: server/src/services/budget-resume-continuation.test.ts › continues a queued run that admission cancelled for this budget
            // theirs: server/src/services/budget-resume-continuation.test.ts › does not continue a run a person stopped after the resume claimed it
            // theirs: server/src/services/budget-resume-continuation.test.ts › never claims a run a person stopped
            // theirs: server/src/services/budget-resume-continuation.test.ts › waits for a paused agent to resume before filing its Retry
            // theirs: server/src/services/budget-resume-continuation.test.ts › does not continue %s
            // theirs: server/src/services/budget-resume-continuation.test.ts › abandons a claim whose run finished before its stop landed
            // theirs: server/src/services/budget-resume-continuation.test.ts › continues a run whose stop was still being delivered when the board resumed
            func next(_ run: RunState? = .failed, byPerson: Bool = false, parked: Bool = true, later: Bool = false, holds: [Engine.RoleHold] = [], capped: Bool = false, role: RoleState? = nil) -> BudgetStop.Next {
                BudgetStop.next(.init(run: run, byPerson: byPerson, parkedHere: parked, laterRun: later, holds: holds, capped: capped, role: role))
            }
            t.expectEqual(next(), .resume)
            t.expectEqual(next(nil), .resume, ":258 what never started")
            t.expectEqual(next(.cancelled), .resume)
            t.expectEqual(next(.timedOut), .resume)
            t.expectEqual(BudgetStop.next(.init(run: .failed, parkedHere: false, starting: true)), .wait("its start is not told yet"))
            t.expectEqual(BudgetStop.next(.init(run: .failed, byPerson: true, starting: true)), .abandon("stopped_by_person"))
            t.expectEqual(next(byPerson: true), .abandon("stopped_by_person"), ":220 :348")
            t.expectEqual(next(.running, byPerson: true), .abandon("stopped_by_person"), "said before its stop lands")
            t.expectEqual(next(holds: [.manual]), .wait("held: manual"), ":312 a raise lifts no pause")
            t.expectEqual(next(holds: [.budget]), .resume, "its own hold is what was raised")
            t.expectEqual(next(holds: [.budget, .stop]), .wait("held: stop"))
            t.expectEqual(next(holds: [.projectStop]), .wait("held: project_stop"))
            t.expectEqual(next(role: .ready), .resume)
            for state in [RoleState.paused, .pausing, .resuming, .preparing, .verifying, .pendingApproval] { t.expectEqual(next(role: state), .wait("the role is \(state.rawValue)"), ":312") }
            for state in [RoleState.terminated, .terminating, .cleaningUp, .rejected] { t.expectEqual(next(role: state), .abandon("the role is gone"), "\(state)") }
            t.expectEqual(next(capped: true), .wait("another cap holds it"))
            t.expectEqual(next(later: true), .abandon("work_continued_or_task_changed"), ":162")
            t.expectEqual(next(parked: false), .abandon("work_continued_or_task_changed"), ":162")
            t.expectEqual(next(.succeeded), .abandon("run_not_stopped"), ":174")
            for state in RunState.live + [.queued, .scheduled] { t.expectEqual(next(state, parked: false), .wait("its stop is being delivered"), ":118 \(state)") }
            t.expectEqual(next(.unknown), .wait("nothing says it ended"))
        },
        TestCase("the words of a cap, in its unit") { t in
            t.expectEqual(policy().words, "100 tokens over this week, for shop/ceo")
            t.expectEqual(policy(12_500_000, scope: .project("shop"), metric: .owed, window: .lifetime).words, "$12.50 over all its life, for the project shop")
            t.expectEqual(policy(12_500_000, scope: .machine, metric: .worth, window: .month).words, "$12.50 at the list price over this month, for this machine")
            t.expectEqual(policy(80, scope: .account("claude:work"), metric: .percent, window: .fiveHours).words, "80% of the account claude:work's five-hour window")
        },

        TestCase("J6: a role's cap says it does not count the role's test runs, and how much they took; any other cap says nothing") { t in
            let at = Date(timeIntervalSince1970: 0)
            let role = policy(300_000, scope: .role("shop", "cto"), metric: .tokens, window: .sevenDays)
            t.expectEqual(role.apartWords(BudgetObserved(ledger: 10, windowStart: at, windowEnd: at)),
                          "Its test runs are not counted against this cap: they count under its project's and its account's.")
            let took = role.apartWords(BudgetObserved(ledger: 10, apart: 1200, windowStart: at, windowEnd: at)) ?? ""
            t.expect(took.contains(role.said(1200)) && took.contains("are not counted against this cap"), took)
            t.expectEqual(policy(300_000, scope: .project("shop"), metric: .tokens, window: .sevenDays).apartWords(BudgetObserved(ledger: 10, apart: 1200, windowStart: at, windowEnd: at)), nil)
        },
    ])
}
