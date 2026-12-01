import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Routines that run, with the real `lampd`, a systemd of scripts and an agent that is
/// a process (P5): a clock that is due becomes a wake of its role, a run of the agent
/// with the routine's words, and the routine's run ends as that run did (R03, R05, R10,
/// R17, R18, R30). The person's verbs are said in this process, as the person; the
/// rounds are the binary's.
enum RoutineCircuitSuite {

    static let project = EngineCircuitSuite.project
    typealias E = EngineCircuitSuite

    static func desk(_ c: CostCircuit) throws -> RoutineDesk { try RoutineDesk(paths: c.paths) }
    static func states(_ c: CostCircuit, _ routine: String) -> [String] {
        ((try? desk(c).runs(routine)) ?? []).reversed().map { $0.state.rawValue }
    }
    static func busy(_ c: Engine.Routine.Concurrency) -> RoutineDesk.Change {
        var change = RoutineDesk.Change()
        change.concurrency = c
        return change
    }
    /// An agent that writes its pid and waits for «go» before it ends well.
    static func slow(_ c: CostCircuit) {
        E.agent(c, ["echo $$ > \"\(c.home)/claude.pid\"", "while [ ! -f \"\(c.home)/go\" ]; do sleep 0.1; done", CostCircuit.ended(10)])
    }

    /// Two minutes pass for the role's brake: its wakes were asked, and its runs started, that long ago.
    static func aged(_ c: CostCircuit) {
        let ago = SQLValue.text(EngineRowCodec.stamp(Date().addingTimeInterval(-180)))
        _ = try? Store.open(c.paths).write { tx in
            _ = try tx.query("UPDATE wakes SET requestedAt = ? WHERE state IN ('requested', 'held')", [ago])
            _ = try tx.query("UPDATE runs SET launchedAt = ?, startedAt = ? WHERE startedAt IS NOT NULL", [ago, ago])
        }
    }

