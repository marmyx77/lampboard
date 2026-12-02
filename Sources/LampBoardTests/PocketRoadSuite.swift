import Foundation
import LampBoardCore
import TestKit

/// What a machine says of a team, as the phone's pages read it, and the asks its
/// presses become (D311): the road of mock 8.
enum PocketRoadSuite {
    typealias P = Pocket
    static let lab = P.Machine(id: "node-1", name: "lab", mark: "L")
    static let now = PocketSuite.now

    static func policy(_ amount: Int) -> BudgetPolicy {
        BudgetPolicy(id: "p1", scope: .role("shop", "qa"), metric: .tokens, window: .week, zone: "UTC", amount: amount)
    }

    static let suite = TestSuite("A team's pages over a machine's road", [
        TestCase("a role as its machine says it: its life, its holds, its run, its cap") { t in
            let run = CrewRun(run: "w#1", task: "w", title: "Checkout retry", state: .running, startedAt: now.addingTimeInterval(-480))
            let crew = CrewRole(slug: "qa", holds: [.budget, .manual], run: run, cap: CrewCap(policy: policy(600_000), spent: 600_000, state: "reached", incident: "i1"))
            let role = P.role(crew, boss: "coder", machine: lab, now: now)
            t.expectEqual(role.boss, "coder")
            t.expectEqual(role.holds, [.cap, .manual])
            t.expectEqual(role.run?.title, "Checkout retry")
            t.expectEqual(role.cap, P.Cap(policy: "p1", limit: 600, spent: 600, reached: true, incident: "i1"))
            t.expectEqual(P.said(role).text, "Paused by you + Weekly cap reached")
        },
        TestCase("a test that failed is said in the engine's fixed words; one that goes is said to go") { t in
            let failed = P.role(CrewRole(slug: "photos", state: .verifying, error: "Authentication failed. Sign in to the role's agent on its machine, then retry."), boss: nil, machine: lab, now: now)
            guard case .failed(let failure) = failed.life else { return t.fail("not failed: \(failed.life)") }
            t.expectEqual(failure.signIn, true)
            t.expectEqual(failure.title, "The agent on lab is not logged in")
            t.expectEqual(P.role(CrewRole(slug: "d", state: .verifying, busy: true), boss: nil, machine: lab, now: now).life, .testing(passed: [], now: "being tested"))
            t.expectEqual(P.role(CrewRole(slug: "d", state: .terminating), boss: nil, machine: lab, now: now).life, .leaving)
            t.expectEqual(P.role(CrewRole(slug: "d", error: "The service said 500."), boss: nil, machine: lab, now: now).life,
                          .stopped(runs: 1, why: "The service said 500.", again: nil))
        },
        TestCase("a cap counted in dollars is not drawn as tokens; one nobody counted has no spent") { t in
            var owed = policy(5_000_000)
            owed.metric = .owed
            t.expectNil(P.role(CrewRole(slug: "q", cap: CrewCap(policy: owed, spent: 1, state: "ok")), boss: nil, machine: lab, now: now).cap)
            t.expectNil(P.role(CrewRole(slug: "q", cap: CrewCap(policy: policy(400_000), spent: nil, state: "unknown")), boss: nil, machine: lab, now: now).cap?.spent)
        },
        TestCase("a stop asked half a minute ago and the run still there did not end") { t in
            var run = CrewRun(run: "w#1", task: "w", title: "x", state: .running, stopAskedAt: now.addingTimeInterval(-10))
            t.expectEqual(P.run(run, now: now)?.didNotEnd, false)
            run.stopAskedAt = now.addingTimeInterval(-31)
            t.expectEqual(P.run(run, now: now)?.didNotEnd, true)
            run.state = .succeeded
            t.expectNil(P.run(run, now: now), "an ended run is no run going")
        },
        TestCase("a run the machine stopped is said stopped from its last runs: lampd gives a role no run once it has ended (E-X1)") { t in
            // As `lampd ask` answered for a role whose run the phone stopped (node, 30 November).
            let stopped = CrewRun(run: "w#1", task: "w", title: "Work going on", state: .cancelled, startedAt: now.addingTimeInterval(-300),
                                  endedAt: now.addingTimeInterval(-60), stopBy: "phone")
            let earlier = CrewRun(run: "v#1", task: "v", title: "Earlier work", state: .succeeded, startedAt: now.addingTimeInterval(-900),
                                  endedAt: now.addingTimeInterval(-840))
            let page = CrewRolePage(project: "shop", at: now, role: CrewRole(slug: "qa"), runs: [stopped, earlier])
            let role = P.role(page.role, page: page, boss: nil, machine: lab, now: now)
            t.expectNil(role.run, "nothing going")
            t.expectEqual(role.ended?.run, "w#1")
            t.expect(role.ended?.title.hasPrefix("Stopped by you at ") == true, "\(String(describing: role.ended))")
            // The last run ended by itself: nothing is said stopped.
            let done = CrewRolePage(project: "shop", at: now, role: CrewRole(slug: "qa"), runs: [earlier, stopped])
            t.expectNil(P.role(done.role, page: done, boss: nil, machine: lab, now: now).ended)
            // A run going on is the card, whatever the last runs say.
            let going = CrewRun(run: "x#1", task: "x", title: "Now", state: .running, startedAt: now)
            let live = CrewRolePage(project: "shop", at: now, role: CrewRole(slug: "qa", run: going), runs: [going, stopped])
            t.expectNil(P.role(live.role, page: live, boss: nil, machine: lab, now: now).ended)
        },
        TestCase("each press becomes the engine's own ask; one with no road is none, and says why") { t in
            let roles = [P.Role("coder", machine: "node-1", run: .init(id: "w#1", task: "w", title: "x"), line: [.init("Price", "next", task: "t2")]),
                         P.Role("qa", machine: "node-1", cap: .init(policy: "p1", limit: 600, spent: 600, reached: true, incident: "i1"))]
            func crew(_ verb: P.Verb) -> CrewAsk? { if case .crew(let ask)? = P.ask(verb, project: "shop", roles: roles) { return ask }; return nil }
            func spend(_ verb: P.Verb) -> SpendAsk? { if case .spend(let ask)? = P.ask(verb, project: "shop", roles: roles) { return ask }; return nil }
            t.expectEqual(crew(.pause("coder")).map { [$0.verb.rawValue, $0.role ?? ""] }, ["pause", "coder"])
            t.expectEqual(crew(.resume("qa"))?.verb, .resume)
            t.expectEqual(crew(.runNow("qa"))?.verb, .wake)
            t.expectEqual(crew(.testAgain("qa"))?.verb, .retry)
            t.expectEqual(crew(.stop(task: "w")).map { [$0.verb.rawValue, $0.role ?? "", $0.task ?? ""] }, ["stop", "coder", "w"])
            t.expectEqual(crew(.takeOut(task: "t2"))?.role, "coder")
            t.expectEqual(crew(.wait(run: "w#1"))?.minutes, 30)
            t.expectNil(crew(.notAProblem(run: "w#1"))?.minutes)
            t.expectEqual(spend(.raise("qa", thousands: 900)).map { [$0.verb.rawValue, $0.incident ?? "", $0.amount ?? ""] }, ["raise", "i1", "900000"])
            t.expectEqual(spend(.keepPaused("qa"))?.incident, "i1")
            let open = [P.Role("qa", machine: "node-1", cap: .init(policy: "p1", limit: 600, spent: 100))]
            if case .spend(let set)? = P.ask(.raise("qa", thousands: 700), project: "shop", roles: open) {
                t.expectEqual(set.verb, .set)
                t.expectEqual(set.cap?["scope"], "role:shop/qa")
                t.expectEqual(set.cap?["amount"], "700000")
            } else { t.fail("no cap set") }
            t.expectNil(P.ask(.keepPaused("qa"), project: "shop", roles: open), "no question open, nothing to keep")
            if case .goal(let goal)? = P.ask(.reading(143), project: "shop", roles: roles) { t.expectEqual(goal.edit?.current, "143") } else { t.fail("no goal") }
            for verb in [P.Verb.signIn("x"), .clearError("x"), .pauseAll, .resumeAll, .add("x", item: "i"), .runRoutine("r")] {
                t.expectNil(P.ask(verb, project: "shop", roles: roles), "\(verb)")
                t.expect(P.noRoad(verb) != nil, "\(verb) says why")
            }
            for verb in [P.Verb.pause("coder"), .stop(task: "w"), .raise("qa", thousands: 900), .reading(1)] { t.expectNil(P.noRoad(verb), "\(verb)") }
            for verb in [P.Verb.pause("coder"), .stop(task: "w"), .raise("qa", thousands: 900), .reading(1)] {
                t.expectNil(P.ask(verb, project: "shop", roles: roles)?.problem, "\(verb) is an ask the machine takes")
            }
        },
        TestCase("a goal's sheet goes with the revision it was read at") { t in
            var draft = P.GoalDraft(P.Goal(text: "Sell", measure: "orders", current: 1, target: 200, state: .active))
            draft.text = "Sell more "
            guard case .goal(let ask) = P.ask(draft, project: "shop", revision: 4) else { return t.fail("not a goal") }
            t.expectEqual(ask.edit?.expect, 4)
            t.expectEqual(ask.edit?.text, "Sell more")
            t.expectEqual(ask.edit?.status, "active")
            t.expectNil(ask.problem)
            t.expectEqual(P.goal(ProjectGoal(text: "Sell", measure: "orders", target: 200, current: 143, status: .achieved, updatedAt: now, revision: 3)).state, .achieved)
        },
        TestCase("T-G05 lampd's refusal comes back to the Mac as lampd said it, not as a machine that did not answer") { t in
            let home = NodeActionsSuite.temporaryHome()
            defer { try? FileManager.default.removeItem(atPath: home) }
            try? FileManager.default.createDirectory(atPath: home + "/.local/bin", withIntermediateDirectories: true)
            let refusal = #"{"goal":{"goal":{"revision":3,"status":"active","text":"50 orders","updatedAt":"2026-12-01T10:00:00Z"},"id":"g","ok":false,"words":"the goal was changed meanwhile (revision 3, not 2); nothing was written"}}"#
            let fake = "#!/bin/sh\ncat > \"$HOME/asked\"\nprintf '%s' '\(refusal)'\nexit 1\n"
            _ = FileManager.default.createFile(atPath: home + "/.local/bin/lampd", contents: Data(fake.utf8), attributes: [.posixPermissions: 0o755])
            let ask = TeamAsk.goal(GoalAsk(id: "g", .set, project: "shop", edit: .init(text: "50 orders", expect: 2)))
            guard let script = TeamWire.askScript(ask) else { return t.fail("no script") }
            let ran = NodeActionsSuite.sh(script, home: home).1
            t.expectEqual(ran?.status, 0, "what lampd said is an answer, whatever its exit")
            guard case .goal(let answer)? = ran.flatMap({ TeamWire.read(TeamAnswer.self, Data($0.output.utf8)) }) else { return t.fail(ran?.output ?? "nothing") }
            t.expectEqual(answer.ok, false)
            t.expectEqual(FileManager.default.contents(atPath: home + "/asked").flatMap { TeamWire.read(TeamAsk.self, $0) }, ask, "the ask, whole, on its input")
            // What the person reads, and the goal read again: the next Save goes with revision 3.
            let before = ProjectGoal(text: "50 orders", updatedAt: Date(timeIntervalSince1970: 0), revision: 2)
            let stale = GoalSave.outcome(answer, said: nil, sent: 2, host: "box", before: before)
            t.expectEqual(stale.goal?.revision, 3)
            t.expect(stale.editing)
            t.expectEqual(stale.problem, "lampd on box refused it: the goal was changed meanwhile (revision 3, not 2); nothing was written. The goal is read again above; Save writes yours over it.")
            let wrong = GoalSave.outcome(GoalAnswer(id: "g", ok: false, words: "ghost is not a role of the project; nothing was written", goal: before), said: nil, sent: 2, host: "box", before: before)
            t.expectEqual(wrong.problem, "lampd on box refused it: ghost is not a role of the project; nothing was written")
            t.expectEqual(wrong.goal, before)
            let silent = GoalSave.outcome(nil, said: "box did not answer", sent: 2, host: "box", before: before)
            t.expectEqual(silent.problem, "box did not answer: nothing was saved.")
            t.expect(silent.editing)
            let saved = ProjectGoal(text: "50 orders", updatedAt: Date(timeIntervalSince1970: 0), revision: 3)
            let done = GoalSave.outcome(GoalAnswer(id: "g", ok: true, goal: saved), said: nil, sent: 2, host: "box", before: before)
            t.expectEqual(done.goal, saved)
            t.expect(!done.editing)
            t.expectNil(done.problem)
            // A machine that is not reached, or a lampd that is not there, is said as such.
            let gone = NodeActionsSuite.sh(TeamWire.askScript(ask) ?? "", home: home + "/nowhere").1
            t.expect(gone?.output.contains("lampd") == true, gone?.output ?? "")
        },
        // theirs: server/src/__tests__/goal-parent-company-validation.test.ts › goal parent company validation › uses the same denial for missing parents on create and update without changing rows
        TestCase("T-G05 a goal's parent travels with the ask; one that is not a project's name is refused before it goes") { t in
            let ask = GoalAsk(.set, project: "shop", edit: .init(status: "planned", owner: "ceo", parent: "company"))
            t.expectNil(ask.problem)
            t.expectEqual(ask.change?.parent, "company")
            t.expectEqual(ask.change?.status, .planned)
            t.expectEqual(GoalAsk(.set, project: "shop", edit: .init(parent: "")).change?.parent, "", "empty: no parent")
            t.expectEqual(GoalAsk(.set, project: "shop", edit: .init(parent: "../x")).problem, "a parent goal is another project's, by its folder's name")
            t.expectEqual(GoalAsk(.set, project: "shop", edit: .init(parent: "shop")).problem, "a goal cannot be under itself")
        },
        TestCase("T-G05 m8: the Mac's goal card says the phone's words: sentence, number, of what, chip, bar, by when and who") { t in
            let goal = ProjectGoal(text: "Sell enough to pay for one more person", measure: "orders a week", target: 200, current: 143, by: "2027-03-31",
                                   owner: "director", updatedAt: Date(timeIntervalSince1970: 0), revision: 4)
            let card = GoalSave.card(goal)
            t.expectEqual(card.text, "Sell enough to pay for one more person")
            t.expectEqual(card.current, "143")
            t.expectEqual(card.of, "of 200 orders a week")
            t.expectEqual(card.state, "Going")
            t.expectEqual(card.tone, .info)
            t.expectEqual(card.bar, 0.715)
            t.expectEqual(card.foot, "by 31 March · director looks after it")
            var reached = goal
            reached.status = .achieved
            t.expectEqual(GoalSave.card(reached).state, "Reached")
            t.expectEqual(GoalSave.card(reached).tone, .good)
            t.expectNil(GoalSave.card(ProjectGoal(text: "Open the second shop", updatedAt: Date(timeIntervalSince1970: 0))).bar, "no number: no bar")
        },
        TestCase("T-G05 m8: New number writes only the number, at the revision read; anything but a number is refused before it goes") { t in
            let goal = ProjectGoal(text: "50 orders", measure: "orders", target: 50, current: 20, updatedAt: Date(timeIntervalSince1970: 0), revision: 3)
            t.expectEqual(GoalSave.number("24", goal), .success(GoalAsk.Edit(current: "24", expect: 3)))
            t.expectEqual(GoalSave.number(" 24.5 ", goal), .success(GoalAsk.Edit(current: "24.5", expect: 3)))
            t.expectEqual(GoalSave.number("many", goal), .failure(.init(why: "A number.")))
            t.expectEqual(GoalSave.number("", goal), .success(GoalAsk.Edit(current: "20", expect: 3)), "nothing written: the one that stands")
        },
        TestCase("the asks travel as v1 writes them, and a word lampd does not know is refused") { t in
            let ask = TeamAsk.goal(GoalAsk(id: "g", .set, project: "shop", edit: .init(current: "5")))
            t.expectEqual(TeamWire.data(ask).flatMap { TeamWire.read(TeamAsk.self, $0) }, ask)
            t.expectNil(TeamWire.read(TeamAsk.self, Data(#"{"crew":{"id":"x","verb":"pause","project":"shop","role":"cto","until":"never"}}"#.utf8)))
            t.expectNil(TeamWire.read(TeamAsk.self, Data(#"{"crew":{"id":"x","verb":"team","project":"shop"},"goal":{"id":"y","verb":"list"}}"#.utf8)), "one ask, of one desk")
            t.expectEqual(GoalAsk(.set, project: "shop").problem, "set says what changes")
            t.expectEqual(GoalAsk(.set, project: "../x", edit: .init(current: "1")).problem, "a goal names its project by its folder's name")
            t.expectEqual(GoalAsk(.set, project: "shop", edit: .init(status: "maybe")).problem, "a goal's status is planned, active, achieved or cancelled")
            t.expectNil(GoalAsk(.list).problem)
            t.expectEqual(GoalAsk(.show, project: "shop", edit: .init(current: "1")).problem, "show changes nothing")
            for (request, op) in [(V1Request.team(.crew(CrewAsk(.team, project: "shop"))), "crew"), (.team(.spend(SpendAsk(.caps))), "spend"), (.team(.goal(GoalAsk(.list))), "goal")] {
                t.expectEqual(request.op, op)
                t.expect(V1Request.ops.contains(op), op)
                let wire = (try? V1Codec.encode(V1ClientMessage(id: 7, request))) ?? []
                if case .success(let back) = V1Codec.decodeRequest(wire) { t.expectEqual(back.request, request, op) } else { t.fail("\(op) does not come back") }
            }
        },
    ])
}
