import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The retries: off in every lampd there is, and what they do with the switch on and
/// the brakes there, which only a check can say.
enum RetrySuite {

    static let t0 = WorkF.t0
    typealias Machine = WorkF.Machine

    static func machine(_ p: LampDPaths) -> Machine {
        WorkF.shop(p)
        let m = Machine(p)
        m.executor.brakes = Set(RetrySwitch.Brake.allCases)
        WorkF.switchOn(p)
        return m
    }
    static func woken(_ p: LampDPaths, _ on: Bool = true) -> Machine {
        let m = on ? machine(p) : { WorkF.shop(p); return Machine(p) }()
        WorkF.item(p, "b1", at: t0)
        m.look(t0 + 1); m.look(t0 + 61)
        return m
    }
    static func kinds(_ p: LampDPaths, _ run: String) -> [String] { RunSuite.events(p, run).map(\.kind).filter { $0.hasPrefix("retry.") } }

    static let suite = TestSuite("lampd: retries, and the switch", [

        TestCase("off as it comes: a 529 is not tried again in an hour; with the word and no brake it is not; with every brake and no word it is not") { t in
            for (name, word, brakes) in [("as it comes", false, true), ("the word, no brake", true, false), ("the brakes alone", false, true)] {
                WorkF.with(t) { p in
                    let m = woken(p, false)
                    if word { WorkF.switchOn(p) }
                    m.executor.brakes = brakes ? Set(RetrySwitch.Brake.allCases) : []
                    _ = m.run(t0 + 70, failure: WorkF.busy)
                    for s in stride(from: 80.0, to: 3700, by: 30) { m.look(t0 + s) }
                    t.expectEqual(m.states(), ["failed"], name); t.expectEqual(m.launcher.units.count, 1, name)
                    t.expectEqual(kinds(p, m.runs()[0].id), ["retry.off"], name)
                    t.expectEqual(m.said(), ["item_blocked:b1 held(retry_off)"], name)
                    t.expectNil(try Store.open(p).read { try EngineClock.next($0, after: t0, built: m.executor.brakes) }, "no deadline of its own: \(name)")
                }
            }
        },

        TestCase("recovery takes nothing up by itself with the switch off, nor with the word alone; on, six an hour, spaced (D328, E-T9, E-R6)") { t in
            WorkF.with(t) { p in
                let store = try Store.open(p)
                let all = Set(RetrySwitch.Brake.allCases)
                func asked(_ brakes: Set<RetrySwitch.Brake>, at: Date) throws -> Date? { try Store.open(p, now: { at }).write { try TaskExecutor.recoveryAllowance(brakes: brakes)($0, "shop", "i1") } }
                t.expect(try asked(all, at: t0) != nil, "off: refused")
                WorkF.switchOn(p)
                t.expect(try asked([], at: t0) != nil, "the word with no brakes: refused")
                t.expectNil(try asked(all, at: t0), "on: the first goes")
                // Starts of that item: spaced 2, 4, 8 minutes, and six an hour.
                try store.write { tx in
                    var x = Engine.Execution(id: "e", origin: "auto", status: "done", spec: StoreChild.spec("e"), createdAt: t0, updatedAt: t0)
                    x.project = "shop"; x.item = "i1"
                    try tx.insert(x)
                    for n in 1...6 { try tx.insert(Engine.Run(execution: "e", n: n, project: "shop", role: "ceo", state: .failed, unit: "u", account: "a", at: t0 + Double(n) * 60)) }
                }
                t.expect(try asked(all, at: t0 + 400) != nil, "six in the hour")
                t.expectNil(try asked(all, at: t0 + 3700), "an hour after the first")
                // A role's run that a wake about the item started is a start of it, though its task names no item.
                try store.write { tx in
                    let x = Engine.Execution(id: "r", origin: "auto", status: "done", spec: StoreChild.spec("r"), createdAt: t0 + 3700, updatedAt: t0 + 3700)
                    try tx.insert(x)
                    let run = Engine.Run(execution: "r", n: 1, project: "shop", role: "qa", state: .failed, unit: "u", account: "a", at: t0 + 3700)
                    try tx.insert(run)
                    var wake = WakeDesk.make(.init(project: "shop", role: "qa"), .continuationNeeded, source: .automation, item: "i1", by: .lampd, RecoveryDesk.actor, at: t0 + 3700)
                    wake.run = run.id
                    try tx.insert(wake)
                }
                t.expect(try asked(all, at: t0 + 3710) != nil, "a start of i1 ten seconds ago: spaced")
                t.expectNil(try asked(all, at: t0 + 3710 + 7200), "and free two hours on")
            }
        },

        // Verifier two, E-R4 at 1358327e: a hold takes a wake's run away; the hour must not forget the start.
        TestCase("E-R4: the hour of an item keeps a role's starts after their wakes are held again; another project's starts are not its own") { t in
            WorkF.with(t) { p in
                let store = try Store.open(p)
                let all = Set(RetrySwitch.Brake.allCases)
                func asked(at: Date) throws -> Date? { try Store.open(p, now: { at }).write { try TaskExecutor.recoveryAllowance(brakes: all)($0, "shop", "i1") } }
                WorkF.switchOn(p)
                // Six starts of a role, each by a wake about i1, as the launch says them.
                func six(_ project: String, _ execution: String) throws {
                    try store.write { tx in
                        try tx.insert(Engine.Execution(id: execution, origin: "auto", status: "done", spec: StoreChild.spec(execution), createdAt: t0, updatedAt: t0))
                        for n in 1...6 {
                            let at = t0 + Double(n) * 600
                            let run = Engine.Run(execution: execution, n: n, project: project, role: "qa", state: .queued, unit: "u", account: "a", at: at)
                            try tx.insert(run)
                            var wake = WakeDesk.make(.init(project: project, role: "qa"), .continuationNeeded, source: .automation, item: "i1", by: .lampd, RecoveryDesk.actor, at: at)
                            wake.run = run.id
                            wake.state = .queued
                            try tx.insert(wake)
                            try TaskExecutor.noteAbout(tx, run)
                            try tx.query("UPDATE runs SET state = 'failed' WHERE id = ?", [.text(run.id)])
                        }
                    }
                }
                try six("other", "o")
                t.expectNil(try asked(at: t0 + 3700), "another project's starts of an item of the same name are not shop's")
                try six("shop", "r")
                t.expectEqual(try asked(at: t0 + 3700), t0 + 600 + 3600, "six in the hour: free an hour after the first")
                try store.write { try WakeDesk.release($0, .init(project: "shop", role: "qa")) }
                t.expectEqual(try store.read { try $0.query("SELECT count(*) AS n FROM wakes WHERE project = 'shop' AND run IS NOT NULL") }.first?["n"]?.int, 0, "the hold took their runs away")
                t.expectEqual(try asked(at: t0 + 3700), t0 + 600 + 3600, "and the six are still counted")
                t.expectNil(try asked(at: t0 + 3600 + 3600 + 10), "free when the hour has moved past them")
            }
        },

        TestCase("no verb, no configuration and no round writes the word") { t in
            WorkF.with(t) { p in
                ExecutorSuite.config(p, #"{"executor":true,"registro":true,"teams":["shop"],"automaticRetries":"on","retries":true,"caps":{"automaticRetries":1}}"#)
                ExecutorSuite.shop(p, adapter: ExecutorSuite.adapter(p))
                let m = Machine(p)
                WorkF.item(p, "b1", at: t0)
                m.look(t0 + 1); m.look(t0 + 61)
                _ = m.run(t0 + 70, failure: WorkF.busy)
                _ = try RegistroRound(paths: p, waker: m.waker).run(now: t0 + 200)
                t.expectNil(try Store.open(p).read { try $0.setting(RetrySwitch.name) })
                let writers = try StopSuite.sources("LampDKit").merging(StopSuite.sources("LampD")) { a, _ in a }.filter { $0.value.contains("RetrySwitch.name, to:") || $0.value.contains("automaticRetries") }
                // The person's verb alone, refused to an agent (D410).
                t.expectEqual(writers.keys.sorted().map { ($0 as NSString).lastPathComponent }.filter { $0 != "RetriesCommand.swift" }, [], "nothing in lampd writes it but the person's verb")
            }
        },

        // theirs: server/src/services/heartbeat/retries.test.ts › heartbeat retry module database wiring › promotes only due retries and publishes after commit
        TestCase("on: at 30 s, then at 60 s, each on the dot, with what it carried; then exhausted, once, and the wake waits for the person") { t in
            WorkF.with(t) { p in
                let m = woken(p)
                _ = m.run(t0 + 70, failure: WorkF.busy)
                let first = m.runs().last
                t.expectEqual(m.states(), ["failed", "scheduled"])
                t.expectEqual(first?.notBefore, t0 + 100); t.expectEqual(first?.lane, .transient); t.expectEqual(first?.attempt, 1); t.expectEqual(first?.predecessor, m.runs()[0].id)
                t.expectEqual(m.said(), ["item_blocked:b1 queued"], "on its successor, whole")
                t.expectEqual(kinds(p, m.runs()[0].id), ["retry.scheduled"])
                // E-R4: its launch said what it was about, in its own events, where no hold reaches.
                let about = try Store.open(p).read { try $0.query("SELECT payload FROM runEvents WHERE run = ? AND kind = ?", [.text(m.runs()[0].id), .text(TaskExecutor.aboutKind)]) }
                t.expectEqual(about.map { $0["payload"]?.text }, [#"{"items":["b1"]}"#], "the launch names b1")
                t.expectEqual(m.waker.executor.ledger.snapshot().all.last?.status, .ready)
                m.look(t0 + 99.9)
                t.expectEqual(m.launcher.units.count, 1, "not before")
                m.look(t0 + 100)
                t.expectEqual(m.launcher.units.count, 2)
                t.expect(m.run(t0 + 101, failure: WorkF.busy)?.contains("b1") == true, "reads it again")
                t.expectEqual(m.runs().last?.notBefore, t0 + 161); t.expectEqual(m.runs().last?.attempt, 2)
                m.look(t0 + 161)
                _ = m.run(t0 + 162, failure: WorkF.busy)
                t.expectEqual(m.states(), ["failed", "failed", "failed"])
                t.expectEqual(kinds(p, m.runs()[2].id), ["retry.exhausted"])
                for s in stride(from: 170.0, to: 4000, by: 60) { m.look(t0 + s) }
                t.expectEqual(m.launcher.units.count, 3); t.expectEqual(m.said(), ["item_blocked:b1 held(retry_off)"])
            }
        },

        TestCase("on: one that works the second time delivers what it carried, and the chain is over") { t in
            WorkF.with(t) { p in
                let m = woken(p)
                _ = m.run(t0 + 70, failure: WorkF.busy)
                m.look(t0 + 100)
                _ = m.run(t0 + 101)
                t.expectEqual(m.states(), ["failed", "succeeded"]); t.expectEqual(m.said(), ["item_blocked:b1 delivered"])
                m.look(t0 + 2000)
                t.expectEqual(m.launcher.units.count, 2)
            }
        },

        TestCase("on: two looks at once, and a hundred of them, start one retry; a run that ended is followed by one successor") { t in
            WorkF.with(t) { p in
                let m = woken(p)
                _ = m.run(t0 + 70, failure: WorkF.busy)
                let machines = (0..<6).map { _ in machine(p) }
                machines.forEach { $0.control.states = m.control.states }
                DispatchQueue.concurrentPerform(iterations: 6) { machines[$0].look(t0 + 100) }
                t.expectEqual(machines.map(\.launcher.units.count).reduce(0, +), 1)
                t.expectEqual(m.runs().count, 2)
                // The end told again by a sweep that read it late: no second successor.
                let run = m.runs()[0]
                t.expect(!m.executor.finish(run, try Store.open(p).read { try $0.record(run.execution) }!, RunSuite.result(p, ExecutorSuite.answer(run.execution, outcome: "fail", failure: WorkF.busy)), now: t0 + 110), "lost")
                t.expectEqual(m.runs().count, 2)
            }
        },

        TestCase("on: a new cause joins the retry that waits, and goes at its time, both in one; the person's goes now") { t in
            WorkF.with(t) { p in
                let m = woken(p)
                _ = m.run(t0 + 70, failure: WorkF.busy)
                WorkF.item(p, "b2", at: t0 + 80)
                m.look(t0 + 81)
                t.expectEqual(m.said(), ["item_blocked:b1 queued", "item_blocked:b2 queued"]); t.expectEqual(m.launcher.units.count, 1)
                m.look(t0 + 100)
                let read = m.run(t0 + 101, failure: WorkF.busy) ?? ""
                t.expect(read.contains("b1") && read.contains("b2"), read)
                _ = TeamCommand.queueWake(paths: p, project: "shop", role: nil, now: t0 + 110)
                m.look(t0 + 111)
                t.expectEqual(m.launcher.units.count, 3, "the person does not wait for 161")
                _ = m.run(t0 + 112)
                t.expectEqual(Set(m.said()), ["item_blocked:b1 delivered", "item_blocked:b2 delivered", "person_message delivered"])
            }
        },

        TestCase("on: never before the moment the provider named; a limit waits for its reset and no longer") { t in
            WorkF.with(t) { p in
                let m = woken(p)
                let iso = ISO8601DateFormatter().string(from: t0 + 250)
                _ = m.run(t0 + 70, failure: #"{"category":"quotaExhausted","detail":"You've hit your session limit","resetsAt":"\#(iso)"}"#)
                // A second after the reset, as theirs: a clock a little ahead does not ask too soon.
                t.expectEqual(m.runs().last?.notBefore, t0 + 251); t.expectEqual(m.runs().last?.lane, .quota)
                m.look(t0 + 250); t.expectEqual(m.launcher.units.count, 1)
                m.look(t0 + 251); t.expectEqual(m.launcher.units.count, 2)
                _ = m.run(t0 + 252)
                t.expectEqual(m.said(), ["item_blocked:b1 delivered"])
            }
        },

        TestCase("on: STOP while it counts down starts nothing; it goes when STOP does; a Stop of the person's ends it") { t in
            WorkF.with(t) { p in
                let m = woken(p)
                _ = m.run(t0 + 70, failure: WorkF.busy)
                try RegistroSwitches(paths: p).setStopped(true)
                m.look(t0 + 100); m.look(t0 + 200)
                t.expectEqual(m.launcher.units.count, 1)
                try RegistroSwitches(paths: p).setStopped(false)
                m.look(t0 + 300)
                t.expectEqual(m.launcher.units.count, 2, "once it is taken away")
                _ = m.run(t0 + 301, failure: WorkF.busy)
                t.expectEqual(m.states().last, "scheduled")
                guard let id = m.executor.openExecution(project: "shop", role: "ceo") else { return t.fail("not scheduled") }
                _ = m.executor.stop(id: id, RunSuite.stop(), now: { t0 + 310 })
                for s in [400.0, 1000, 4000] { m.look(t0 + s) }
                t.expectEqual(m.launcher.units.count, 2); t.expectEqual(m.said(), ["item_blocked:b1 held(stopped_by_person)"])
                t.expectEqual(kinds(p, m.runs()[2].id), [], "a stop plans no retry")
            }
        },

        TestCase("switched off again: what was scheduled is cancelled, what it carried waits, and a new cause is not stuck behind it") { t in
            WorkF.with(t) { p in
                let m = woken(p)
                _ = m.run(t0 + 70, failure: WorkF.busy)
                try Store.open(p).write { try $0.set(RetrySwitch.name, to: "off", by: "check") }
                m.look(t0 + 100)
                t.expectEqual(m.states(), ["failed", "cancelled"]); t.expectEqual(m.said(), ["item_blocked:b1 held(retry_off)"]); t.expectEqual(m.launcher.units.count, 1)
                WorkF.item(p, "b2", at: t0 + 110)
                m.look(t0 + 111); m.look(t0 + 200)
                t.expectEqual(m.launcher.units.count, 2)
                let read = m.run(t0 + 201) ?? ""
                t.expect(read.contains("b1") && read.contains("b2"), read)
            }
        },

        TestCase("S1b, on: the machine dies in the middle of a run: after the boot it is proven dead, continued once, at once, and done") { t in
            WorkF.with(t) { p in
                let m = woken(p)
                let id = m.launcher.units[0].command[4]
                _ = m.executor.claim(id: id, run: 1, now: t0 + 65)
                m.executor.bootId = "boot-2"
                m.look(t0 + 90)
                t.expectEqual(m.states(), ["failed", "launched"], "proven dead, and taken up again at once")
                t.expectEqual(m.runs()[1].lane, .restart)
                t.expect(m.run(t0 + 95)?.contains("b1") == true, "with what the dead one had read")
                t.expectEqual(m.said(), ["item_blocked:b1 delivered"])
                m.look(t0 + 4000)
                t.expectEqual(m.launcher.units.count, 2)
            }
            // Off: proven dead all the same, said, and left to the person.
            WorkF.with(t) { p in
                let m = woken(p, false)
                _ = m.executor.claim(id: m.launcher.units[0].command[4], run: 1, now: t0 + 65)
                m.executor.bootId = "boot-2"
                m.look(t0 + 90); m.look(t0 + 4000)
                t.expectEqual(m.states(), ["failed"]); t.expectEqual(m.runs()[0].errorCode, "process_lost")
                t.expectEqual(m.said(), ["item_blocked:b1 held(retry_off)"])
                _ = TeamCommand.queueWake(paths: p, project: "shop", role: nil, now: t0 + 4100)
                m.look(t0 + 4101)
                t.expect(m.run(t0 + 4102)?.contains("b1") == true, "the person's start carries it")
            }
        },

        TestCase("a start that never happened goes again by itself, retries off or on, six times an hour and no more") { t in
            WorkF.with(t) { p in
                let m = woken(p, false)
                for k in 1...6 {
                    // systemd had it and lost it before its exec: nothing was spawned.
                    m.control.other = .inactive
                    m.look(t0 + 61 + Double(k) * 130)
                }
                t.expectEqual(m.launcher.units.count, 6)
                t.expectEqual(Set(m.states()), ["failed"])
                t.expectEqual(m.said(), ["item_blocked:b1 held(start_lost)"])
                m.look(t0 + 1500)
                t.expectEqual(m.launcher.units.count, 6)
                m.control.other = .active(invocation: nil)
                m.look(t0 + 61 + 3600 + 800)
                t.expectEqual(m.launcher.units.count, 7, "an hour later it is tried again")
                t.expect(m.run(t0 + 5000)?.contains("b1") == true, "and read")
            }
        },

        TestCase("a task at rest whose answers came, and whose start never was: it waits for them still, and is started again for them") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                guard let item = ExecutorSuite.deferred(p, m.executor, answered: true) else { return t.fail("not deferred") }
                m.control.states["lampboard-task-t1"] = .inactive
                m.launcher.outcome = .failed("no bus")
                m.look(t0 + 100)
                t.expectEqual(ExecutorSuite.task(p, "t1")?.status, .deferred); t.expectEqual(ExecutorSuite.task(p, "t1")?.waitingOn, [item])
                m.launcher.outcome = .launched
                m.look(t0 + 200)
                // systemd had it and lost it before its exec.
                m.control.states["lampboard-task-t1"] = .inactive
                m.look(t0 + 300)
                t.expectEqual(ExecutorSuite.task(p, "t1")?.status == .failed, false)
                for s in [400.0, 500] where m.launcher.units.count < 4 { m.look(t0 + s) }
                t.expect(m.run(t0 + 600)?.contains("the person answered: Pay it") == true, "told")
                t.expectEqual(m.said(), ["person_answered:\(item) delivered"], "one wake, whatever the starts")
            }
        },

        TestCase("a task of the person's: not tried again off; on, it goes on from its session with its own words") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                _ = m.executor.start(RunSuite.spec(p), origin: .person, now: t0)
                _ = m.run(t0 + 5, failure: WorkF.busy)
                t.expectEqual(m.states(), ["failed", "scheduled"])
                t.expectEqual(m.executor.dispatchDue(now: t0 + 35, enabled: []), ["t1#2": .launched(run: 2, unit: "lampboard-task-t1")])
                let read = m.run(t0 + 36) ?? ""
                t.expect(read.hasSuffix("Your task was:\n\nTidy the notes."), read)
                t.expectEqual(ExecutorSuite.task(p, "t1")?.status, .done)
            }
            // The person's resume is the retry's own run, now.
            WorkF.with(t) { p in
                let m = machine(p)
                _ = m.executor.start(RunSuite.spec(p), origin: .person, now: t0)
                _ = m.run(t0 + 5, failure: WorkF.busy)
                t.expectEqual(m.executor.resume(id: "t1", now: t0 + 6), .launched(run: 2, unit: "lampboard-task-t1"))
                t.expectEqual(m.runs().count, 2, "one run, not two")
                guard case .refused = m.executor.resume(id: "t1", now: t0 + 7) else { return t.fail("a second tap started another") }
            }
        },

        // The live sweep's red (b2 on 2087e03e): killed during a git push, its retry began fresh and named neither the push nor any action.
        // theirs: server/src/services/fresh-continuation-fallback.ts#freshContinuationNote at dadbc495
        TestCase("E-R22: a run cut during a git push that its log kept: its retry, begun fresh, is told of that push, to look before it does it again; what had a result is not in it") { t in
            WorkF.with(t) { p in
                let m = woken(p)
                guard let command = m.launcher.units.last?.command, command.count > 6, let n = Int(command[6]) else { return t.fail("no run") }
                func use(_ id: String, _ command: String) -> String {
                    #"{"type":"assistant","session_id":"s1","message":{"id":"m\#(id)","content":[{"type":"tool_use","id":"\#(id)","name":"Bash","input":{"command":"\#(command)"}}]}}"#
                }
                let said = [use("a", "ls"), #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"a","content":"x"}]}}"#, use("b", "git push origin main")]
                let lost = ExecutorSuite.answer(command[4], session: "", outcome: "fail", failure: #"{"category":"other","detail":"terminated","resetsAt":null}"#)
                m.executor.exec(id: command[4], run: n, process: Told(lines: said, last: lost), claude: nil, home: p.home, interrupted: { true }, now: { t0 + 70 })
                m.control.states[m.launcher.units.last!.name] = .inactive
                for s in stride(from: 75.0, to: 400, by: 5) where m.runs().last?.state != .launched { m.look(t0 + s) }
                let read = m.run(t0 + 400) ?? ""
                t.expect(read.contains("Bash «git push origin main»") && read.contains("first check whether it took effect"), String(read.suffix(1500)))
                t.expect(!read.contains("«ls»"), "what had a result: \(read.suffix(1500))")
            }
            // A role's run about its piece of work, as the live one was.
            WorkWakesSuite.with(t) { s in
                _ = s.person(["assign", "--item", "a", "--to", "qa"]); s.look(1)
                guard let row = s.m.runs().last(where: { $0.role == "qa" && $0.state == .launched }) else { return t.fail("qa not launched: \(s.runs())") }
                let lost = ExecutorSuite.answer(row.execution, session: "", outcome: "fail", failure: #"{"category":"other","detail":"terminated","resetsAt":null}"#)
                let said = [#"{"type":"assistant","message":{"id":"m1","content":[{"type":"tool_use","id":"p1","name":"Bash","input":{"command":"git push origin main"}}]}}"#]
                s.m.executor.exec(id: row.execution, run: row.n, process: Told(lines: said, last: lost), claude: nil, home: s.p.home, interrupted: { true }, now: { s.now + 5 })
                s.m.control.states[row.unit] = .inactive
                var read = ""
                for _ in 0..<40 where read.isEmpty { s.look(10); read = s.runAll().joined() }
                t.expect(read.contains("You are qa of shop") && read.contains("Bash «git push origin main»"), "\(s.runs()) \(s.wakes())\n\(read.suffix(1500))")
            }
            // The live box on 32d5c643: the agent's own process killed -9 mid-push; the run failed «killed»
            // (exit 137) and its retry, on the transient lane, began fresh and was told nothing of the push.
            WorkWakesSuite.with(t) { s in
                _ = s.person(["assign", "--item", "a", "--to", "qa"]); s.look(1)
                guard let row = s.m.runs().last(where: { $0.role == "qa" && $0.state == .launched }) else { return t.fail("qa not launched: \(s.runs())") }
                let said = [#"{"type":"assistant","message":{"id":"m1","content":[{"type":"tool_use","id":"p1","name":"Bash","input":{"command":"git push origin main"}}]}}"#]
                s.m.executor.exec(id: row.execution, run: row.n, process: Told(lines: said, last: ExecutorSuite.answer(row.execution, session: "", outcome: "fail", failure: #"{"category":"transient","code":"killed","detail":"the run was killed (exit 137)","resetsAt":null}"#), status: 137), claude: nil, home: s.p.home, now: { s.now + 5 })
                s.m.control.states[row.unit] = .inactive
                var read = ""
                for _ in 0..<40 where read.isEmpty { s.look(10); read = s.runAll().joined() }
                let first = s.m.runs().first { $0.id == row.id }
                t.expect(read.contains("Bash «git push origin main»"), "killed: \(first?.state.rawValue ?? "-") \(first?.errorCode ?? "-") \(s.m.runs().filter { $0.role == "qa" }.map { "\($0.id) \($0.state.rawValue) \($0.lane?.rawValue ?? "-")" })\n\(read.suffix(1500))")
            }
        },
    ])

    // The live box on b17a0c1e: claude's stand-in said its session, began `git push origin main` (kept in the run's
    // log and its evidence), and was killed by its pid; the run failed «killed», and its retry on the transient lane
    // took the session up again (--resume) and read nothing of the push: the note was only for a fresh one.
    static let cutResumed = TestSuite("lampd: a run cut mid-push whose retry takes its session up again (E-R22)", [
        TestCase("E-R22: killed by its pid during a git push its log kept: its retry, resuming the same session on the transient lane, is told of the push, to check it before doing it again") { t in
            WorkWakesSuite.with(t) { s in
                _ = s.person(["assign", "--item", "a", "--to", "qa"]); s.look(1)
                guard let row = s.m.runs().last(where: { $0.role == "qa" && $0.state == .launched }) else { return t.fail("qa not launched: \(s.runs())") }
                let said = [FakeClaude.opening(), #"{"type":"assistant","session_id":"\#(FakeClaude.session)","message":{"id":"m1","content":[{"type":"tool_use","id":"p1","name":"Bash","input":{"command":"git push origin main"}}]}}"#]
                let killed = ExecutorSuite.answer(row.execution, session: FakeClaude.session, outcome: "fail",
                                                  failure: #"{"category":"transient","code":"killed","detail":"the run was killed (exit 137)","resetsAt":null}"#)
                s.m.executor.exec(id: row.execution, run: row.n, process: Told(lines: said, last: killed, status: 137), claude: nil, home: s.p.home, now: { s.now + 5 })
                s.m.control.states[row.unit] = .inactive
                var next: Engine.Run?
                for _ in 0..<40 where next == nil { s.look(10); next = s.m.runs().first { $0.role == "qa" && $0.state == .launched } }
                guard let next else { return t.fail("not tried again: \(s.runs())") }
                let process = TaskRunnerSuite.FakeProcess(lines: [ExecutorSuite.answer(next.execution, text: "Done.", session: FakeClaude.session)])
                s.m.executor.exec(id: next.execution, run: next.n, process: process, claude: nil, home: s.p.home, now: { s.now + 5 })
                guard let spec = process.invocations.last.flatMap({ try? TaskContract.decoder.decode(TaskSpec.self, from: $0.input) }) else { return t.fail("no spec") }
                t.expectEqual([next.lane?.rawValue, spec.session], [Engine.RetryLane.transient.rawValue, FakeClaude.session], "the live shape: a transient retry that resumes")
                t.expect(spec.instructions.contains("Bash «git push origin main»") && spec.instructions.contains("first check whether it took effect"), String(spec.instructions.suffix(1500)))
            }
        },
    ])

    /// A process that writes its lines where the run's log is kept, then its answer.
    final class Told: TappedTaskProcess, @unchecked Sendable {
        let lines: [String], last: String, status: Int32
        var tap: RunOutputTap?
        init(lines: [String], last: String, status: Int32 = 0) { self.lines = lines; self.last = last; self.status = status }
        func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
            for one in lines { tap?.took(.out, ArraySlice(Array((one + "\n").utf8))) }
            tap?.ended(.out)
            if !last.isEmpty { _ = line(last) }
            return TaskProcessOutput(status: status, stdout: last.isEmpty ? "" : last + "\n", stderr: "")
        }
    }
}
