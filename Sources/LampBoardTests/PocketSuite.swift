import Foundation
import LampBoardCore
import TestKit

/// A project on the phone (approved mock 8, D310–D314), from the mock's own data:
/// shop, its eight roles, its goal, its caps.
enum PocketSuite {

    typealias P = Pocket
    static let utc = P.Clock(zone: TimeZone(secondsFromGMT: 0)!)
    static func at(_ hour: Int, _ minute: Int, day: Int = 29) -> Date {
        var c = DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute)
        c.timeZone = utc.zone
        return Calendar(identifier: .gregorian).date(from: c)!
    }
    static let now = at(9, 27)
    static let lab = P.Machine(id: "l", name: "lab", mark: "L")
    static let desk = P.Machine(id: "d", name: "Desk Mac", mark: "D")
    static let away = P.Machine(id: "l", name: "lab", mark: "L", reach: .away(at: at(9, 24)))
    static let stale = P.Machine(id: "l", name: "lab", mark: "L", reach: .stale(at: at(9, 24)))

    static let proposal = P.Proposal(item: "i1", why: "Sales come from 3 pages and nobody looks at why people leave.", does: "Proposes one test a week", reportsTo: "director",
                                     agent: "Claude Code", wakes: "Monday 08:00", cap: 250, by: "director")
    static let coderRun = P.Run(id: "t1#1", task: "t1", title: "Checkout retry, tests", started: at(9, 19), live: "npm test: 42 passed, 1 skipped")
    static let coder = P.Role("coder", boss: "director", machine: "l", run: coderRun, cap: .init(limit: 1500, spent: 1210), line: [.init("Price rules, -20%", "after this one", task: "t2")],
                              session: "s2", files: 3, changed: at(8, 12))
    static let qa = P.Role("qa", boss: "coder", machine: "l", holds: [.cap, .manual], cap: .init(limit: 600, spent: 600, reached: true, incident: "b1"),
                           line: [.init("Refund test", "waits: qa is paused")])
    static let photos = P.Role("photos", boss: "writer", machine: "l", life: .failed(.init("Claude on lab is not logged in", signIn: true)))
    static let support = P.Role("support", boss: "director", machine: "l", life: .stopped(runs: 3, why: "The service said 500.", again: at(9, 41)))
    static let design = P.Role("design", boss: "director", machine: "d", life: .testing(passed: ["Folder", "Program", "Account", "Model"], now: "says hello"))
    static let growth = P.Role("growth", boss: "director", machine: "l", life: .proposed(proposal))
    static let roles = [
        P.Role("director", machine: "l", run: .init(id: "t0#1", task: "t0", title: "Sorting today's work"), cap: .init(limit: 400, spent: 180)),
        coder, qa, P.Role("writer", boss: "director", machine: "l", needs: "7 product photos", cap: .init(limit: 300, spent: 92)),
        photos, design, growth, support,
    ]
    static let goal = P.Goal(text: "Sell enough to pay for one more person", measure: "orders a week", current: 143, target: 200, by: "2027-03-31", owner: "director")

    static func page(_ role: P.Role, _ machines: [P.Machine] = [lab, desk]) -> P.RolePage { P.page(role, machines: machines, now: now, clock: utc) }
    static func button(_ title: String, _ buttons: [P.Button]) -> P.Button? { buttons.first { $0.title == title } }
    static func role(_ change: (inout P.Role) -> Void) -> P.Role { var r = coder; change(&r); return r }

    static let suite = TestSuite("A project on the phone", [
        TestCase("the team is the chart, a lamp and words for each") { t in
            let team = P.team(roles, machines: [lab, desk])
            t.expectEqual(team.rows.map { "\($0.level) \($0.id)" }, ["0 director", "1 coder", "2 qa", "1 writer", "2 photos", "1 design", "1 growth", "1 support"])
            t.expectEqual(team.rows.map(\.said.text), [
                "Sorting today's work", "Checkout retry, tests", "Paused by you + Weekly cap reached", "Asked you: 7 product photos",
                "Claude on lab is not logged in", "Being tested, says hello", "Waiting for your yes", "Stopped after 3 bad runs",
            ])
            t.expectEqual(team.rows.map(\.said.lamp), [.working, .working, .paused, .awaiting, .stopped, .waiting, .ghost, .stopped])
            t.expectEqual(team.rows.map(\.cost), ["180k of 400k tokens this week", "1.2 M of 1.5 M tokens this week", "600k of 600k tokens this week",
                                                  "92k of 300k tokens this week", nil, nil, nil, nil])
            t.expectEqual(team.rows.map(\.heat), [.plain, .hot, .over, .plain, .plain, .plain, .plain, .plain])
            t.expectEqual(team.you, "2 need you here")
            t.expectEqual(team.rows[5].mark, "D")
            t.expectEqual(team.more, 0)
        },
        TestCase("a long team is cut, and says how many are left") { t in
            let many = roles + (1...20).map { P.Role("shop \($0)", boss: "director", machine: "l") }
            t.expectEqual(P.team(many, machines: [lab]).rows.count, 13)
            t.expectEqual(P.team(many, machines: [lab]).more, 15)
            t.expectEqual(P.team(many, machines: [lab], all: true).more, 0)
            t.expectEqual(P.team(many, machines: [lab], all: true).rows.count, 28)
        },
        TestCase("nobody is lost to a boss that is not there, nor to a ring") { t in
            let odd = [P.Role("a", boss: "gone", machine: "l"), P.Role("b", boss: "c", machine: "l"), P.Role("c", boss: "b", machine: "l"), P.Role("d", boss: "d", machine: "l")]
            t.expectEqual(P.team(odd, machines: []).rows.map(\.id), ["a", "b", "c", "d"])
            t.expectEqual(P.team([P.Role("a", machine: "x")], machines: [lab]).rows[0].mark, "", "a machine nobody named has no mark")
            t.expectEqual(P.team([], machines: []).you, "Nothing needs you here")
            t.expectEqual(P.team([growth], machines: []).you, "1 needs you here")
        },
        TestCase("what is old is faded, and what does not answer says since when") { t in
            t.expectEqual(P.team(roles, machines: [stale, desk]).rows.map(\.faded), [true, true, true, true, true, false, true, true])
            t.expectEqual(P.banner([desk, stale], now: now, clock: utc).map { [$0.title, $0.text] }, ["As of 09:24", "lab has sent nothing for 3 min."])
            t.expectEqual(P.banner([stale, away], now: now, clock: utc)?.title, "lab does not answer", "the worse one is said")
            t.expectEqual(P.banner([away], now: now, clock: utc)?.text, "What you see is from 09:24. Stop, pause and raise wait until it answers.")
            t.expectNil(P.banner([lab, desk], now: now, clock: utc))
            t.expectEqual(page(coder, [away]).heard, "last heard 09:24")
        },
        TestCase("with its machine away nothing is asked of it; late, it still is") { t in
            let gone = page(coder, [away])
            t.expectEqual(button("Pause", gone.buttons)?.off, "lab does not answer")
            t.expectEqual(button("Stop", gone.run?.buttons ?? [])?.off, "lab does not answer")
            t.expectNil(button("Log", gone.run?.buttons ?? [])?.off)
            t.expectNil(P.off(.log(run: "t1#1"), away), "what is here is read")
            t.expectEqual(P.off(.wait(run: "t1#1"), away), "lab does not answer")
            t.expectEqual(gone.cap?.buttons.first?.off, "lab does not answer")
            t.expectEqual(gone.line.first?.out?.off, "lab does not answer")
            t.expectNil(button("Conversation", gone.buttons)?.off)
            let late = page(coder, [stale])
            t.expectNil(button("Pause", late.buttons)?.off)
            t.expectNil(button("Stop", late.run?.buttons ?? [])?.off)
            t.expectNil(button("Pause", page(coder, [P.Machine(id: "d", name: "Desk Mac", mark: "D", reach: .away(at: now)), lab]).buttons)?.off, "another machine's silence is not its")
        },
        TestCase("holds are listed, and Resume takes away only yours") { t in
            let p = page(qa)
            t.expectEqual(p.holds, [.manual, .cap])
            t.expectEqual(p.holdsNote, "It runs again when none is left. Resume takes away only yours.")
            t.expectEqual(p.buttons.map(\.title), ["Resume", "Run now"])
            t.expectEqual(button("Resume", p.buttons)?.look, .primary)
            t.expectEqual(button("Run now", p.buttons)?.off, "Paused by you")
            t.expectEqual(P.resumed(qa), "Yours is off. Still held: weekly cap reached")
            t.expectEqual(P.resumed(role { $0.holds = [.manual] }), "coder runs again")
            t.expectNil(page(role { $0.holds = [.cap] }).holdsNote)
            t.expectEqual(P.said(role { $0.holds = [.cap] }), .init(.paused, "Weekly cap reached", .held), "one hold is said too, over the run")
            t.expectEqual(page(role { $0.holds = [.cap] }).buttons.first?.title, "Pause", "a cap's hold is not the person's to resume")
        },
        TestCase("a run: its minutes, its last words, Stop and Log") { t in
            let card = page(coder).run
            t.expectEqual(card?.title, "Checkout retry, tests")
            t.expectEqual(card?.minutes, "8 min")
            t.expectEqual(card?.live, "npm test: 42 passed, 1 skipped")
            t.expectEqual(card?.buttons.map(\.title), ["Stop", "Log"])
            t.expectEqual(card?.buttons.first?.look, .danger)
            t.expectEqual(card?.bad, false)
            t.expectNil(card?.text)
        },
        TestCase("quiet, it says so and offers three; red when it is long") { t in
            let quiet = role { $0.run?.quiet = 7 * 60 }
            t.expectEqual(P.said(quiet), .init(.working, "Quiet for 7 min", .working))
            t.expectEqual(page(quiet).run?.buttons.map(\.title), ["Stop", "Log", "Wait 30 min", "Not a problem"])
            t.expectEqual(page(quiet).run?.text, "Nothing written for 7 min.")
            t.expectEqual(page(quiet).run?.bad, false)
            t.expectEqual(page(role { $0.run?.quiet = 16 * 60; $0.run?.critical = true }).run?.bad, true)
            t.expectEqual(page(role { $0.run?.critical = true }).run?.bad, false, "red is of a silence")
            t.expectEqual(page(role { $0.run?.quiet = 30 }).run?.buttons.count, 2, "less than a minute is nothing to say")
        },
        TestCase("stopping is not stopped, and what did not end is said") { t in
            let asked = role { $0.run?.stopAsked = now }
            t.expectEqual(P.said(asked), .init(.waiting, "Stopping…", .held))
            t.expectEqual(page(asked).run?.title, "Stopping…")
            t.expectEqual(page(asked).run?.text, "Called stopped only when the process has ended.")
            t.expectEqual(page(asked).run?.buttons.map(\.title), ["Log"])
            let stuck = role { $0.run?.stopAsked = now; $0.run?.didNotEnd = true }
            t.expectEqual(page(stuck).run?.title, "It did not end")
            t.expectEqual(page(stuck).run?.bad, true)
            t.expectEqual(page(stuck).run?.buttons.map(\.title), ["Stop again", "Log"])
            t.expectEqual(page(stuck).run?.buttons.first?.verb, .stop(task: "t1"))
        },
        TestCase("a run that was stopped is not started again by itself") { t in
            let ended = role { $0.run = nil; $0.ended = .init("Stopped by you at 09:27") }
            t.expectEqual(page(ended).run?.title, "Stopped by you at 09:27")
            t.expectEqual(page(ended).run?.text, "Not started again by itself.")
            t.expectEqual(page(ended).run?.buttons.map(\.title), ["Run it again"], "no run named, no log to read")
            let logged = role { $0.run = nil; $0.ended = .init("Stopped by you at 09:27", run: "t1#1") }
            t.expectEqual(page(logged).run?.buttons.map(\.verb), [.runNow("coder"), .log(run: "t1#1")])
            t.expectEqual(page(logged).run?.buttons.last?.look, .ghost)
            t.expectEqual(page(role { $0.run = nil; $0.ended = .init("x"); $0.holds = [.cap] }).run?.buttons.first?.off, "Weekly cap reached")
            t.expectNil(page(role { $0.run = nil }).run)
        },
        TestCase("a failed test, bad runs, a test that goes") { t in
            let failed = page(photos).notes.first
            t.expectEqual(failed?.title, "Its test failed: Claude on lab is not logged in")
            t.expectEqual(failed?.buttons.map(\.title), ["Open the sign-in page", "Test again"])
            t.expectEqual(page(P.Role("x", machine: "l", life: .failed(.init("The folder is not there")))).notes.first?.buttons.map(\.title), ["Test again"], "no page mends that")
            let bad = page(support).notes.first
            t.expectEqual(bad?.title, "Stopped after 3 bad runs")
            t.expectEqual(bad?.text, "The service said 500. Tries again at 09:41.")
            t.expectEqual(bad?.buttons.map(\.verb), [.runNow("support"), .clearError("support")])
            t.expectEqual(page(P.Role("x", machine: "l", life: .stopped(runs: 1, why: "It said 500.", again: nil))).notes.first?.text, "It said 500.", "no try is promised")
            t.expectEqual(page(P.Role("x", machine: "l", life: .stopped(runs: 1, why: "", again: nil), holds: [.stop])).notes.first?.buttons.first?.off, "STOP is on")
            t.expectEqual(page(design).notes.first?.text, "Folder, program, account and model passed. Says hello: now.")
            t.expectEqual(page(design).notes.first?.buttons, [])
            for role in [photos, support, design, growth] { t.expect(P.noRun(role) != nil, role.slug) }
            t.expectNil(P.noRun(role { $0.run = nil }))
            t.expectEqual(P.noRun(coder), "It runs now")
        },
        TestCase("a proposed role: what it is, and three answers") { t in
            let p = page(growth)
            t.expectEqual(p.buttons.map(\.title), ["Add it", "Ask for changes", "No"])
            t.expectEqual(p.why, proposal.why)
            t.expectEqual(p.charter.map { "\($0.name): \($0.value)" }, ["Does: Proposes one test a week", "Reports to: director", "Agent: Claude Code, on lab", "Wakes: Monday 08:00", "Cap: 250k a week"])
            t.expectEqual(p.sheets, [])
            t.expectNil(p.cap)
            t.expectEqual(button("Add it", page(growth, [away]).buttons)?.off, "lab does not answer")
        },
        TestCase("a leaving role is neither paused nor run") { t in
            let p = page(P.Role("x", machine: "l", life: .leaving))
            t.expectEqual(p.buttons.map(\.title), ["Run now"])
            t.expectEqual(p.buttons.first?.off, "It is leaving")
        },
        TestCase("the face is asked for what is yours alone, and for nothing else") { t in
            t.expectEqual(P.Verb.raise("qa", thousands: 900).asksFace, true)
            t.expectEqual(P.Verb.add("growth", item: "i1").asksFace, true)
            t.expectEqual(P.Verb.reading(3).asksFace, true, "the goal is the person's")
            t.expectEqual(P.Verb.goal.asksFace, true)
            let others: [P.Verb] = [.pause("a"), .resume("a"), .pauseAll, .resumeAll, .runNow("a"), .stop(task: "t"), .log(run: "r"), .wait(run: "r"), .notAProblem(run: "r"), .signIn("a"),
                                    .testAgain("a"), .clearError("a"), .keepPaused("a"), .askForChanges(item: "i"), .notAdded(item: "i"), .takeOut(task: "t"), .putBack(task: "t"), .undoNotAdded(item: "i"),
                                    .runRoutine("r"), .pauseRoutine("r"), .resumeRoutine("r"), .conversation("s")]
            t.expectEqual(others.filter(\.asksFace), [])
        },
        TestCase("pausing a role at work is asked first, because its run stops; Stop is one press") { t in
            t.expectEqual(P.confirmation(.pause("coder"), role: coder), "Pausing coder stops «Checkout retry, tests».")
            t.expectNil(P.confirmation(.pause("writer"), role: roles[3]))
            t.expectNil(P.confirmation(.stop(task: "t1"), role: coder))
            t.expectNil(P.confirmation(.pause("coder"), role: role { $0.run?.stopAsked = now }))
        },
        TestCase("Pause all leaves alone what is held, failed or not added; Resume all only what it paused") { t in
            t.expectEqual(roles.filter(P.mayPauseWithAll).map(\.slug), ["director", "coder", "writer", "design"])
            t.expectEqual(P.team(roles, machines: []).pauseAll, .pause)
            t.expectEqual(P.team([qa, photos], machines: []).pauseAll, .none)
            t.expectEqual(P.team([role { $0.pausedWithAll = true }], machines: []).pauseAll, .resume)
        },
        TestCase("a cap: its bar, what it offers, what it refuses") { t in
            let card = page(qa).cap
            t.expectEqual(card?.spent, "600k")
            t.expectEqual(card?.of, "of 600k tokens this week")
            t.expectEqual(card?.bar, 1)
            t.expectEqual(card?.heat, .over)
            t.expectEqual(card?.buttons.map(\.title), ["Raise and resume", "Keep paused"])
            t.expectEqual(page(coder).cap?.buttons.map(\.title), ["Change the cap"])
            t.expectEqual(page(role { $0.holds = [.cap] }).cap?.buttons.map(\.title), ["Raise and resume"], "no open question, nothing to keep")
            t.expectEqual(P.suggested(.init(limit: 600, spent: 600)), 900)
            t.expectEqual(P.suggested(.init(limit: 1500, spent: nil)), 2300)
            t.expectEqual(P.capEntry("500", qa.cap!), .refused("More than what is spent, 600k."))
            t.expectEqual(P.capEntry("600", qa.cap!), .refused("More than what is spent, 600k."))
            t.expectEqual(P.capEntry("601", qa.cap!), .ok(601))
            t.expectEqual(P.capEntry(" ", qa.cap!), .ok(900))
            for text in ["-5", "1.5", "9 00", "ten", "0", "99999999999999999999", "१२"] { t.expectEqual(P.capEntry(text, .init(limit: 600, spent: nil)), .refused("A number."), text) }
            t.expectEqual(P.raised(qa), "Raised. Still paused by you")
            t.expectEqual(P.raised(role { $0.holds = [.cap] }), "Raised, coder runs again")
            t.expectEqual(P.raised(coder), "Saved")
            t.expectEqual(P.raised(role { $0.holds = [.cap, .manual, .stop] }), "Raised. Still held: paused by you, STOP is on")
        },
        TestCase("what was spent and is not known is not drawn as nothing") { t in
            let unknown = role { $0.cap = .init(limit: 400, spent: nil) }
            t.expectEqual(P.cost(unknown.cap!), "cap 400k tokens a week, not counted yet")
            t.expectNil(page(unknown).cap?.bar)
            t.expectNil(page(unknown).cap?.spent)
            t.expectNil(P.heat(unknown.cap!))
            t.expectEqual(P.heat(.init(limit: 400, spent: nil, reached: true)), .over)
            t.expectEqual(P.heat(.init(limit: 1000, spent: 799)), .plain)
            t.expectEqual(P.heat(.init(limit: 1000, spent: 800)), .hot)
            t.expectEqual(P.heat(.init(limit: 1000, spent: 1000)), .over)
        },
        TestCase("the sheets to read are named with what is in them") { t in
            t.expectEqual(page(coder).sheets.map(\.text), ["AGENTS.md and 2 more, to read", "finished, stopped, cut short", "last one today 08:12"])
            t.expectEqual(page(role { $0.files = 1; $0.changed = nil }).sheets.map(\.text), ["AGENTS.md, to read", "finished, stopped, cut short", "none yet"])
            t.expectEqual(page(role { $0.files = nil }).sheets.first?.text, "to read")
        },
        TestCase("the goal's card in its four states") { t in
            let card = P.card(goal)
            t.expectEqual(card.current, "143")
            t.expectEqual(card.of, "of 200 orders a week")
            t.expectEqual(card.state, "Going")
            t.expectEqual(card.foot, "by 31 March · director looks after it")
            t.expectEqual(card.bar, 0.715)
            t.expectEqual(P.percent(goal), "72%")
            t.expectEqual(P.Goal.State.allCases.map(P.words), ["Planned", "Going", "Reached", "Dropped"])
            var bare = P.Goal(text: "Be kind", state: .planned)
            t.expectNil(P.card(bare).bar)
            t.expectNil(P.card(bare).of)
            t.expectNil(P.percent(bare))
            t.expectEqual(P.card(bare).foot, "")
            bare.current = 5; bare.target = 0
            t.expectNil(P.card(bare).bar, "nothing is divided by a target of nought")
            bare.target = 2
            t.expectEqual(P.card(bare).bar, 1)
            bare.by = "soon"
            t.expectEqual(P.card(bare).foot, "by soon")
        },
        TestCase("a new number: refused when it is not one, reached when it is there") { t in
            t.expectEqual(P.reading("150", goal), .ok(150))
            t.expectEqual(P.reading("3.5", goal), .ok(3.5))
            t.expectEqual(P.reading("", goal), .ok(143))
            for text in ["ten", "1e9", "-1", "1,5", "nan", ".", "1.", ".5", "0x10"] { t.expectEqual(P.reading(text, goal), .refused("A number."), text) }
            t.expectEqual(P.reading("", P.Goal(text: "x")), .refused("A number."))
            t.expectEqual(P.after(200, goal).state, .achieved)
            t.expectEqual(P.after(200, goal).said, "Reached")
            t.expectEqual(P.after(199, goal).state, .active)
            t.expectEqual(P.after(199, goal).said, "Saved")
            t.expectEqual(P.after(5, P.Goal(text: "x", state: .planned)).state, .planned, "no target, nothing reached")
        },
        TestCase("a goal's sheet refuses what the engine would") { t in
            t.expectNil(P.GoalDraft(goal).problem)
            t.expectEqual(P.GoalDraft().problem, "Say it in one sentence.")
            func bad(_ change: (inout P.GoalDraft) -> Void) -> String? { var d = P.GoalDraft(goal); change(&d); return d.problem }
            t.expectEqual(bad { $0.text = "  " }, "Say it in one sentence.")
            t.expectEqual(bad { $0.text = "a\nb" }, "One line.")
            t.expectEqual(bad { $0.measure = "a\nb" }, "One line.")
            t.expectEqual(bad { $0.text = String(repeating: "a", count: 4001) }, "At most 4000 characters.")
            t.expectEqual(bad { $0.target = "many" }, "A number.")
            t.expectEqual(bad { $0.measure = " " }, "A number needs what it is counted in.")
            t.expectNil(bad { $0.measure = ""; $0.target = "" })
            t.expectEqual(P.GoalDraft().state, .planned)
            t.expectEqual(P.GoalDraft(goal).target, "200")
        },
        TestCase("tokens, dollars and days as the mock writes them") { t in
            t.expectEqual([0, 92, 999, 1000, 1210, 1500, 2460, 2500, 1999].map(P.tokens), ["0k", "92k", "999k", "1 M", "1.2 M", "1.5 M", "2.5 M", "2.5 M", "2 M"])
            t.expectEqual(P.dollars(4_100_000), "4.10 $")
            t.expectEqual(P.dollars(0), "0.00 $")
            t.expectEqual(P.dollars(4_100_000, partial: true), "at least 4.10 $")
            t.expectEqual(utc.past(at(8, 12), now: now), "today 08:12")
            t.expectEqual(utc.past(at(17, 40, day: 28), now: now), "Yesterday 17:40")
            t.expectEqual(utc.past(at(18, 2, day: 27), now: now), "Friday 18:02")
            t.expectEqual(utc.past(at(18, 2, day: 23), now: now), "Monday 18:02")
            t.expectEqual(utc.past(at(18, 2, day: 22), now: now), "22 November", "a week ago is not a day's name")
            t.expectEqual(utc.past(at(9, 0, day: 12), now: now), "12 November")
            t.expectEqual(P.Clock.day("2027-03-31"), "31 March")
            t.expectEqual(P.Clock.day("2027-02-31"), "2027-02-31")
        },
        TestCase("usage: the project's card, the near caps, what is not known") { t in
            let u = P.Usage(period: .week, tokens: 2460, runs: 114, paid: 4_100_000)
            let card = P.usageCard(u, roles: roles)
            t.expectEqual(card.map(\.title), ["2.5 M tokens", "coder", "qa"])
            t.expectEqual(card.map(\.text), ["last 7 days, 114 runs, 4.10 $ paid by use", "81% of its cap", "cap reached, stopped"])
            t.expectEqual(card.map(\.value), [nil, "1.2 M of 1.5 M", "600k of 600k"])
            t.expectEqual(card.map(\.role), [nil, "coder", "qa"])
            let close = role { $0.cap = .init(limit: 1000, spent: 999) }
            t.expectEqual(P.usageCard(nil, roles: [close]).last?.text, "99% of its cap", "not 100 before it is there")
            t.expectEqual(P.usageCard(nil, roles: []).map(\.title), ["Not known"])
            t.expectEqual(P.usageCard(.init(period: .week, tokens: 0, runs: 0, paid: 0), roles: []).map(\.title), ["Nothing counted yet"])
            t.expect(!P.Usage(period: .week, tokens: 0, runs: 0, paid: 0, gaps: [.init("x", "y")]).isEmpty, "a run with no count is not nothing")
            t.expectEqual(P.figures(u).map(\.value), ["2.5 M", "4.10 $", "114"])
            t.expectEqual(P.figures(.init(period: .week, tokens: 1, runs: 1, paid: 10_000, paidIsPartial: true))[1].value, "at least 0.01 $")
            t.expectEqual(P.Period.allCases.map(\.title), ["5 h", "24 h", "7 days", "Month"])
            t.expectEqual(P.Grouping.allCases.map(\.title), ["Role", "Project", "Model", "Task"])
        },
        TestCase("the days' chart stands on a round scale, and names the day pressed") { t in
            let days = [470, 720, 660, 980, 830, 260, 410].enumerated().map { P.Day(at(0, 0, day: 23 + $0.offset), $0.element) }
            let bars = P.bars(days, clock: utc)
            t.expectEqual(bars.head, "up to 1 M")
            t.expectEqual(bars.heights, [0.47, 0.72, 0.66, 0.98, 0.83, 0.26, 0.41])
            t.expectEqual(bars.names, ["23", "24", "25", "26", "27", "28", "29"])
            t.expectEqual(P.bars(days, pressed: 3, clock: utc).head, "26 Nov: 980k")
            t.expectEqual(P.bars(days, pressed: 9, clock: utc).head, "up to 1 M")
            t.expectEqual(P.bars([.init(now, 0)], clock: utc).heights, [0])
            t.expectEqual(P.bars([.init(now, 1001)], clock: utc).head, "up to 2 M")
            t.expectEqual(P.bars([], clock: utc).heights, [])
        },
        TestCase("limits and gaps: unknown is neither nought nor free") { t in
            t.expectEqual(P.limit(.init("This week", percent: 48, again: "Thursday")), "48%, again Thursday")
            t.expectEqual(P.limit(.init("This week", percent: nil, again: "Thursday")), "not known")
            t.expectEqual(P.limit(.init("This week", percent: 0)), "0%")
            t.expectEqual(P.gapsRow([.init("a", "b"), .init("c", "d"), .init("e", "f")])?.title, "3 runs without a count")
            t.expectEqual(P.gapsRow([.init("a", "b")])?.title, "1 run without a count")
            t.expectEqual(P.gapsRow([.init("a", "b")])?.text, "unknown, not free")
            t.expectEqual(P.gapsRow([]) == nil, true)
        },
        TestCase("recurring work: its row, its sheet, and no time promised that nothing keeps") { t in
            let note = P.Routine("r1", "Weekly sales note", when: "Every Friday at 17:00", zone: "Rome time", next: "Fri 4 Dec")
            t.expectEqual(P.row(note).value, "Fri 4 Dec")
            t.expectEqual(P.sheet(note, machine: lab).text, "Every Friday at 17:00, Rome time. Next: Fri 4 Dec")
            t.expectEqual(P.sheet(note, machine: lab).buttons.map(\.title), ["Run now", "Pause"])
            t.expectEqual(P.sheet(note, machine: away).buttons.compactMap(\.off).count, 2)
            var paused = note
            paused.paused = true
            t.expectEqual(P.row(paused).value, "paused")
            t.expectEqual(P.sheet(paused, machine: lab).buttons.map(\.title), ["Run now", "Resume"])
            t.expectEqual(P.sheet(paused, machine: lab).text, "Every Friday at 17:00, Rome time. Paused")
            var off = note
            off.timer = false
            t.expectEqual(P.row(off).value, "not started by itself")
            t.expectEqual(P.sheet(off, machine: lab).text, "Every Friday at 17:00, Rome time. Not started by itself yet")
            var draft = note
            draft.draft = true
            t.expectEqual(P.sheet(draft, machine: lab).buttons.first?.off, "Nobody does it yet")
        },
    ])
}