    static let suite = TestSuite("lampd: routines that run, with real processes", [

        TestCase("a routine due by its clock, in the person's zone, becomes a wake of its role and a run with its words; the routine's run ends as that run did (R03, R30)") { t in
            E.with(t) { c in
                E.agent(c, [CostCircuit.ended(10)])
                let d = try desk(c)
                let r = try d.create(project: project, title: "Morning note", text: "Write the founder one message.", role: "ceo", catchUp: .skip, inputs: RoutineInputs(), by: "you")
                let s = try d.schedule(r.id, cron: "* * * * *", zone: "Europe/Rome", label: nil)
                // Off, nothing: the round does not look (D300).
                E.round(c)
                t.expectEqual(states(c, r.id), [], "the clock is off")
                try d.turn(true, by: .person)
                guard let due = try d.trigger(s.id)?.nextAt else { return t.fail("no moment") }
                while Date() < due.addingTimeInterval(0.3) { usleep(100_000) }
                E.round(c)
                t.expect(E.over(c), "a run of its director: \(E.runs(c).map(\.state)) \(E.wakes(c)) \(states(c, r.id))")
                t.expect(E.told(c).contains("A routine: Morning note") && E.told(c).contains("Write the founder one message."), "with its words: \(E.told(c).suffix(600))")
                t.expect(E.told(c).contains("routine_run"), "and why it was woken")
                t.expect(c.until(30) { E.round(c); return states(c, r.id) == ["completed"] }, "ended as its run: \(states(c, r.id)) \(E.wakes(c))")
                t.expectEqual(E.wakes(c), ["routine_run delivered"])
                // Its next moment is armed, a minute on, and nothing else ran.
                t.expect((try d.trigger(s.id)?.nextAt).map { $0 > due } == true, "armed again")
                t.expectEqual(BudgetCircuitSuite.units(c), 1)
            }
        },

        TestCase("Run now with another role and more words for this run only; the same again while it works joins it, skip skips it, always makes another that waits its turn; an edited routine is other work (R05, R10, R17)") { t in
            E.with(t) { c in
                slow(c)
                let d = try desk(c)
                // A routine of qa's, run once as the director's: lampd runs no other role yet (P1).
                let r = try d.create(project: project, title: "Count the orders", text: "Count yesterday's orders.", role: "qa", catchUp: .skip, inputs: RoutineInputs(), by: "you")
                let once = RoutineDesk.Once(role: "ceo", alsoSay: "Only the totals.")
                let runNow: () throws -> String = { try d.fire(r.id, key: nil, once: once, by: "you").id }
                func state(_ id: String) -> Engine.RoutineRun? { try? d.runs(r.id).first { $0.id == id } }
                let first = try runNow()
                E.round(c)
                t.expect(E.going(c), "its run works: \(E.runs(c).map(\.state)) \(E.wakes(c)) \(states(c, r.id))")
                t.expect(E.told(c).contains("Count yesterday's orders.") && E.told(c).contains("Only the totals."), "its words and this run's: \(E.told(c).suffix(500))")
                t.expect(E.runs(c).first?.role == "ceo", "the role of this run: \(E.runs(c).map(\.role))")
                // The same again, while it works: joined (the default).
                let second = try runNow()
                E.round(c)
                t.expectEqual([state(second)?.state.rawValue, state(second)?.into], ["coalesced", first])
                // Skip. The routine changed: its next run is other work, and is made; the same again is skipped.
                _ = try d.update(r.id, base: nil, busy(.skipIfActive), asker: .person)
                let third = try runNow()
                E.round(c)
                t.expectEqual(state(third)?.state, .itemCreated, "a changed routine is other work")
                let fourth = try runNow()
                E.round(c)
                t.expectEqual([state(fourth)?.state.rawValue, state(fourth)?.into], ["skipped", third])
                // Always: another, each time.
                _ = try d.update(r.id, base: nil, busy(.alwaysEnqueue), asker: .person)
                let fifth = try runNow(), sixth = try runNow()
                E.round(c)
                t.expectEqual([state(fifth)?.state, state(sixth)?.state], [.itemCreated, .itemCreated])
                t.expectEqual(BudgetCircuitSuite.units(c), 1, "one run of a role at a time")
                _ = FileManager.default.createFile(atPath: c.home + "/go", contents: Data())
                let made = [first, third, fifth, sixth]
                t.expect(c.until(90) { E.round(c); return made.allSatisfy { state($0)?.state == .completed } }, "each carried out, one after the other: \(states(c, r.id)) \(E.wakes(c))")
                t.expectEqual(BudgetCircuitSuite.units(c), 4)
            }
        },

        TestCase("a role's timer wakes it with its standing checks, and the next wake reads what it found last (R18)") { t in
            E.with(t) { c in
                E.agent(c, [CostCircuit.ended(10)])
                let d = try desk(c)
                try d.turn(true, by: .person)
                let r = try d.create(project: project, title: "Look at the alarms", text: "Open the alarms page; act on a red one.", role: "ceo", catchUp: .skip, inputs: RoutineInputs(), by: "you")
                _ = try d.stand(r.id, label: nil, by: "you")
                // The role's one clock, the person's word (lampd work timer): its wakes carry the checks.
                let set = WorkCommand.run(["timer", "--project", project, "--role", "ceo", "--every", "1"], paths: c.paths, caller: .person, now: Date())
                t.expectEqual(set.code, 0, set.text)
                // Ten minutes pass for its clock: since it was set, since it rang, since its last run ended.
                func due() {
                    let ago = SQLValue.text(EngineRowCodec.stamp(Date().addingTimeInterval(-600)))
                    _ = try? Store.open(c.paths).write { tx in
                        _ = try tx.query("UPDATE roleTimers SET lastAt = ?, createdAt = ?", [ago, ago])
                        _ = try tx.query("UPDATE runs SET launchedAt = ?, startedAt = ?, endedAt = ? WHERE endedAt IS NOT NULL", [ago, ago, ago])
                    }
                }
                due()
                E.round(c)
                aged(c)
                E.round(c)
                t.expect(E.over(c), "woken by its timer: \(E.runs(c).map(\.state)) \(E.wakes(c))")
                t.expect(E.told(c).contains("Standing checks:") && E.told(c).contains("Look at the alarms") && E.told(c).contains("lampd routine report --routine"), "its checks: \(E.told(c).suffix(800))")
                // What it found, said by the role, is read at its next wake.
                _ = try d.report(r.id, .nothingNeeded, note: nil, asker: .role(project: project, role: "ceo"))
                E.round(c, 2)
                due()
                E.round(c)
                aged(c)
                E.round(c)
                t.expect(E.over(c, 2), "woken again: \(E.runs(c).map(\.state)) \(E.wakes(c))")
                t.expect(E.told(c).components(separatedBy: "Standing checks:").count == 3 && E.told(c).contains("nothing needed."), "with the last finding: \(E.told(c).suffix(500))")
                t.expect(E.wakes(c).allSatisfy { $0.hasPrefix("heartbeat_timer") }, "\(E.wakes(c))")
            }
        },

        TestCase("a role offers to repeat the task it finished; the Mac's yes makes one routine with its clock, which then runs by itself; a cancelled task's offer is withdrawn (A-I33)") { t in
            E.with(t) { c in
                E.agent(c, [CostCircuit.ended(10)])
                E.runNow(c, "Write the weekly sales note.")
                E.round(c)
                t.expect(E.over(c), "a task of the director's: \(E.runs(c).map(\.state))")
                E.round(c, 2)
                guard let task = TaskLedger(paths: c.paths).snapshot().all.first(where: { $0.team?.role == "ceo" && $0.status == .done })?.id else { return t.fail("no task done: \(TaskLedger(paths: c.paths).snapshot().all.map(\.status))") }
                // What its run may call, by itself and without asking.
                t.expectNil(RunScope(project: project, role: "ceo").refusal(["routine", "offer", "--task", task], state: { RegistroState() }, product: { _ in nil }))
                t.expect(AgentCommands.allowed.contains("Bash(lampd routine offer:*)"), "\(AgentCommands.allowed)")
                let d = try desk(c)
                let offer = RoutineDesk.Offer(title: "Weekly sales note", instructions: "Write the week's sales in one item.", message: "This looks weekly.",
                                              cadence: try RoutineCadence(.weekly, dayOfWeek: .monday, time: "09:00"))
                guard let offered = d.task(task) else { return t.fail("not a task of a role") }
                try d.offer(offered, offer, asker: .role(project: project, role: "ceo"))
                let link = RoutineLink(paths: c.paths, asker: .person)
                t.expectEqual(link.wire().offers.map { "\($0.id) \($0.title) \($0.cron)" }, ["\(task) Weekly sales note 0 9 * * 1"])
                let answer = link.act(RoutineAction(verb: .offer, offer: task, yes: true, zone: "Europe/Rome"))
                guard let made = answer.routine else { return t.fail("no routine: \(answer)") }
                t.expectEqual(link.act(RoutineAction(verb: .offer, offer: task, yes: true, zone: "Europe/Rome")).routine, made, "pressed twice, one routine")
                t.expectEqual(try d.triggers(made).map { "\($0.cron ?? "") \($0.timezone ?? "")" }, ["0 9 * * 1 Europe/Rome"])
                t.expectEqual(link.wire().offers.count, 0)
                // It runs as any routine: Run now, here, for the proof.
                _ = try d.fire(made, key: nil, given: [:], by: "you")
                t.expect(c.until(30) { E.round(c); return states(c, made) == ["completed"] }, "carried out: \(states(c, made)) \(E.wakes(c))")
                t.expect(E.told(c).contains("A routine: Weekly sales note") && E.told(c).contains("Write the week's sales in one item."), "\(E.told(c).suffix(400))")
                // A task that did not end well: its offer goes.
                E.agent(c, ["exit 1"])
                E.runNow(c, "Try the import.")
                E.round(c)
                t.expect(c.until(30) { E.round(c); return TaskLedger(paths: c.paths).snapshot().all.contains { $0.team?.role == "ceo" && [.failed, .unknown].contains($0.status) } }, "a task that failed")
                if let failed = TaskLedger(paths: c.paths).snapshot().all.first(where: { $0.team?.role == "ceo" && [.failed, .unknown].contains($0.status) })?.id {
                    _ = try? Store.open(c.paths).write { try $0.query("INSERT INTO routineOffers (item, project, role, offer, state, version, createdAt, updatedAt) VALUES (?, ?, 'ceo', ?, 'open', 1, ?, ?)",
                                                                       [.text(failed), .text(project), .text(RoutineDesk.json(offer)), .text(EngineRowCodec.stamp(Date())), .text(EngineRowCodec.stamp(Date()))]) }
                    t.expectEqual(try d.openOffers(), [failed])
                    E.round(c)
                    t.expectEqual(try d.openOffers(), [], "withdrawn")
                }
            }
        },

        TestCase("the person's own road, the Mac's (lampd mac-link under their login): a routine made, turned on and run now is carried out, the clock off; an agent on that road is refused (G4b)") { t in
            E.with(t) { c in
                E.agent(c, [CostCircuit.ended(10)])
                // What `lampd mac-link` does with the Mac's line, as the person its login makes it.
                let mac = RoutineLink(paths: c.paths, asker: .person)
                let made = mac.act(RoutineAction(verb: .create, draft: RoutineDraftWire(project: project, title: "Check the sitemap", text: "Count the sitemap's pages.", role: "ceo",
                                                                                        cron: "*/2 * * * *", zone: "Europe/Rome")))
                guard let id = made.routine, made.why == nil else { return t.fail("not made: \(made)") }
                t.expectEqual(try desk(c).routine(id)?.state, .paused, "made off, as the Mac makes it")
                t.expectNil(mac.act(RoutineAction(verb: .resume, routine: id)).why)
                t.expectEqual(try desk(c).triggers(id).map { $0.cron ?? "" }, ["*/2 * * * *"])
                let ran = mac.act(RoutineAction(verb: .run, routine: id))
                t.expectEqual(ran.runs?.first?.state, .received, "\(ran)")
                t.expect(c.until(30) { E.round(c); return states(c, id) == ["completed"] }, "carried out with the clock off: \(states(c, id)) \(E.wakes(c))")
                t.expect(E.told(c).contains("A routine: Check the sitemap"), "\(E.told(c).suffix(300))")
                t.expect(mac.wire().carries, "and the Mac is told runs are carried out")
                // Anybody else on that road is told no, and nothing is made.
                let agent = RoutineLink(paths: c.paths, asker: .agent).act(RoutineAction(verb: .run, routine: id))
                t.expectEqual(agent.why, "only the person does this from the Mac")
                t.expectEqual(try desk(c).runs(id).count, 1)
            }
        },

        TestCase("routines of a role that is not the director, at the rehearsal's grain: every two minutes, every hour, every morning, in the person's zone; each moment a run of that role, and the next armed (P1 + P5)") { t in
            E.with(t) { c in
                E.agent(c, [CostCircuit.ended(10)])
                // The person's word that the team's roles start by themselves (P1).
                t.expectEqual(TeamCommand.roles(paths: c.paths, project: project, word: RoleSwitch.on, by: "person", now: Date()).code, 0)
                let d = try desk(c)
                try d.turn(true, by: .person)
                let zone = "Europe/Rome"
                var made: [(id: String, trigger: String, cron: String)] = []
                for (title, cron) in [("Match reports", "*/2 * * * *"), ("Hourly mirror", "0 * * * *"), ("Morning note", "0 8 * * *")] {
                    let r = try d.create(project: project, title: title, text: "\(title): do it now.", role: "qa", catchUp: .skip, inputs: RoutineInputs(), by: "you")
                    made.append((r.id, try d.schedule(r.id, cron: cron, zone: zone, label: nil).id, cron))
                }
                // Each one's moment has come: what an hour and a night would bring, brought now.
                let past = SQLValue.text(EngineRowCodec.stamp(Date().addingTimeInterval(-1)))
                _ = try Store.open(c.paths).write { tx in for m in made { _ = try tx.query("UPDATE routineTriggers SET nextAt = ? WHERE id = ?", [past, .text(m.trigger)]) } }
                t.expect(c.until(120) { E.round(c); return made.allSatisfy { states(c, $0.id) == ["completed"] } },
                         "each carried out by qa: \(made.map { states(c, $0.id) }) \(E.wakes(c)) \(E.runs(c).map { "\($0.role ?? "-") \($0.state.rawValue)" })")
                t.expect(E.runs(c).count == 3 && E.runs(c).allSatisfy { $0.role == "qa" }, "three runs, all qa's: \(E.runs(c).map(\.role))")
                t.expect(E.told(c).contains("You are qa") && E.told(c).contains("Morning note: do it now."), "\(E.told(c).suffix(300))")
                // And each is armed for its next moment, as its clock in Rome says.
                for m in made {
                    let next = try d.trigger(m.trigger)?.nextAt
                    let expected = try CronClock(Cron(m.cron), zone: zone).next(after: Date())
                    t.expectEqual(next, expected, "\(m.cron)")
                }
            }
        },

        TestCase("a routine of a project lampd does not run the roles of fails with why, and wakes nobody") { t in
            E.with(t) { c in
                E.agent(c, [CostCircuit.ended(10)])
                let d = try desk(c)
                let r = try d.create(project: "elsewhere", title: "Tidy", text: nil, role: "ceo", catchUp: .skip, inputs: RoutineInputs(), by: "you")
                _ = try d.fire(r.id, key: nil, given: [:], by: "you")
                E.round(c)
                let run = try d.runs(r.id).first
                t.expectEqual(run?.state, .failed)
                t.expectEqual(run?.error, "elsewhere is not one of the teams lampd runs (lampd config: teams)")
                t.expectEqual(E.wakes(c), [])
                t.expectEqual(BudgetCircuitSuite.units(c), 0)
            }
        },
    ])
}
