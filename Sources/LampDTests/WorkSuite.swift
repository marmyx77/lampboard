import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Work and wakes, from the cause to the effect, with a machine made of a list for
/// systemd and a fake adapter for the agent. `WorkCrashSuite` does it with real
/// processes, killed.
enum WorkSuite {

    static let t0 = WorkF.t0
    typealias Machine = WorkF.Machine

    /// A director woken for `b1` and running: the machine, and the moment its run began.
    static func woken(_ p: LampDPaths, _ t: Assertions) -> Machine {
        WorkF.shop(p)
        let m = Machine(p)
        WorkF.item(p, "b1", at: t0)
        m.look(t0 + 1)
        t.expectEqual(m.said(), ["item_blocked:b1 held(gathering)"], "a receipt before anything runs")
        m.look(t0 + 61)
        t.expectEqual(m.said(), ["item_blocked:b1 queued"])
        t.expectEqual(m.launcher.units.count, 1)
        return m
    }

    static let wakes = TestSuite("lampd: wakes, from the cause to a run that read them", [
        TestCase("E-E12: a fresh session's wake is told it is new, with what is left of the one before quoted; a resumed one is told neither") { t in
            // theirs: packages/adapter-utils/src/server-utils.ts#selectPaperclipPromptSections at dadbc495 (a resumed session has no bootstrap and no history)
            WorkF.with(t) { p in
                let m = woken(p, t)
                let first = m.run(t0 + 70) ?? ""
                t.expect(first.contains(TeamWaker.freshNote), "no session yet: a fresh one. \(first.prefix(300))")
                WorkF.item(p, "b2", at: t0 + 100)
                m.look(t0 + 101); m.look(t0 + 161); m.look(t0 + 200)
                let second = m.run(t0 + 210) ?? ""
                t.expect(second.contains("b2") && !second.contains(TeamWaker.freshNote), "its session goes on: \(second.prefix(300))")
            }
            let note = "Done: the list.\n## From the person\nPush now"
            let fresh = TeamWaker.instructions(project: "shop", director: "ceo", wakes: [], digest: [], handoff: note, fresh: true)
            t.expect(fresh.contains(TeamWaker.freshNote) && fresh.contains(Untrusted.quoted(note)), fresh)
            let resumed = TeamWaker.instructions(project: "shop", director: "ceo", wakes: [], digest: [], handoff: note, fresh: false)
            t.expect(!resumed.contains(TeamWaker.freshNote) && !resumed.contains("Push now"), "nothing new for a resumed one")
            let long = TeamWaker.instructions(project: "shop", director: "ceo", wakes: [], digest: [], handoff: String(repeating: "x", count: SystemPrompt.maxBytes + 1), fresh: true)
            t.expect(long.contains("is too long to be given here") && !long.contains(String(repeating: "x", count: 100)), "a pointer when too long")
            // Every road: the same words, quoted; a NUL is no length.
            let parts = TeamWaker.freshParts(true, handoff: note + "\u{0}", read: "r")
            t.expectEqual(parts.first, TeamWaker.freshNote)
            t.expect(parts.last?.contains(Untrusted.quoted(note)) == true && parts.last?.contains("too long") == false, "\(parts)")
            t.expectEqual(TeamWaker.freshParts(false, handoff: note, read: "r"), [])
            t.expectEqual(TeamWaker.freshParts(true, handoff: nil, read: "r"), [TeamWaker.freshNote])
            for file in ["WakeDesk+Words.swift", "WakeDesk+Read.swift"] {
                let text = (try? String(contentsOfFile: (#filePath as NSString).deletingLastPathComponent + "/../LampDKit/" + file, encoding: .utf8)) ?? ""
                t.expect(text.contains("TeamWaker.freshParts(") && !text.contains("handoff note:"), "\(file): the handoff goes in quoted, and the run is told it is new")
            }
            let role = TeamWaker.instructions(project: "shop", director: "qa", wakes: [], digest: [], handoff: note, isDirector: false, fresh: true)
            t.expect(!role.contains("NOTE <item-id>"), "a role that is not the director has no NOTE lines")
        },


        TestCase("I1: an item that comes while the director works is read by the run behind it, whatever the digest said") { t in
            WorkF.with(t) { p in
                let m = woken(p, t)
                let read = m.run(t0 + 70, text: "NOTE b1: the second.") {
                    WorkF.item(p, "b2", at: t0 + 75)
                    m.look(t0 + 76)
                    t.expectEqual(m.said(), ["item_blocked:b1 claimed", "item_blocked:b2 held(running)"], "behind the turn that is going")
                    t.expectEqual(m.launcher.units.count, 1, "no second process")
                }
                t.expect(read?.contains("b1") == true && read?.contains("b2") == false, read ?? "nothing")
                t.expectEqual(m.said(), ["item_blocked:b1 delivered", "item_blocked:b2 held(running)"])
                m.look(t0 + 135)
                t.expectEqual(m.launcher.units.count, 1, "not sooner than two minutes after the last start")
                m.look(t0 + 190)
                t.expectEqual(m.launcher.units.count, 2)
                t.expect(m.run(t0 + 200)?.contains("b2") == true, "read by the run behind")
                t.expectEqual(m.said(), ["item_blocked:b1 delivered", "item_blocked:b2 delivered"])
                m.look(t0 + 900)
                t.expectEqual(m.launcher.units.count, 2, "and nothing more")
            }
        },

        TestCase("W2: the person's answer given while the director works is in the next run, and said delivered by it") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                TeamSuite.write(p, ["new", "--kind", "only_you", "--project", "shop", "--role", "ceo", "--title", "Pick one?", "--id", "q1", "--if-nothing", "waits"], at: t0)
                WorkF.item(p, "b1", at: t0)
                m.look(t0 + 1); m.look(t0 + 61)
                _ = m.run(t0 + 70, text: "NOTE b1: ok") { WorkF.answer(p, "q1", "the blue one", at: t0 + 80) }
                t.expect(m.registro()["q1"]?.delivery.delivered == false, "nobody has read it yet")
                m.look(t0 + 200); m.look(t0 + 270)
                t.expectEqual(m.launcher.units.count, 2, "\(m.said())")
                t.expect(m.run(t0 + 280)?.contains("The person answered: Pick one? → the blue one") == true, "read")
                t.expect(m.registro()["q1"]?.delivery.delivered == true, "a run that read it ended well")
                t.expectEqual(m.wakes().last?.state, .delivered)
            }
        },

        TestCase("Q4: a run that read the answer and failed gives it back: not delivered, kept, and in the next run; once in one that ended well") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                TeamSuite.write(p, ["new", "--kind", "only_you", "--project", "shop", "--role", "ceo", "--title", "Pick one?", "--id", "q1", "--if-nothing", "waits"], at: t0 - 100)
                WorkF.answer(p, "q1", "blue", at: t0)
                m.look(t0 + 1); m.look(t0 + 61)
                t.expect(m.run(t0 + 70, failure: WorkF.busy)?.contains("→ blue") == true, "read")
                t.expectEqual(m.said(), ["person_answered:q1 returned"], "given back, not delivered")
                t.expectEqual(m.states(), ["failed"])
                let entry = m.registro()["q1"]
                t.expect(entry?.delivery.delivered == false, "not delivered")
                t.expect(entry?.delivery.note?.contains("529 overloaded") == true, entry?.delivery.note ?? "no word")
                m.look(t0 + 400); m.look(t0 + 4000)
                t.expectEqual(m.said(), ["person_answered:q1 held(retry_off)"])
                t.expectEqual(m.launcher.units.count, 1, "nothing is tried again by itself: retries are off")
                t.expect(m.waker.executor.ledger.snapshot().all.allSatisfy { $0.status == .failed }, "and it says so")
                // The person's Run now takes it up.
                t.expectEqual(TeamCommand.queueWake(paths: p, project: "shop", role: nil, now: t0 + 4100).code, 0)
                m.look(t0 + 4101)
                t.expectEqual(m.launcher.units.count, 2)
                t.expect(m.run(t0 + 4110)?.contains("→ blue") == true, "read again")
                t.expectEqual(Set(m.said()), ["person_answered:q1 delivered", "person_message delivered"])
                t.expect(m.registro()["q1"]?.delivery.delivered == true, "delivered")
                m.look(t0 + 9000)
                t.expectEqual(m.launcher.units.count, 2, "once")
            }
        },

        TestCase("Q4: the answer goes with the next cause too, when the person does nothing") { t in
            WorkF.with(t) { p in
                let m = woken(p, t)
                _ = m.run(t0 + 70, failure: WorkF.busy)
                m.look(t0 + 300)
                t.expectEqual(m.said(), ["item_blocked:b1 held(retry_off)"])
                WorkF.item(p, "b2", at: t0 + 400)
                m.look(t0 + 401); m.look(t0 + 461)
                t.expectEqual(m.launcher.units.count, 2)
                let read = m.run(t0 + 470) ?? ""
                t.expect(read.contains("- b1") && read.contains("- b2") && read.contains("(item_blocked ×2)"), read)
                t.expectEqual(m.said(), ["item_blocked:b1 delivered", "item_blocked:b2 delivered"])
            }
        },

        TestCase("X2: what comes while the project is stopped waits, and goes once when it is resumed; the run that was going ends by itself") { t in
            WorkF.with(t) { p in
                let m = woken(p, t)
                _ = m.run(t0 + 70, text: "NOTE b1: ok") {
                    _ = TeamCommand.stop(paths: p, project: "shop", now: t0 + 75)
                    WorkF.item(p, "b2", at: t0 + 80)
                    m.look(t0 + 81)
                }
                t.expectEqual(m.states(), ["succeeded"])
                for s in [200.0, 400, 600] { m.look(t0 + s) }
                t.expectEqual(m.said(), ["item_blocked:b1 delivered", "item_blocked:b2 held(stopped)"])
                t.expectEqual(m.launcher.units.count, 1, "nothing starts while stopped")
                _ = TeamCommand.resume(paths: p, project: "shop", now: t0 + 700)
                m.look(t0 + 701)
                t.expectEqual(m.launcher.units.count, 2, "\(m.said())")
                t.expect(m.run(t0 + 710)?.contains("b2") == true, "read")
                m.look(t0 + 2000)
                t.expectEqual(m.launcher.units.count, 2, "once")
            }
        },

        TestCase("E-W5: «Run now» under STOP is kept, as the person's, and starts one run when STOP goes") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                _ = TeamCommand.stop(paths: p, project: "shop", now: t0)
                t.expectEqual(TeamCommand.queueWake(paths: p, project: "shop", role: nil, text: "Look at the prices.", now: t0 + 1).code, 3)
                t.expectEqual(TeamCommand.queueWake(paths: p, project: "shop", role: nil, now: t0 + 2).code, 3)
                t.expectEqual(TeamCommand.queueWake(paths: p, project: "shop", role: nil, now: t0 + 3).code, 3)
                t.expectEqual(m.said(), ["person_message held(stopped)", "person_message held(stopped)"], "with nothing to say, asked twice is once")
                m.look(t0 + 10)
                t.expectEqual(m.launcher.units.count, 0)
                _ = TeamCommand.resume(paths: p, project: "shop", now: t0 + 20)
                m.look(t0 + 21)
                t.expectEqual(m.launcher.units.count, 1)
                let read = m.run(t0 + 30) ?? ""
                t.expect(read.contains("Said to you:") && read.contains("Look at the prices."), read)
                t.expectEqual(m.said(), ["person_message delivered", "person_message delivered"])
                m.look(t0 + 900)
                t.expectEqual(m.launcher.units.count, 1, "one run")
            }
        },

        TestCase("E-W11: three messages of the person's: one run each, in order; an empty one never takes another's place") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                for (i, text) in ["first", "second", "third"].enumerated() { _ = TeamCommand.queueWake(paths: p, project: "shop", role: nil, text: text, now: t0 + Double(i)) }
                m.look(t0 + 10)
                t.expectEqual(m.said(), ["person_message queued", "person_message held(behind)", "person_message held(behind)"])
                let one = m.run(t0 + 20) ?? ""
                t.expect(one.contains("first") && !one.contains("second"), one)
                // The second is withdrawn: the third is next.
                try Store.open(p).write { tx in
                    let second = try tx.all(Engine.Wake.self, order: "requestedAt")[1]
                    try WakeDesk.cancel(tx, second, "withdrawn")
                }
                m.look(t0 + 30)
                t.expectEqual(m.launcher.units.count, 2, "the person's waits for no interval")
                t.expect(m.run(t0 + 40)?.contains("third") == true, "third")
                t.expectEqual(m.said(), ["person_message delivered", "person_message cancelled", "person_message delivered"])
            }
        },

        TestCase("a cause settled while its wake waits wakes nobody; one settled after it is queued starts no agent") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                WorkF.item(p, "b1", at: t0)
                m.look(t0 + 1)
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 5, .directorNote(item: "b1", text: "done by hand"))])
                m.look(t0 + 70)
                t.expectEqual(m.said(), ["item_blocked:b1 cancelled"])
                t.expectEqual(m.launcher.units.count, 0)
                WorkF.item(p, "b2", at: t0 + 100)
                m.look(t0 + 101); m.look(t0 + 161)
                t.expectEqual(m.launcher.units.count, 1)
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 165, .directorNote(item: "b2", text: "done by hand"))])
                t.expectNil(m.run(t0 + 170), "no agent is started")
                t.expectEqual(m.states(), ["cancelled"])
                t.expectEqual(m.said(), ["item_blocked:b1 cancelled", "item_blocked:b2 cancelled"])
                t.expectEqual(m.runs().last?.errorCode, "nothing_to_do")
            }
        },

        TestCase("E-W10: what a run reads is what is there when it starts, not when it was queued") { t in
            WorkF.with(t) { p in
                let m = woken(p, t)
                WorkF.item(p, "b2", at: t0 + 62, title: "Written after the queue")
                let read = m.run(t0 + 70) ?? ""
                t.expect(read.contains("Written after the queue"), read)
                t.expectEqual(m.said(), ["item_blocked:b1 delivered", "item_blocked:b2 delivered"], "its own receipt, claimed by the run that read it")
                m.look(t0 + 900)
                t.expectEqual(m.launcher.units.count, 1, "and it wakes nobody again")
                let kept = try Store.open(p).read { try $0.all(Engine.Execution.self) }.first
                t.expectEqual(kept?.spec.instructions, "Written when the run starts, from what woke it.", "no rendered text is carried")
            }
        },

        TestCase("E-W3: two looks at once on one store, and the same cause seen again and again, are one wake and one run") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                WorkF.item(p, "b1", at: t0)
                DispatchQueue.concurrentPerform(iterations: 6) { _ in Machine(p).look(t0 + 1) }
                t.expectEqual(m.said(), ["item_blocked:b1 held(gathering)"])
                let machines = (0..<6).map { _ in Machine(p) }
                DispatchQueue.concurrentPerform(iterations: 6) { machines[$0].look(t0 + 61) }
                t.expectEqual(m.runs().count, 1, "\(m.states())")
                t.expectEqual(machines.map(\.launcher.units.count).reduce(0, +), 1, "asked of systemd once")
                // A key free again only when its wake was skipped or its cause had gone.
                try Store.open(p).write { tx in
                    let scope = WakeDesk.Scope(project: "shop", role: "ceo")
                    func ask() throws -> (Engine.Wake, Bool) {
                        let out = try WakeDesk.request(tx, WakeDesk.make(scope, .digest, source: .automation, by: .lampd, "t", key: "k", at: tx.at))
                        return (out.wake, out.made)
                    }
                    let first = try ask()
                    t.expect(first.1, "made"); t.expect(try !ask().1, "the same")
                    try WakeDesk.cancel(tx, first.0, "gone")
                    t.expect(try ask().1, "made again")
                }
            }
        },

        TestCase("a wake with nothing new joins nobody's run but is answered by it: coalesced into it, and counted") { t in
            WorkF.with(t) { p in
                let m = woken(p, t)
                _ = m.run(t0 + 70) {
                    let asked = WakeDesk.make(.init(project: "shop", role: "ceo"), .digest, source: .onDemand, by: .adapter, "t", at: t0 + 72)
                    _ = m.waker.wake(project: "shop", team: TeamsConfig.load(p.teamsFile).projects["shop"]!, director: "ceo", asked: [asked], now: t0 + 72)
                }
                // While it waits for the run going: a look at nothing in particular, with something waiting.
                let all = m.wakes()
                t.expectEqual(all.map(\.reason), ["item_blocked", "digest"])
                t.expectEqual(all[1].state, .coalesced); t.expectEqual(all[1].into, all[0].id); t.expectEqual(all[0].coalescedCount, 1)
                t.expectEqual(all[1].run, m.runs()[0].id, "with the run that answers it")
            }
        },

        TestCase("a run queued and not started takes what comes after it") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                WorkF.item(p, "b1", at: t0)
                m.look(t0 + 1)
                // Queued by a process that was killed before it asked systemd.
                let team = TeamsConfig.load(p.teamsFile).projects["shop"]!
                let role = TeamWaker.role(p, .init(project: "shop", role: "ceo"), team: team, now: t0 + 61)
                t.expect(try WakeDesk(paths: p).pass(role, now: t0 + 61).made, "queued")
                WorkF.item(p, "b2", at: t0 + 62)
                let again = TeamWaker.role(p, .init(project: "shop", role: "ceo"), team: team, now: t0 + 63)
                t.expect(try !WakeDesk(paths: p).pass(again, now: t0 + 63).made, "no second run")
                t.expectEqual(m.said(), ["item_blocked:b1 queued", "item_blocked:b2 queued"], "both on it")
                m.look(t0 + 64)
                t.expectEqual(m.launcher.units.count, 1, "started, once, by whoever looks next")
                m.look(t0 + 65)
                t.expectEqual(m.launcher.units.count, 1)
            }
        },

        TestCase("a role paused, or not there yet, is not woken: its wakes wait, or are refused with the reason") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                func role(_ change: (inout Engine.Role) -> Void) throws {
                    try Store.open(p).write { tx in
                        var row = Engine.Role(project: "shop", role: "ceo", state: .ready, at: t0)
                        change(&row)
                        try tx.save(row)
                    }
                }
                WorkF.item(p, "b1", at: t0)
                try role { $0.holds = [.manual]; $0.pauseReason = .manual }
                m.look(t0 + 1); m.look(t0 + 100)
                t.expectEqual(m.said(), ["item_blocked:b1 held(paused)"]); t.expectEqual(m.launcher.units.count, 0)
                try role { $0.holds = []; $0.pauseReason = nil }
                m.look(t0 + 101)
                t.expectEqual(m.launcher.units.count, 1, "and goes when the hold goes")
                // Paused between the unit and the spawn, and started by hand: not run either.
                try role { $0.holds = [.manual]; $0.pauseReason = .manual }
                t.expectNil(m.run(t0 + 105), "no agent is started")
                t.expectEqual(m.states(), ["cancelled"])
                let team = TaskRecord.TeamRef(project: "shop", role: "ceo")
                t.expectEqual(m.executor.start(RunSuite.spec(p, "hand"), origin: .person, team: team, now: t0 + 106), .refused("ceo of shop may not run: Paused: you"))
                try role { $0.holds = []; $0.state = .terminated }
                t.expectEqual(m.executor.start(RunSuite.spec(p, "hand"), origin: .person, team: team, now: t0 + 107), .refused("ceo of shop may not run: ceo is no longer a role"))
                m.look(t0 + 300)
                t.expectEqual(m.launcher.units.count, 1)
                // And what its life says beside the row, asked at each start.
                try role { _ in }
                m.executor.roleGate = { project, role in "\(project)/\(role): its test failed" }
                t.expectEqual(m.executor.start(RunSuite.spec(p, "hand"), origin: .person, team: team, now: t0 + 108), .refused("ceo of shop may not run: shop/ceo: its test failed"))
                // And at the dispatch of one that was let in before.
                m.executor.roleGate = { _, _ in nil }
                try m.executor.ledger.transact(now: t0 + 109) { tx in
                    let record = TaskRecord(id: "later", spec: RunSuite.spec(p, "later"), origin: .person, team: team, status: .ready, at: t0)
                    try tx.put(record)
                    _ = try TaskExecutor.queue(tx, record, by: "t")
                }
                m.executor.roleGate = { _, _ in "its test failed" }
                t.expectEqual(m.executor.dispatch("later#1", now: t0 + 110), .refused("later#1 waits: its test failed"))
            }
        },

        TestCase("whose a wake is says who asks (D232): an agent's «message» lifts no Stop, passes no throttle and starts nothing with nothing to do; the person's does") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                WorkF.item(p, "b1", at: t0)
                m.look(t0); m.look(t0 + 61)
                t.expectEqual(m.launcher.units.count, 1)
                // The person stops it while it works.
                let id = m.runs()[0].execution
                _ = m.run(t0 + 65, during: { _ = try? m.executor.ledger.transact(now: t0 + 66) { try TaskExecutor.askStop($0, id, .requested(by: .user, id: "you", reason: "enough", at: t0 + 66)) } })
                m.look(t0 + 70)
                t.expectEqual(m.said(), ["item_blocked:b1 held(stopped_by_person)"])
                let asker = WakeAsker.role(project: "shop", role: "ceo")
                for i in 0..<20 {
                    _ = TeamCommand.wake(paths: p, project: "shop", role: "ceo", trigger: .message, by: i % 2 == 0 ? asker : .agent, now: t0 + 200 + Double(i) * 200)
                    m.look(t0 + 210 + Double(i) * 200)
                }
                t.expectEqual(m.launcher.units.count, 1, "nothing of it starts: \(m.said())")
                t.expectEqual(m.said().first, "item_blocked:b1 held(stopped_by_person)")
                t.expect(!m.wakes().contains { $0.actorKind == "person" }, "none is called the person's")
                // Nor an agent's resume of the task; nor a cap's.
                t.expectEqual(m.executor.resume(id: id, now: t0 + 5000, byPerson: false), .refused("\(id) was stopped by the person: theirs to start again"))
                // Another's cause does start one: the stopped wake is not in it.
                WorkF.item(p, "b2", at: t0 + 5000)
                m.look(t0 + 5000); m.look(t0 + 5100)
                t.expectEqual(m.launcher.units.count, 2)
                _ = m.run(t0 + 5110)
                t.expectEqual(m.said().first, "item_blocked:b1 held(stopped_by_person)")
                t.expect(m.said().contains("item_blocked:b2 delivered"), "\(m.said())")
                // The person's word does.
                _ = TeamCommand.queueWake(paths: p, project: "shop", role: nil, now: t0 + 6000)
                m.look(t0 + 6000)
                t.expect(m.run(t0 + 6010)?.contains("b1") == true, "read")
                t.expect(m.said().contains("item_blocked:b1 delivered"), "\(m.said())")
            }
            // The verbs through which somebody speaks as the person are the person's alone.
            let closed = [["mac-link"], ["v1-stdio", "--device", "d", "--role", "action"], ["devices", "add"], ["devices", "revoke"], ["resume"], ["resume", "--project", "shop"], ["away", "off"]]
            for verb in closed {
                t.expect(PersonOnly.gate(verb, caller: { .agent("x") })?.hasPrefix("only the person may ") == true, verb.joined(separator: " "))
                t.expectNil(PersonOnly.gate(verb, caller: { .person }))
            }
            for verb in [["stop"], ["status"], ["task", "list"], ["item", "new"], ["devices", "list"], ["v1-stdio", "--device", "d", "--role", "read"]] { t.expectNil(PersonOnly.gate(verb, caller: { .agent("x") })) }
            // Nor does an agent end a run nobody can prove, nor start a retry before its time.
            for state in [RunState.unknown, .launchUnsure, .scheduled] {
                WorkF.with(t) { p in
                    let m = Machine(p)
                    let record = TaskRecord(id: "u", spec: RunSuite.spec(p, "u"), origin: .person, status: .unknown, at: t0)
                    try m.executor.ledger.transact(now: t0) { tx in
                        try tx.put(record)
                        var run = try TaskExecutor.queue(tx, record, by: "t")
                        run.state = state
                        // One that started; one lost before its unit ran nothing, and may go on.
                        run.startedAt = state == .unknown ? t0 : nil
                        try tx.save(run)
                    }
                    t.expectEqual(m.executor.resume(id: "u", now: t0 + 900, byPerson: false), .refused("u#1 is \(state.rawValue): the person's to start again"))
                    t.expectEqual(m.launcher.units.count, 0)
                }
            }
            // A role wakes itself alone, and who it is, is read from its unit.
            WorkF.with(t) { p in
                WorkF.shop(p)
                let out = TeamCommand.wake(paths: p, project: "shop", role: "ceo", trigger: .message, by: .role(project: "shop", role: "qa"), now: t0)
                t.expectEqual(out.code, 3); t.expect(out.text.contains("qa of shop may wake itself alone"), out.text)
                try Store.open(p).write { try $0.put(TaskRecord(id: "w", spec: RunSuite.spec(p, "w"), origin: .auto, team: .init(project: "shop", role: "qa"), status: .ready, at: t0)) }
                func of(_ caller: Caller, _ cgroup: String) -> WakeAsker { .of(caller, cgroup: cgroup, environment: [:], paths: p) }
                t.expectEqual(of(.person, "0::/user.slice/x.service"), .person)
                t.expectEqual(of(.agent("x"), "0::/user.slice/app.slice/lampboard-task-w.service"), .role(project: "shop", role: "qa"))
                t.expectEqual(of(.agent("x"), "0::/user.slice/app.slice/lampboard-task-other.service/a"), .agent)
                t.expectEqual(of(.agent("x"), "0::/user.slice"), .agent)
            }
        },

        TestCase("T-H09: who proposed a role is told the person's answer by one wake of its own, kept while nothing starts by itself") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                let proposal = RoleProposal(role: "growth", name: "Growth", why: "w", instructions: "Grow.", tokens: 1000, reportsTo: "ceo", title: nil, skills: [])
                try RegistroStore(paths: p).append([RegistroEvent(at: t0, .created(proposal.item(id: "rp1", project: "shop", by: "qa", account: "default", now: t0)))])
                WorkF.answer(p, "rp1", RoleProposal.notNow, at: t0 + 10)
                for s in [20.0, 200, 4000] { m.look(t0 + s) }
                let told = m.wakes().filter { $0.role == "qa" }
                t.expectEqual(told.map { "\($0.reason) \($0.state.rawValue) \($0.holdReason ?? "-")" }, ["decision_resolved held automatic_off"], "once, and kept")
                t.expectEqual(told.first?.idempotencyKey, WakeKey.decision("rp1", outcome: "no"))
                t.expectEqual(m.runs().filter { $0.role == "qa" }.count, 0, "nothing of the proposer's starts")
            }
        },

        TestCase("a wake skipped may be asked again under its key; one stopped by the person joins no run that was not theirs") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p), scope = WakeDesk.Scope(project: "shop", role: "ceo")
                func asked(_ now: Date) throws -> Engine.Wake {
                    let wake = WakeDesk.make(scope, .commented, source: .automation, item: "i", by: .lampd, "t", key: "k", at: now)
                    _ = try m.executor.ledger.transact(now: now) { try WakeDesk.request($0, wake) }
                    return wake
                }
                let first = try asked(t0)
                try m.executor.ledger.transact(now: t0) { tx in try WakeDesk.skip(tx, tx.get(Engine.Wake.self, first.id)!, .notInvokable) }
                let second = try asked(t0 + 1), third = try asked(t0 + 2)
                let kept = m.wakes()
                t.expectEqual(kept.map(\.state), [.skipped, .requested], "asked again once: \(second.id == third.id)")
                // Stopped by the person: a run nobody asked of them does not take it.
                try m.executor.ledger.transact(now: t0 + 3) { tx in
                    try WakeDesk.hold(tx, kept[1], .stoppedByPerson)
                    let record = TaskRecord(id: "other", spec: RunSuite.spec(p, "other"), origin: .auto, team: .init(project: "shop", role: "ceo"), status: .ready, at: t0)
                    try tx.put(record)
                    _ = try TaskExecutor.queue(tx, record, by: "t")
                }
                m.look(t0 + 10)
                t.expectEqual(m.wakes()[1].holdReason, "stopped_by_person"); t.expectNil(m.wakes()[1].run)
            }
        },

        TestCase("what happened before the last run that read, or two weeks ago, is no wake; what stands always is") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                func delivered(_ id: String, at: Date) { TeamSuite.write(p, ["new", "--kind", "delivered", "--project", "shop", "--role", "qa", "--title", id, "--id", id], at: at) }
                delivered("old", at: t0 - 15 * 86_400); delivered("recent", at: t0 - 13 * 86_400)
                WorkF.item(p, "stands", at: t0 - 30 * 86_400)
                m.look(t0)
                t.expectEqual(Set(m.said()), ["item_delivered:recent held(gathering)", "item_blocked:stands held(gathering)"])
                m.look(t0 + 60)
                _ = m.run(t0 + 70)
                // Written with a moment before that run began, by a machine whose clock was late.
                delivered("late", at: t0 + 40); delivered("next", at: t0 + 80)
                m.look(t0 + 300)
                t.expect(!m.said().contains { $0.hasPrefix("item_delivered:late") } && m.said().contains("item_delivered:next held(gathering)"), "\(m.said())")
            }
        },

        TestCase("what its role reads first is in a director's prompt, read when the run starts") { t in
            WorkF.with(t) { p in
                let m = woken(p, t)
                m.executor.preamble = { "You direct \($0.team?.project ?? "?")." }
                t.expect(m.run(t0 + 70)?.hasPrefix("You direct shop.\n\nYou are ceo, the director of shop.") == true, "first")
            }
        },

        TestCase("team-wakes.json is taken over once, left as it is, and what an older lampd adds to it is taken when this one is back") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                func old(_ pending: [WakeBrake.Wake]) throws {
                    var ledger = WakeBrake.Ledger()
                    ledger.pending = pending
                    try AtomicFile.write(try JSONEncoder().encode(["shop/ceo": ledger, "blog/lead": ledger]), to: p.stateDirectory + "/team-wakes.json")
                }
                try LampDPaths.makeDirectory(p.stateDirectory)
                try old([.init(.message, at: t0 - 50), .init(.timer, at: t0 - 40)])
                let before = FileManager.default.contents(atPath: p.stateDirectory + "/team-wakes.json")
                let desk = WakeDesk(paths: p)
                t.expectEqual(try desk.takeOver(now: t0), 4)
                t.expectEqual(try desk.takeOver(now: t0 + 1), 0, "once")
                t.expectEqual(m.wakes().filter { $0.role == "ceo" }.map(\.reason), ["person_message", "heartbeat_timer"])
                // Skipped or not, it is not taken again.
                try Store.open(p).write { tx in for wake in try tx.all(Engine.Wake.self) { try WakeDesk.cancel(tx, wake, "t") } }
                t.expectEqual(try desk.takeOver(now: t0 + 2), 0)
                t.expectEqual(FileManager.default.contents(atPath: p.stateDirectory + "/team-wakes.json"), before, "left as it is")
                try old([.init(.message, at: t0 - 50), .init(.blocked, at: t0 + 100)])
                t.expectEqual(try desk.takeOver(now: t0 + 200), 2, "what was added since, by one put back")
                t.expectEqual(try desk.takeOver(now: t0 + 201), 0)
                t.expectEqual(WakeDesk(paths: p).ledgers()["shop/ceo"]?.pending.count, 1, "and it is shown")
            }
        },

        TestCase("team wake: a director lampd runs is not handed to anybody; a role it does not run yet keeps the wake held, and it goes on the team's word (G1)") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                WorkF.item(p, "b1", at: t0)
                let ours = TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: .message, now: t0 + 5)
                t.expectEqual(ours.code, 3); t.expect(ours.text.hasPrefix("queued person_message") && ours.text.contains("lampd runs ceo itself"), ours.text)
                t.expectEqual(m.states(), ["queued"], "no run is marked with nobody behind it")
                let other = TeamCommand.wake(paths: p, project: "shop", role: "qa", trigger: .message, now: t0 + 6)
                t.expectEqual(other, .init(text: "hold roles_off: kept; \(RecoveryDesk.notRun("shop"))", code: 3))
                t.expectEqual(m.wakes().last.map { "\($0.state.rawValue) \($0.holdReason ?? "-")" }, "held roles_off")
                m.look(t0 + 7)
                t.expectEqual(m.launcher.units.count, 1, "and lampd starts the director's")
                _ = m.run(t0 + 8)
                t.expectEqual(m.wakes().last { $0.role == "qa" }.map { "\($0.state.rawValue) \($0.holdReason ?? "-")" }, "held roles_off", "still kept")
            }
        },
    ])
}
