import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The stops a cap asks for, what goes on after a raise, and whose word it is.
enum BudgetStopSuite {
    typealias Bench = BudgetBookSuite.Bench
    static let t0 = BudgetBookSuite.t0, utc = BudgetBookSuite.utc, role = BudgetBookSuite.role
    static func with(_ t: Assertions, _ body: (Bench) throws -> Void) { BudgetBookSuite.with(t, body) }
    static func refused(_ body: () throws -> Void) -> String? { BudgetBookSuite.refused(body) }

    static let suite = TestSuite("lampd: the caps, stopping and going on", [

        // MARK: stopping

        TestCase("a stop is written before it is delivered, delivered again until its run ends, and rechecked (T-B08, budgets-service :547 :565, budget-cancellation :304)") { t in
            // theirs: server/src/__tests__/budgets-service.test.ts › discards stale undelivered enforcement when a budget is raised before dispatch
            // theirs: server/src/__tests__/budgets-service.test.ts › retains failed cancellation delivery and retries without replaying accounting
            // theirs: server/src/services/heartbeat/budget-cancellation.test.ts › retains a terminal budget Stop until actual stop acknowledgement exists
            with(t) { b in
                try b.cap(role, 100)
                try b.run("r")
                try b.charge("x", 100)
                t.expectEqual(try b.stops("r")?.state, .asked)
                _ = b.round()
                t.expectEqual(b.stopper.units, [], "its own process is told first")
                b.clock.tick(BudgetRound.grace)
                b.stopper.fails = ["u"]
                t.expectEqual(b.round().problems.count, 1)
                t.expectEqual(try b.stops("r")?.state, .asked, "a failed delivery is still owed")
                t.expectEqual([try b.stops("r")?.attempts, b.stopper.units.count], [1, 1])
                b.stopper.fails = []
                b.clock.tick(BudgetRound.grace)
                t.expectEqual(b.round().stopped, ["r#1"])
                t.expectEqual(try b.stops("r")?.state, .delivered)
                b.clock.tick(BudgetRound.grace)
                _ = b.round()
                t.expectEqual(b.stopper.units.count, 3, "told and alive: told again")
                try b.end("r", .cancelled)
                _ = b.round()
                t.expectEqual(try b.stops("r")?.state, .settled)
                b.clock.tick(600)
                _ = b.round()
                t.expectEqual(b.stopper.units.count, 3)
                t.expectEqual(try CostLedgerSuite.rows(b.store).count, 1, "and no charge was made again")
                t.expectEqual(try b.see { try $0.incidents() }.count, 1)
            }
        },
        TestCase("raised before its stop was delivered: the stop is void and the run goes on; a newer cap's stop is another (budget-cancellation :36 :49)") { t in
            // theirs: server/src/services/heartbeat/budget-cancellation.test.ts › rechecks stale budget enforcement before cancelling runs or queued wakes
            // theirs: server/src/services/heartbeat/budget-cancellation.test.ts › does not apply an earlier enforcement generation after a budget increase
            with(t) { b in
                try b.cap(role, 100)
                try b.run("r")
                try b.charge("x", 100)
                try b.cap(role, 200)
                b.clock.tick(BudgetRound.grace)
                _ = b.round()
                t.expectEqual(b.stopper.units, [])
                t.expectEqual(try b.see { try $0.tx.query("SELECT state FROM budgetStops").first?["state"]?.text }, "void")
                try b.charge("y", 100)
                t.expectEqual(try b.stops("r")?.state, .asked, "reached again, stopped again")
                t.expectEqual(try b.stops("r")?.enforcement, 2)
                try b.store.write { try $0.query("UPDATE budgetStops SET enforcement = 1") }
                t.expectNil(try b.write { try $0.owed("r#1") }, "the word of an older cap is not delivered, reached or not")
                t.expectEqual(try b.stops("r")?.state, .void)
                try b.write { try $0.evaluateAll() }
                try b.cap(role, 200, .tokens, .week, zone: "UTC", .init(warnPercent: 70))
                t.expectEqual(try b.stops("r")?.enforcement, 3, "a cap changed and still reached asks for its own")
                b.clock.tick(BudgetRound.grace)
                _ = b.round()
                t.expectEqual(b.stopper.units, ["u"])
            }
        },
        TestCase("a committed stop outlives its cap, and stops nothing started since (budget-cancellation :284)") { t in
            // theirs: server/src/services/heartbeat/budget-cancellation.test.ts › recovers a committed Stop after its policy was deleted without fencing newly admitted work
            with(t) { b in
                try b.cap(role, 100)
                try b.run("r")
                try b.charge("x", 100)
                try b.write { try $0.close(role, by: "person") }
                try b.run("new")
                b.clock.tick(BudgetRound.grace)
                _ = b.round()
                t.expectEqual(try b.stops("r")?.state, .delivered)
                t.expectNil(try b.stops("new"))
            }
        },
        TestCase("one that cannot be stopped goes behind the others; so many a round, and the rest the next (budget-cancellation :64 :202 :223 :382)") { t in
            // theirs: server/src/services/heartbeat/budget-cancellation.test.ts › fences every affected run and queued wake before bounded provider delivery
            // theirs: server/src/services/heartbeat/budget-cancellation.test.ts › drains other provider stops after a failed delivery and retries the unfinished run
            // theirs: server/src/services/heartbeat/budget-cancellation.test.ts › shares four Stop slots across independent scopes and service instances
            // theirs: server/src/services/heartbeat/budget-cancellation.test.ts › moves an attempted failed Stop behind another pending scope
            with(t) { b in
                try b.cap(role, 100)
                for i in 0..<(BudgetRound.perRound + 4) { try b.run("r\(i)") }
                try b.store.write { try $0.query("UPDATE runs SET unit = id") }
                try b.charge("x", 100)
                b.clock.tick(BudgetRound.grace)
                b.stopper.fails = ["r0#1", "r1#1"]
                t.expectEqual(b.round().stopped.count, BudgetRound.perRound - 2, "two could not be")
                let first = Set(b.stopper.units)
                t.expectEqual(first.count, BudgetRound.perRound)
                b.clock.tick(BudgetRound.grace)
                _ = b.round()
                let second = b.stopper.units.dropFirst(BudgetRound.perRound)
                t.expect(first.isDisjoint(with: second.prefix(4)), "the ones not tried yet, first: \(second.prefix(4))")
                t.expect(Set(second).isSuperset(of: ["r0#1", "r1#1"]), "then the failed ones again")
            }
        },
        TestCase("a run that ended by itself first was not stopped, and is owed nothing (budget-cancellation :323)") { t in
            // theirs: server/src/services/heartbeat/budget-cancellation.test.ts › reconciles normal completion before queued budget Stop using %s evidence
            with(t) { b in
                try b.cap(role, 100)
                try b.run("own"); try b.run("won")
                try b.charge("x", 100)
                try b.end("own", .failed)
                try b.write { try $0.told("won#1") }
                try b.end("won", .succeeded)
                _ = b.round()
                t.expectEqual([try b.stops("own")?.state, try b.stops("won")?.state], [.void, .void])
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                t.expectEqual([try b.stops("own")?.claim, try b.stops("won")?.claim], [BudgetStop.Claim.none, BudgetStop.Claim.none])
            }
        },

        // MARK: going on

        TestCase("budget-resume-continuation :93 three tasks parked, a raise: each goes on once, whoever looks and however often (E-B3)") { t in
            // theirs: server/src/services/budget-resume-continuation.test.ts › continues each task the stop cancelled exactly once, through one continuation wake
            with(t) { b in
                try b.cap(.project("shop"), 100)
                // A role each: one role runs one at a time.
                for (id, role) in [("a", "ceo"), ("b", "cto"), ("c", "qa")] { try b.run(id, role: role) }
                try b.charge("x", 100)
                for id in ["a", "b", "c"] { try b.write { try $0.told(id + "#1") }; try b.end(id, .cancelled); try b.suspend(id) }
                _ = b.round()
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                t.expectEqual(b.round(b.executor(launcher)).resumed, [], "before the raise nothing goes on")
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                t.expectEqual(b.round(nil).resumed, [], "with the executor off nothing goes on, and nothing is lost")
                t.expectEqual(b.round(b.executor(launcher)).resumed.sorted(), ["a", "b", "c"])
                for _ in 0..<3 { t.expectEqual(b.round(b.executor(launcher)).resumed, []) }
                t.expectEqual(launcher.units.count, 3)
                t.expectEqual(try b.stops("a")?.claim, .filed)
                t.expectEqual(try b.see { try $0.tx.query("SELECT nextRun, claimBy FROM budgetStops WHERE execution = 'a'").first?["nextRun"]?.text }, "2")
                t.expectEqual(refused { _ = try b.write { try $0.raise(hard, to: 900, by: "person") } }, nil, "raised again")
                t.expectEqual(b.round(b.executor(launcher)).resumed, [], "and nothing goes on twice")
            }
        },
        TestCase("not a run a person stopped, before the raise or after it; not one that went on by hand (:162 :220 :338 :348)") { t in
            // theirs: server/src/services/budget-resume-continuation.test.ts › does not continue %s
            // theirs: server/src/services/budget-resume-continuation.test.ts › does not continue a run a person stopped after the resume claimed it
            // theirs: server/src/services/budget-resume-continuation.test.ts › never claims a run a person stopped while budget enforcement also fenced it
            // theirs: server/src/services/budget-resume-continuation.test.ts › never claims a run a person stopped
            // theirs: server/src/services/budget-resume-continuation.test.ts › continues a run whose stop was still being delivered when the board resumed
            with(t) { b in
                try b.cap(.project("shop"), 100)
                for id in ["before", "after", "byhand", "budget", "other"] { try b.run(id) }
                try b.charge("x", 100)
                try b.write { for id in ["before", "after", "byhand", "budget", "other"] { try $0.told(id + "#1") } }
                try b.end("before", .cancelled, by: "person"); try b.suspend("before")
                try b.end("byhand", .cancelled); try b.suspend("byhand")
                try b.end("budget", .cancelled, by: "budget"); try b.suspend("budget")
                try b.end("other", .cancelled); try b.suspend("other")
                _ = b.round()
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                t.expectEqual(try b.stops("before")?.claim, BudgetStop.Claim.none, "never claimed")
                t.expectEqual(try b.stops("after")?.claim, .pending, ":118 its stop still on its way")
                try b.end("after", .cancelled, by: "person"); try b.suspend("after")
                try b.run("byhand", .succeeded, n: 2)
                try b.suspend("other", "the provider said the quota is spent")
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                t.expectEqual(b.round(b.executor(launcher)).resumed, ["budget"])
                t.expectEqual(try ["after", "byhand", "other"].map { id in try b.stops(id)?.outcome }, ["stopped_by_person", "work_continued_or_task_changed", "work_continued_or_task_changed"])
                t.expectEqual(launcher.units.map(\.name), ["lampboard-task-budget"])
            }
        },
        TestCase("what the role's keeper stopped for the cap goes on; for a person's pause, or both, or its end, it does not (:184 :194 :331 :338)") { t in
            // theirs: server/src/services/budget-resume-continuation.test.ts › continues a run the agent's budget pause stopped through the lifecycle stop
            // theirs: server/src/services/budget-resume-continuation.test.ts › continues a run an agent-scope budget pause stopped through the lifecycle stop
            // theirs: server/src/services/budget-resume-continuation.test.ts › never claims a run a manual agent pause stopped
            // theirs: server/src/services/budget-resume-continuation.test.ts › never claims a run a person stopped while budget enforcement also fenced it
            with(t) { b in
                try b.cap(.project("shop"), 100)
                let whose: [(String, String, [Engine.RoleHold])] = [("cap", "pausing", [.budget]), ("pause", "pausing", [.manual]), ("both", "pausing", [.budget, .manual]), ("end", "terminating", [])]
                for (id, _, _) in whose { try b.run(id) }
                try b.charge("x", 100)
                try b.store.write { tx in
                    for (id, phase, holds) in whose { try tx.insert(RoleStop(run: id + "#1", role: "shop/ceo", phase: phase, holds: holds, at: t0)) }
                }
                t.expectEqual(try b.see { book in try whose.map { try book.ended(by: $0.0 + "#1") != nil } }, [true, false, false, false], "who its end is written for")
                for (id, _, _) in whose { try b.end(id, .cancelled); try b.suspend(id) }
                _ = b.round()
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                t.expectEqual(b.round(b.executor(launcher)).resumed, ["cap"])
            }
        },
        TestCase("of a role's own wakes only the last goes on: a newer one reads what the older would have; the person's tasks each do") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100, .tokens, .lifetime)
                try b.charge("x", 100)
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                let ex = b.executor(launcher)
                func start(_ id: String, _ origin: TaskRecord.Origin, role: String = "ceo") {
                    let out = ex.start(ExecutorSuite.spec(b.p, id: id), origin: origin, team: .init(project: "shop", role: role), now: b.clock.now)
                    if case .parked = out {} else { t.fail("\(id): \(out.line)") }
                }
                for id in ["w1", "w2", "w3"] { start(id, .auto) }
                for id in ["p1", "p2"] { start(id, .person) }
                t.expectEqual(["w1", "w2", "w3", "p1", "p2"].map { ExecutorSuite.task(b.p, $0)?.status }, [.done, .done, .suspended, .suspended, .suspended])
                t.expectEqual(ExecutorSuite.task(b.p, "w1")?.reason, "carried by the wake w2")
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                t.expectEqual(try b.items().filter { $0.isOpen && $0.item.kind == .onlyYou }.count, 1, "one card for them all")
                try b.write { try $0.raise(hard, to: 5000, by: "person") }
                t.expectEqual(b.round(ex).resumed.sorted(), ["p1", "p2", "w3"])
                t.expectEqual(b.round(ex).resumed, [])
                t.expectEqual(ex.budgetBlocks(project: "shop", role: "ceo", account: "a"), nil)
                try b.cap(.project("shop"), 50, .tokens, .lifetime)
                t.expectEqual(ex.budgetBlocks(project: "shop", role: "ceo", account: "a"), "budget.blocked project:shop")
            }
        },
        TestCase("a cap over a role tells its keeper in the same write; a project's does not; the person's hold is not touched (T-L02, agent-budget-hold-activity :25 :45, budgets-service :392, budget-evaluation-work :104)") { t in
            // theirs: server/src/services/agent-budget-hold-activity.test.ts › records the budget pause and its release with the reason
            // theirs: server/src/services/agent-budget-hold-activity.test.ts › records a budget hold release, not a resume, while another hold keeps the agent paused
            // theirs: server/src/__tests__/budgets-service.test.ts › distinguishes a company budget pause from a manual company pause
            // theirs: server/src/__tests__/budget-evaluation-work.test.ts › retains policy raise and manual pause when evaluation races them
            with(t) { b in
                func holds() throws -> [Engine.RoleHold]? {
                    let kept = try b.store.read { try $0.get(Engine.Role.self, "shop/ceo") }
                    return kept?.holds
                }
                try b.cap(.project("shop"), 50, .tokens, .lifetime)
                try b.charge("x", 60)
                t.expectNil(try holds(), "a project's cap is the project's")
                t.expectEqual(try b.store.read { try $0.all(Engine.Role.self).map(\.id) }, [], "and makes no role of any name")
                try b.cap(role, 60, .tokens, .lifetime)
                t.expectEqual(try holds(), [.budget])
                t.expectEqual(try b.store.read { try $0.get(Engine.Role.self, "shop/ceo") }?.state, .pausing)
                for _ in 0..<2 { try b.write { try $0.evaluateAll() } }
                t.expectEqual(try holds(), [.budget], "once")
                _ = try EngineRoleStore(b.store).update("shop/ceo") { $0?.changed(.pause, .init(hold: .manual, operationId: "o"), now: t0).standing }
                t.expectEqual(Set(try holds() ?? []), [.budget, .manual])
                try b.cap(role, 600, .tokens, .lifetime)
                t.expectEqual(try holds(), [.manual], "the raise lifts its own and nothing else")
                try b.cap(role, 60, .tokens, .lifetime)
                t.expectEqual(Set(try holds() ?? []), [.budget, .manual])
                try b.write { try $0.close(role, by: "person") }
                t.expectEqual(try holds(), [.manual], "a cap over nothing holds nothing")
            }
        },
        TestCase("a person's pause, STOP and the project's stop are not lifted by a raise: what they hold waits, and goes on when they go (:298 :312 :331, T-B13)") { t in
            // theirs: server/src/services/budget-resume-continuation.test.ts › releases a stale claim while its agent is paused, so no pass is scheduled for it
            // theirs: server/src/services/budget-resume-continuation.test.ts › waits for a paused agent to resume before filing its Retry
            // theirs: server/src/services/budget-resume-continuation.test.ts › never claims a run a manual agent pause stopped
            with(t) { b in
                try b.cap(.project("shop"), 100)
                try b.run("r")
                try b.charge("x", 100)
                try b.write { try $0.told("r#1") }; try b.end("r", .cancelled); try b.suspend("r")
                var held = Engine.Role(project: "shop", role: "ceo", state: .paused, at: t0)
                held.holds = [.manual, .budget]
                try b.store.write { try $0.insert(held) }
                _ = b.round()
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                let ex = b.executor(launcher)
                t.expectEqual(b.round(ex).resumed, [])
                t.expectEqual(try b.stops("r")?.outcome, "held: manual")
                t.expectEqual(try b.store.read { try $0.get(Engine.Role.self, "shop/ceo")?.holds }, [.manual, .budget], "the raise touched no hold of the person's")
                held.holds = []; held.state = .resuming
                try b.store.write { try $0.save(held) }
                t.expectEqual(b.round(ex).resumed, [])
                t.expectEqual(try b.stops("r")?.outcome, "the role is resuming")
                held.state = .ready
                try b.store.write { try $0.save(held) }
                let switches = RegistroSwitches(paths: b.p)
                try switches.setStopped(true)
                t.expectEqual(b.round(ex).resumed, [])
                try switches.setStopped(false); try switches.setStopped(project: "shop", true)
                t.expectEqual(b.round(ex).resumed, [])
                t.expectEqual(try b.stops("r")?.outcome, "held: project_stop")
                try switches.setStopped(project: "shop", false)
                t.expectEqual(b.round(ex).resumed, ["r"])
            }
        },
        TestCase("a claim taken by a dispatcher that died goes on after a minute, and not before; a second one at once does not (:234, real moment)") { t in
            // theirs: server/src/services/budget-resume-continuation.test.ts › releases the claim on a retryable Retry refusal, and settles it on a permanent one
            with(t) { b in
                try b.cap(.project("shop"), 100)
                try b.run("r")
                try b.charge("x", 100)
                try b.write { try $0.told("r#1") }; try b.end("r", .cancelled); try b.suspend("r")
                _ = b.round()
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                try b.write { book in
                    guard let row = try book.pendingClaims().first else { return t.fail("no claim") }
                    t.expectEqual(try book.take(row) { _, _ in [] }, .resume)
                }
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                b.clock.tick(BudgetStop.claimStale - 1)
                t.expectEqual(b.round(b.executor(launcher)).resumed, [])
                b.clock.tick(1)
                t.expectEqual(b.round(b.executor(launcher)).resumed, ["r"])
            }
        },
        TestCase("a start that failed is not tried again at once; one another cap holds is that cap's") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100)
                for (id, role) in [("fails", "ceo"), ("silent", "qa")] { try b.run(id, role: role) }
                try b.charge("x", 100)
                for id in ["fails", "silent"] { try b.write { try $0.told(id + "#1") }; try b.end(id, .cancelled); try b.suspend(id) }
                _ = b.round()
                try b.cap(.machine, 100)
                guard let hard = try b.open(.hard).first(where: { $0.policy.hasPrefix("project") }) else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                t.expectEqual(b.round(b.executor(launcher)).resumed, [])
                t.expectEqual(try b.stops("fails")?.outcome, "another cap holds it")
                try b.cap(.machine, 0)
                launcher.outcome = .failed("no")
                _ = b.round(b.executor(launcher))
                t.expectEqual(launcher.units.count, 2)
                t.expectEqual(try b.stops("fails")?.claim, .pending, "nothing of it ran: it is tried again, not at once (BudgetEdgeSuite)")
                launcher.outcome = .launched
                t.expectEqual(b.round(b.executor(launcher)).resumed, [])
                t.expectEqual(launcher.units.count, 2)
            }
        },

        // MARK: the person's answer, and no agent's

        TestCase("the card's answer does it: raise goes on, keep stays; an amount no longer enough asks again with what it takes") { t in
            with(t) { b in
                try b.cap(role, 100)
                try b.charge("x", 100)
                func answer(_ option: String) throws {
                    let open = try b.open(.hard)
                    guard let item = open.first?.item else { return t.fail("no card") }
                    try b.store.flush()
                    try RegistroStore(paths: b.p).append([RegistroEvent(at: b.clock.now, .answered(item: item, option: option, text: nil, seq: nil, device: "phone"))])
                }
                try answer("raise:150")
                try b.charge("y", 60)
                t.expectEqual(b.round().problems.count, 1)
                t.expectNotNil(try b.blocked())
                let cards = try b.items().filter { $0.isOpen && $0.item.kind == .onlyYou }
                t.expectEqual(cards.map { $0.item.options.map(\.id) }, [["raise:200", "keep"]])
                t.expectEqual(try b.open(.hard).count, 1, "the same incident")
                try answer("raise:200")
                t.expectEqual(b.round().answered.count, 1)
                t.expectNil(try b.blocked())
                t.expectEqual(try b.see { try $0.policies().first?.amount }, 200)
                try b.charge("z", 40)
                try answer("keep")
                _ = b.round()
                t.expectEqual(try b.see { try $0.incidents().last?.state }, .dismissed)
                t.expectNotNil(try b.blocked())
            }
        },
        TestCase("agent-budget-configuration :15 an agent changes no cap: its variable, its unit or its process each tell it; it may look (T-B15)") { t in
            // theirs: server/src/__tests__/agent-budget-configuration.test.ts › budget authority in configuration preparation › rejects agent-originated budget changes before persistence or policy audit
            with(t) { b in
                func why(_ env: [String: String] = [:], _ cgroup: String = "0::/user.slice/user@1000.service/app.slice", _ from: [String] = ["bash", "sshd"]) -> String? {
                    PersonOnly.refusal(Caller.of(environment: env, cgroup: cgroup, ancestors: from), to: "change a cap")
                }
                t.expectNil(why())
                t.expectNil(why(["CLAUDECODE": ""]))
                t.expect(why(["CLAUDECODE": "1"])?.hasPrefix("only the person may change a cap") == true, why(["CLAUDECODE": "1"]) ?? "let")
                t.expectNotNil(why([:], "0::/user.slice/user@1000.service/app.slice/lampboard-task-shop-ceo-1.service"))
                t.expectNotNil(why([:], "0::/", ["bash", "claude", "bash"]))
                t.expectNil(why([:], "0::/", ["claude-mem"]))
                TeamSuite.teams(b.p, #"{"shop":{"mode":"org","director":"ceo"}}"#)
                func run(_ words: [String], _ o: [String: String], agent: Bool) -> CostsCommand.Output {
                    BudgetCommand.run(words, o, flags: [], paths: b.p, zone: utc, notPerson: { agent ? "only the person may \($0)" : nil })
                }
                let set = ["scope": "role:shop/ceo", "amount": "100", "window": "week"]
                t.expectEqual(run(["set"], set, agent: true).code, 1)
                t.expectEqual(try b.see { try $0.policies().count }, 0, "nothing was written")
                t.expectEqual(run(["set"], set, agent: false), .init("100 tokens over this week, for shop/ceo"))
                try b.charge("x", 100)
                guard let id = try b.open(.hard).first?.id else { return t.fail("no incident") }
                for words in ["raise", "keep", "close", "set"] { t.expectEqual(run([words], ["incident": id, "amount": "500", "scope": "role:shop/ceo"], agent: true).code, 1, words) }
                t.expectEqual(try b.see { try $0.policies().first.map { [$0.amount, $0.closed ? 1 : 0] } }, [100, 0])
                t.expectEqual(run(["list"], [:], agent: true).code, 0)
                t.expectEqual(run(["log"], [:], agent: true).code, 0)
                t.expectEqual(run(["raise"], ["incident": id, "amount": "500"], agent: false).code, 0)
                t.expectEqual(run(["raise"], ["incident": "budget-none", "amount": "500"], agent: false).text, "no incident budget-none")
                t.expect(BudgetItems.isBudget(id), id)
                t.expect(!BudgetItems.isBudget("budget-report-1"), "a role's own item is not one")
            }
        },
        TestCase("the verb reads amounts as a person writes them, and refuses the rest") { t in
            func a(_ s: String, _ m: BudgetPolicy.Metric = .owed) -> Int? { BudgetCommand.amount(s, m) }
            t.expectEqual([a("12.50"), a("12"), a("0.000001"), a("1000", .tokens), a("80", .percent)], [12_500_000, 12_000_000, 1, 1000, 80])
            for odd in ["", "-1", "1.", ".5", "1.0000001", "1e3", "1,5", "12.5.0", "9999999999"] { t.expectNil(a(odd), odd) }
            for odd in ["1.5", "-1", "x"] { t.expectNil(a(odd, .tokens), odd) }
            with(t) { b in
                TeamSuite.teams(b.p, #"{"shop":{"mode":"org","director":"ceo"}}"#)
                func set(_ o: [String: String]) -> Int32 { BudgetCommand.run(["set"], o, flags: [], paths: b.p, zone: utc, notPerson: { _ in nil }).code }
                t.expectEqual([set(["scope": "team:x"]), set(["scope": "machine", "metric": "cents"]), set(["scope": "machine", "window": "year"])], [2, 2, 2])
                t.expectEqual([set(["scope": "machine", "amount": "1.5"]), set(["scope": "machine", "amount": "5", "hard": "maybe"]), set(["scope": "machine", "amount": "5", "warn": "x"]),
                               set(["scope": "machine", "amount": "5", "unpriced": "maybe"]), set(["scope": "machine"]), set(["scope": "machine", "amount": "5", "zone": "Mars"])], [1, 1, 1, 1, 1, 1])
                t.expectEqual(set(["scope": "project:shop", "amount": "2.50", "metric": "owed", "warn": "70", "hard": "off", "notify": "on", "reserve": "0.5", "unpriced": "allow"]), 0)
                let p = try b.see { try $0.policies().first }
                t.expectEqual([p?.amount, p?.reservation, p?.warnPercent], [2_500_000, 500_000, 70])
                t.expectEqual([p?.window == .lifetime, p?.hardStop, p?.unpriced == .allow], [true, false, true], "a project's cap is over its life unless said")
            }
        },
    ])
}
