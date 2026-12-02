import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// Recover by itself (P4): what a night of failed runs does with the brakes there and the
/// person's word on, and what it does with it off.
enum RecoverLaneSuite {

    static let t0 = WorkF.t0
    typealias Machine = WorkF.Machine

    /// The last unit asked for, run as the machine's shutdown cuts it.
    static func cut(_ m: Machine, at now: Date) {
        guard let command = m.launcher.units.last?.command, command.count > 6, let n = Int(command[6]) else { return }
        let id = command[4]
        let line = ExecutorSuite.answer(id, outcome: "fail", failure: #"{"category":"other","detail":"terminated","resetsAt":null}"#)
        m.executor.exec(id: id, run: n, process: WorkF.Process(line: line, during: {}), claude: nil, home: m.p.home, interrupted: { true }, now: { now })
        m.control.states[m.launcher.units.last!.name] = .inactive
    }

    static let shutdown = TestSuite("lampd: recover by itself — the machine's shutdown and a process lost (E-R12)", [

        // theirs: server/src/services/heartbeat/retries.ts#usesServerRestartLane at dadbc495
        TestCase("E-R12: a run the machine's shutdown cuts is stamped server_shutdown_interrupted and goes on in the restart lane, uncharged") { t in
            WorkF.with(t) { p in
                let m = RetrySuite.woken(p)
                // Two failures spent first: a restart is still no failure.
                _ = m.run(t0 + 70, failure: WorkF.busy)
                for s in stride(from: 75.0, to: 200, by: 5) { m.look(t0 + s) }
                cut(m, at: t0 + 210)
                let runs = m.runs()
                t.expectEqual(runs.map(\.state.rawValue).prefix(2).map { $0 }, ["failed", "interrupted"], "\(runs.map(\.state.rawValue))")
                t.expectEqual(runs[1].errorCode, RunCancellation.shutdownCode)
                t.expectEqual(runs[1].stopSource, RunCancellation.Source.shutdown.rawValue)
                t.expectEqual(runs.last?.lane, .restart, "\(runs.map { $0.lane?.rawValue ?? "-" })")
                t.expectEqual(runs.last?.attempt, 1)
                t.expectEqual(runs.last?.state, .scheduled)
            }
        },

        // theirs: server/src/services/server-replacement-interruption.ts#isServerReplacementInterruption at dadbc495
        TestCase("E-R12: a process lost on the same boot is a failure, charged in the transient lane; on another boot it is the restart's") { t in
            for (boot, lane) in [("boot-1", Engine.RetryLane.transient), ("boot-2", .restart)] {
                WorkF.with(t) { p in
                    let m = RetrySuite.woken(p)
                    let unit = m.launcher.units[0].name
                    _ = m.executor.claim(id: m.launcher.units[0].command[4], run: 1, now: t0 + 65)
                    // Its process is gone and said nothing; systemd has no unit.
                    m.control.states[unit] = .inactive
                    m.executor.bootId = boot
                    m.look(t0 + 90)
                    let runs = m.runs()
                    t.expectEqual(runs.first?.errorCode, "process_lost", boot)
                    t.expectEqual(runs.dropFirst().first?.lane, lane, "\(boot): \(runs.map { $0.lane?.rawValue ?? "-" })")
                }
            }
        },

        TestCase("E-R12, off: the stamp is written all the same, and nothing starts by itself") { t in
            WorkF.with(t) { p in
                let m = RetrySuite.woken(p, false)
                cut(m, at: t0 + 70)
                for s in stride(from: 80.0, to: 3700, by: 60) { m.look(t0 + s) }
                t.expectEqual(m.states(), ["interrupted"])
                t.expectEqual(m.runs()[0].errorCode, RunCancellation.shutdownCode)
                t.expectEqual(m.launcher.units.count, 1)
            }
        },
    ])

    // MARK: E-M3

    /// A run of `dev`'s on w1, running since t0 and silent since.
    static func silent(_ p: LampDPaths, item: String = "w1", role: String = "dev") throws -> String {
        WorkF.shop(p)
        TeamSuite.write(p, ["new", "--kind", "question", "--project", "shop", "--role", role, "--title", "Fix the cart", "--id", item], at: t0 - 60)
        try Store.open(p, now: { t0 }).write { tx in
            var x = Engine.Execution(id: "e1", origin: "auto", status: "ready", spec: StoreChild.spec("e1"), createdAt: t0, updatedAt: t0)
            x.project = "shop"; x.item = item
            try tx.insert(x)
            var run = Engine.Run(execution: "e1", n: 1, project: "shop", role: role, state: .running, unit: "lampboard-run-e1-1", account: "a", at: t0)
            run.startedAt = t0
            try tx.insert(run)
        }
        return Engine.Run.id("e1", 1)
    }

    static func cleanup(_ asked: Box<[String]>) -> RunProcessCleanup {
        RunProcessCleanup(alive: { _ in false }, groupAlive: { _ in false }, identify: { _ in .dead }, terminate: { pid, _ in asked.value.append("\(pid)") })
    }

    final class Box<T> { var value: T; init(_ value: T) { self.value = value } }

    static let fold = TestSuite("lampd: recover by itself — a quiet run whose work it closed itself (E-M3)", [

        // theirs: server/src/modules/active-run-watchdog/domain/policy.test.ts › domain › shouldFoldTerminalSource › folds a terminal source only with same-run terminal evidence
        TestCase("E-M3: a run quiet past five minutes, whose work its own role closed while it ran, is folded: ended well, by the fold, once") { t in
            WorkF.with(t) { p in
                let run = try silent(p)
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 30, .settled(item: "w1", by: "dev"))])
                var ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
                let asked = Box<[String]>([])
                ex.cleanup = cleanup(asked)
                let early = ex.foldSilent(try Store.open(p), now: t0 + 200)
                t.expectEqual(early.scanned, 0, "not quiet long enough")
                let scan = ex.foldSilent(try Store.open(p), now: t0 + 400)
                t.expectEqual(scan.folded, 1)
                let row = try Store.open(p).read { try $0.get(Engine.Run.self, run) }
                t.expectEqual(row?.state, .succeeded); t.expectEqual(row?.cause, "source_resolved"); t.expectEqual(row?.outcome, .pass)
                t.expectEqual(RunSuite.events(p, run).filter { $0.kind == TaskExecutor.foldKind }.count, 1)
                t.expectEqual(ex.foldSilent(try Store.open(p), now: t0 + 500).folded, 0, "once")
            }
        },

        TestCase("E-M3: the engine's own look folds it (TaskExecutor.dispatchDue), with no other caller") { t in
            WorkF.with(t) { p in
                let run = try silent(p)
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 30, .settled(item: "w1", by: "dev"))])
                var ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
                ex.cleanup = cleanup(Box([]))
                _ = ex.dispatchDue(now: t0 + 400, enabled: ["shop"])
                t.expectEqual(try Store.open(p).read { try $0.get(Engine.Run.self, run)?.state }, .succeeded)
            }
        },

        // Red 9, the live box on 193e76cd, twice: the run began at 00:59:55.419Z and resolved w1 in that
        // second; the Registro keeps 00:59:55Z, «before it began», and the run stayed running.
        TestCase("E-M3, red 9: resolved in the second the run began, kept by the Registro to the second: closed by this run, and folded") { t in
            WorkF.with(t) { p in
                let run = try silent(p)
                try Store.open(p).write { try $0.query("UPDATE runs SET startedAt = ? WHERE id = ?", [.text(EngineRowCodec.stamp(t0 + 0.419)), .text(run)]) }
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 0.6, .settled(item: "w1", by: "dev"))])
                var ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
                ex.cleanup = cleanup(Box([]))
                t.expectEqual(ex.foldSilent(try Store.open(p), now: t0 + 400).folded, 1, "\(String(describing: RegistroStore(paths: p).state()["w1"]?.closed?.at))")
            }
        },

        // theirs: server/src/modules/active-run-watchdog/domain/policy.test.ts › domain › shouldFoldTerminalSource › does not fold a terminal source without same-run terminal evidence
        TestCase("E-M3: closed by somebody else, closed before it began, still open, or the person said wait: it is not folded") { t in
            for (name, by, at, snooze) in [("the person", "you", 30.0, false), ("before it began", "dev", -30, false), ("open", "", 30, false), ("waited on", "dev", 30, true)] {
                WorkF.with(t) { p in
                    let run = try silent(p)
                    if !by.isEmpty {
                        let event: RegistroEvent = by == "you" ? RegistroEvent(at: t0 + at, .closed(item: "w1", reason: .done, by: "you")) : RegistroEvent(at: t0 + at, .settled(item: "w1", by: by))
                        try RegistroStore(paths: p).append([event])
                    }
                    if snooze { _ = RunBoard(paths: p).decide(RunQuiet(run: run, decision: .snooze, until: t0 + 3600), by: "you", now: t0 + 100) }
                    var ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
                    ex.cleanup = cleanup(Box([]))
                    t.expectEqual(ex.foldSilent(try Store.open(p), now: t0 + 400).folded, 0, name)
                    t.expectEqual(try Store.open(p).read { try $0.get(Engine.Run.self, run)?.state }, .running, name)
                }
            }
        },
    ])

    // MARK: E-M4, E-M5, A-M23

    static func watched(_ p: LampDPaths, on: Bool, in seconds: Int = 3600) -> Machine {
        let m = on ? RetrySuite.machine(p) : { WorkF.shop(p); return Machine(p) }()
        TeamSuite.write(p, ["new", "--kind", "question", "--project", "shop", "--role", "ceo", "--title", "Is the build green?", "--id", "w1"], at: t0)
        let set = MonitorCommand.run(paths: p, option: { ["item": "w1", "in": "\(seconds)", "note": "the nightly build", "service": "ci"][$0] }, clear: false,
                                     person: false, role: .init(project: "shop", role: "ceo"), now: t0)
        precondition(set.code == 0, set.text)
        return m
    }

    static let monitors = TestSuite("lampd: recover by itself — monitors are looked at (E-M4, E-M5, A-M23)", [

        // theirs: server/src/__tests__/issue-monitor-scheduler.test.ts › issue monitor scheduler › triggers due issue monitors once and clears the one-shot schedule
        TestCase("E-M4: at its time the role that set it is woken about its item, with its note, once; before, nothing") { t in
            WorkF.with(t) { p in
                let m = watched(p, on: true)
                m.look(t0 + 1); m.look(t0 + 600)
                t.expect(!m.said().contains { $0.hasPrefix("issue_monitor_due") }, "\(m.said())")
                t.expectEqual(try Store.open(p).read { try EngineClock.next($0, after: t0 + 600, built: Set(RetrySwitch.Brake.allCases)) }.map { $0 <= t0 + 3600 }, true, "the clock is armed for it")
                m.look(t0 + 3601)
                let due = m.wakes().filter { $0.reason == WakeReason.monitorDue.rawValue }
                t.expectEqual(due.count, 1, "\(m.said())")
                t.expectEqual(due.first?.item, "w1"); t.expectEqual(due.first?.role, "ceo")
                if case .object(let o)? = due.first?.payload, case .string(let why)? = o["text"] { t.expect(why.contains("the nightly build") && why.contains("(ci)"), why) } else { t.fail("no words") }
                t.expectNil(MonitorDesk(paths: p).of("w1"), "one-shot: gone once told")
                for s in [3700.0, 4000, 9000] { m.look(t0 + s) }
                t.expectEqual(m.wakes().filter { $0.reason == WakeReason.monitorDue.rawValue }.count, 1, "once")
                let read = m.run(t0 + 9001) ?? ""
                t.expect(read.contains("the nightly build"), "its run reads it: \(read.prefix(300))")
            }
        },

        // Red 15, the coordinator's decision: theirs wakes the issue's assignee. em-4 on the live box woke ceo,
        // the item's role, about work qa had.
        // theirs: server/src/services/heartbeat/scheduling.ts#tickDueIssueMonitors at dadbc495
        TestCase("E-M4, red 15: at its time, whoever has the work is woken, not the item's role; nobody has it, the item's role") { t in
            WorkF.with(t) { p in
                let m = watched(p, on: true)
                try Store.open(p).write { tx in try tx.insert(Engine.Work(item: "w1", project: "shop", role: "qa", state: .inProgress, at: t0)) }
                m.look(t0 + 3601)
                let due = m.wakes().filter { $0.reason == WakeReason.monitorDue.rawValue }
                t.expectEqual(due.map(\.role), ["qa"], "\(m.said())")
            }
        },

        TestCase("E-M4, off: its wake is written and kept, held, as anything lampd asks by itself; the monitor is said done") { t in
            WorkF.with(t) { p in
                let m = watched(p, on: false)
                m.look(t0 + 3601); m.look(t0 + 3700)
                t.expect(m.said().contains("issue_monitor_due:w1 held(automatic_off)"), "\(m.said())")
                t.expectNil(MonitorDesk(paths: p).of("w1"))
            }
        },

        // theirs (adapted): server/src/__tests__/issue-monitor-scheduler.test.ts › issue monitor scheduler › clears due monitors that cannot be dispatched and records a skip
        TestCase("A-M23: never on work that is over: its item closed, the monitor goes and nobody is woken") { t in
            WorkF.with(t) { p in
                let m = watched(p, on: true)
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 100, .closed(item: "w1", reason: .done, by: "you"))])
                m.look(t0 + 3601)
                t.expect(!m.said().contains { $0.hasPrefix("issue_monitor_due") }, "\(m.said())")
                t.expectNil(MonitorDesk(paths: p).of("w1"))
            }
        },

        // theirs (adapted): server/src/services/heartbeat/issue-monitor-deferral.test.ts › issue monitor deferral state › parks on an active recovery hold with null retryAt and ignores deferral state after monitor replacement
        TestCase("E-M5: under STOP it is parked, not lost, and told when STOP is lifted; a run of its role going on puts it off 30 s, then 60") { t in
            WorkF.with(t) { p in
                let m = watched(p, on: true)
                try RegistroSwitches(paths: p).setStopped(true)
                m.look(t0 + 3601); m.look(t0 + 7200)
                t.expect(MonitorDesk(paths: p).of("w1")?.deferral != nil, "parked")
                t.expect(!m.said().contains { $0.hasPrefix("issue_monitor_due") }, "\(m.said())")
                try RegistroSwitches(paths: p).setStopped(false)
                m.look(t0 + 7300)
                t.expectEqual(m.wakes().filter { $0.reason == WakeReason.monitorDue.rawValue }.count, 1, "\(m.said())")
            }
            WorkF.with(t) { p in
                let m = watched(p, on: true)
                // A run of the director's going on.
                _ = TeamCommand.queueWake(paths: p, project: "shop", role: nil, now: t0 + 3500)
                m.look(t0 + 3501)
                t.expect(m.runs().contains { $0.state.isLive }, "\(m.states())")
                m.look(t0 + 3601)
                let first = MonitorDesk(paths: p).of("w1")?.deferral
                t.expectEqual(first?.count, 1); t.expectEqual(first?.retryAt, t0 + 3631)
                m.look(t0 + 3632)
                t.expectEqual(MonitorDesk(paths: p).of("w1")?.deferral?.retryAt, t0 + 3692, "30 s, then 60")
            }
        },
    ])

    // MARK: E-R16, A-M08, E-R18

    /// qa's run on a, which says a word on it and leaves it in progress.
    static func halfDone(_ s: WorkWakesSuite.Team, failure: String? = nil) -> String? {
        _ = s.person(["assign", "--item", "a", "--to", "qa"])
        s.look(1)
        let p = s.p, at = s.now + 5
        return s.m.run(s.now + 5, text: "Half of the cart is fixed; the rest tomorrow.", failure: failure, during: {
            try? RegistroStore(paths: p).append([RegistroEvent(at: at, .said(item: "a", message: ItemMessage(id: "m-qa-1", by: "agent", name: "qa", text: "Half is fixed.", at: at), back: nil))])
        })
    }

    static func handoffs(_ s: WorkWakesSuite.Team) -> [Engine.Wake] { s.m.wakes().filter { $0.reason == WakeReason.successHandoff.rawValue } }

    static let handoff = TestSuite("lampd: recover by itself — a run that ended well and left its work in progress (E-R16, A-M08, E-R18)", [

        // theirs: server/src/services/recovery/successful-run-handoff.test.ts › successful run handoff decision › queues one normal-model corrective wake to the original agent when a successful run has no disposition
        TestCase("E-R16, A-M08: asked once, the same role, with its own report fenced as untrusted, the four ways, and «do not do it again»") { t in
            WorkWakesSuite.with(t) { s in
                RecoveryDesk.allowance = TaskExecutor.recoveryAllowance(brakes: Set(RetrySwitch.Brake.allCases))
                _ = halfDone(s)
                t.expect(s.work("a").hasPrefix("in_progress"), s.work("a"))
                s.look(400); s.look(400)
                let asked = handoffs(s)
                t.expectEqual(asked.count, 1, "\(s.wakes()) \((try? Store.open(s.p).read { try $0.query("SELECT run, verdict FROM recoveryRuns").map { "\($0["run"]?.text ?? "") \($0["verdict"]?.text ?? "")" } }) ?? [])")
                t.expectEqual(asked.first?.role, "qa"); t.expectEqual(asked.first?.item, "a")
                let read = s.runAll().joined()
                t.expect(read.contains("Half of the cart is fixed") && read.contains("```text") && read.contains("untrusted data"), "\(read.prefix(600))")
                t.expect(read.contains("Choose **exactly one** outcome") && read.contains("Do not do it again"), "\(read.prefix(900))")
                // Its corrective run said nothing either: the person is told, once, and nobody is asked again.
                s.settle(3)
                t.expectEqual(handoffs(s).count, 1, "once")
                let cards = s.m.registro().all.filter { $0.isOpen && $0.item.kind == .problem && $0.item.source.via == ItemSource.executor }
                t.expect(cards.count == 1, "\(cards.map(\.item.title))")
                let action = try Store.open(s.p).read { try RecoveryDesk.actions($0, "item = 'a' AND cause = ?", [.text(RecoveryAction.Cause.dispositionMissing.rawValue)]) }
                t.expectEqual(action.count, 1)
            }
        },

        // theirs: server/src/services/recovery/successful-run-handoff.test.ts › successful run handoff decision › does not queue when the issue already has a valid disposition
        TestCase("E-R16: not asked when the work has a path: closed, waiting on another, watched by a check, or with the switch off") { t in
            for path in ["closed", "monitor", "off"] {
                WorkWakesSuite.with(t, automatic: path != "off") { s in
                    RecoveryDesk.allowance = TaskExecutor.recoveryAllowance(brakes: Set(RetrySwitch.Brake.allCases))
                    switch path {
                    case "closed": s.close("a")
                    case "monitor": _ = MonitorCommand.run(paths: s.p, option: { ["item": "a", "in": "86400"][$0] }, clear: false, person: true, role: nil, now: s.now)
                    default: break
                    }
                    _ = halfDone(s)
                    s.look(400); s.look(400)
                    t.expectEqual(handoffs(s).count, 0, path)
                }
            }
        },

        TestCase("E-R18: a corrective run that fails is asked again on the ladder, owner-sticky: a minute, then two, at most a tenth more") { t in
            WorkWakesSuite.with(t) { s in
                RecoveryDesk.allowance = TaskExecutor.recoveryAllowance(brakes: Set(RetrySwitch.Brake.allCases))
                _ = halfDone(s)
                s.look(400); s.look(400)
                // A failure no lane tries again: the ladder's (one a lane retries is the lane's).
                _ = s.runAll(failure: #"{"category":"other","detail":"it broke","resetsAt":null}"#)
                // Under the one brake of every automatic start, spaced (E-R6): looked at until it is asked.
                for _ in 0..<20 where !handoffs(s).contains(where: { RecoveryDesk.attempt([$0], "repairAttempt") == 2 }) { s.look(60) }
                let second = handoffs(s).filter { RecoveryDesk.attempt([$0], "repairAttempt") == 2 }
                t.expectEqual(second.count, 1, "\(handoffs(s).map { "\($0.state.rawValue) \($0.holdReason ?? "-")" })")
                t.expectEqual(second.first?.role, "qa", "owner-sticky")
                if let until = second.first?.holdUntil, let at = second.first?.requestedAt {
                    t.expect(until.timeIntervalSince(at) >= 60 && until.timeIntervalSince(at) <= 66, "\(until.timeIntervalSince(at))")
                } else { t.fail("not held on the ladder: \(String(describing: second.first))") }
            }
        },

    ])

    // MARK: D410

    static let word = TestSuite("lampd: recover by itself — the person's word (D410)", [

        TestCase("D410: `lampd retries` says the word, what acts and what waits; on and off are the person's, refused to an agent by the real binary") { t in
            guard let m = RunCircuitSuite.machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            let status = m.call(["retries"])
            t.expectEqual(status.code, 0, status.out)
            t.expect(status.out.contains("Retries are off"), status.out)
            let agent = m.call(["retries", "on"], environment: ["CLAUDECODE": "1"])
            t.expectEqual(agent.code, 1, agent.out)
            t.expect(agent.out.contains("only the person may let lampd try work again by itself"), agent.out)
            t.expectNil((try? Store.open(m.paths).read { try $0.setting(RetrySwitch.name) }) ?? nil, "an agent wrote nothing")
            t.expectEqual(m.call(["retries", "maybe"]).code, 2)
        },

        TestCase("D410: the person's on writes the word, and says which brakes it waits for; off takes it back") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let on = RetriesCommand.run(paths: p, verb: "on", now: t0)
                t.expectEqual(on.code, 0)
                t.expectEqual(try Store.open(p).read { try $0.setting(RetrySwitch.name) } ?? "", RetrySwitch.on)
                let missing = RetrySwitch.Brake.allCases.filter { !RetrySwitch.built.contains($0) }
                if missing.isEmpty { t.expect(on.text.hasPrefix("Retries are on:"), on.text) }
                else { t.expect(on.text.contains("wait for their brakes") && missing.allSatisfy { on.text.contains($0.rawValue) }, on.text) }
                t.expect(RetriesCommand.lines(word: "on", missing: [], waiting: []).first?.hasPrefix("Retries are on:") == true)
                _ = RetriesCommand.run(paths: p, verb: "off", now: t0 + 1)
                t.expect(!RetrySwitch.isOn(word: try Store.open(p).read { try $0.setting(RetrySwitch.name) }, built: Set(RetrySwitch.Brake.allCases)))
            }
        },

        TestCase("D410, the stop brake: a retry that counts down does not start under STOP, nor under its project's; it goes once STOP is lifted") { t in
            for project in [false, true] {
                WorkF.with(t) { p in
                    let m = RetrySuite.woken(p)
                    _ = m.run(t0 + 70, failure: WorkF.busy)
                    if project { try RegistroSwitches(paths: p).setStopped(project: "shop", true) } else { try RegistroSwitches(paths: p).setStopped(true) }
                    for s in stride(from: 75.0, to: 400, by: 20) { m.look(t0 + s) }
                    t.expectEqual(m.launcher.units.count, 1, "held under STOP (\(project ? "the project's" : "all"))")
                    if project { try RegistroSwitches(paths: p).setStopped(project: "shop", false) } else { try RegistroSwitches(paths: p).setStopped(false) }
                    for s in stride(from: 400.0, to: 500, by: 20) { m.look(t0 + s) }
                    t.expectEqual(m.launcher.units.count, 2, "and goes once it is lifted: \(m.states())")
                }
            }
        },

        TestCase("D410: what counts down to its retry is listed with its time and how to start it now (E-T14)") { t in
            WorkF.with(t) { p in
                let m = RetrySuite.woken(p)
                _ = m.run(t0 + 70, failure: WorkF.busy)
                let lines = RetriesCommand.waiting(p, now: t0 + 71)
                t.expectEqual(lines.count, 1, "\(lines)")
                t.expect(lines.first?.contains("transient 1 at") == true && lines.first?.contains("lampd task retry --id") == true, "\(lines)")
            }
        },
    ])

    // MARK: the role page

    static let page = TestSuite("lampd: recover by itself — what the role page says, and «Retry now» (E-T14)", [

        // theirs: server/src/__tests__/issue-scheduled-retry-routes.test.ts › starts a scheduled retry now when the task Retry is clicked during its countdown
        TestCase("E-T14: a retry that counts down is in line with its time and its lane; the Mac's «Retry now» starts it at once, once") { t in
            WorkF.with(t) { p in
                let m = RetrySuite.woken(p)
                _ = m.run(t0 + 70, failure: WorkF.busy)
                var desk = CrewDesk(paths: p, environment: ["HOME": p.home], caller: .person, now: { t0 + 72 })
                desk.madeExecutor = { m.executor }
                // What its line says (CrewRead.line), from the run that counts down.
                guard let waiting = m.runs().last, waiting.state == .scheduled, let at = waiting.notBefore else { t.fail("no retry counts down: \(m.states())"); return }
                let why = CrewWords.retry(lane: waiting.lane?.rawValue, attempt: waiting.attempt, at: at)
                t.expect(why.hasPrefix("Tried again at ") && why.contains("it failed for a moment (try 1)"), why)
                let task = waiting.execution
                let units = m.launcher.units.count
                let answer = desk.answer(CrewAsk(.again, project: "shop", role: "ceo", task: task))
                t.expect(answer.ok, answer.words ?? "")
                t.expectEqual(m.launcher.units.count, units + 1, "started now")
                // The run that counted down is the one that goes: no other made in its place.
                t.expectEqual(m.runs().last?.id, waiting.id)
                // The person's retry, with its receipt (E-T15), not a resume.
                t.expectEqual(try Store.open(p).read { try $0.query("SELECT run FROM retryReceipts").compactMap { $0["run"]?.text } }, [waiting.id])
                t.expectEqual(m.runs().last?.state, .launched)
                _ = desk.answer(CrewAsk(.again, project: "shop", role: "ceo", task: task))
                t.expectEqual(m.launcher.units.count, units + 1, "a second click is the same run")
            }
        },
    ])

    // MARK: E-R13, E-R14

    static let graph = TestSuite("lampd: recover by itself — work blocked behind a leaf nobody will move (E-R13, E-R14)", [

        // theirs (adapted): server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › detects cancelled blockers and uninvokable blocker assignees deterministically
        TestCase("E-R13, E-R14: a waits for b, whose role is gone: the person is told once, the card names the one above it, and nobody is woken") { t in
            WorkWakesSuite.with(t) { s in
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                _ = s.person(["assign", "--item", "b", "--to", "cto"])
                s.settle(2)
                sql(s.p, "INSERT INTO workWaits (item, waitsFor) VALUES ('a', 'b')")
                sql(s.p, "UPDATE work SET state = 'blocked' WHERE item = 'a'")
                // cto leaves the team.
                var team = TeamsConfig.load(s.p.teamsFile).projects["shop"]!
                team.roles = ["ceo", "qa"]
                try TeamsConfig(projects: ["shop": team]).encoded().write(to: URL(fileURLWithPath: s.p.teamsFile))
                s.look(100); s.look(100); s.look(100)
                let cards = s.m.registro().all.filter { $0.isOpen && $0.item.title == "Blocked with nobody to move it" }
                t.expectEqual(cards.count, 1, "\(s.m.registro().all.map { "\($0.item.title) \($0.isOpen)" }) a: \(s.work("a")) b: \(s.work("b")) \((try? Store.open(s.p).read { try RecoveryDesk.actions($0, "1 = 1").map { "\($0.state.rawValue) \($0.note ?? "")" } }) ?? [])")
                t.expect(cards.first?.item.detail?.contains("whose role, cto") == true, cards.first?.item.detail ?? "")
                t.expect(cards.first?.item.detail?.contains("ceo is the one to look at it") == true, cards.first?.item.detail ?? "")
                t.expectEqual(s.m.wakes().filter { $0.reason == WakeReason.graphBackstop.rawValue }.count, 0, "a finding wakes nobody: Paperclip names the owner and spends nothing")
                // In the person's Inbox at once, though it names the director: Paperclip lists a
                // liveness finding in the board's inbox as found, with its owner.
                let inbox = ItemReach.inbox(paths: s.p, state: s.m.registro(), now: s.now, heartbeat: s.now)
                t.expectEqual(inbox.rows.filter { $0.id == cards.first?.item.id }.map(\.section), [.broken], "\(inbox.rows.map { "\($0.id) \($0.section)" })")
                // b given to a role that is there: a path again, the card goes.
                sql(s.p, "UPDATE work SET role = 'qa' WHERE item = 'b'")
                s.look(100)
                t.expectEqual(s.m.registro().all.filter { $0.isOpen && $0.item.title == "Blocked with nobody to move it" }.count, 0, "closed once it has a path")
            }
        },

        // theirs (adapted): server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › skips paused stalled review assignees when choosing recovery owner candidates
        TestCase("E-R13, E-R14: a waits (`work depends`) for b, put aside, whose role and its manager are paused: the card names the next who can, retries off or on, and nobody is woken") { t in
            WorkWakesSuite.with(t) { s in
                _ = s.person(["assign", "--item", "b", "--to", "cto", "--backlog"])
                let depends = s.person(["depends", "--item", "a", "--on", "b"])
                t.expectEqual(depends.code, 0, depends.text)
                for role in ["cto", "ceo"] {
                    sql(s.p, "INSERT INTO roles (id, project, role, state, version, holds, createdAt, updatedAt) VALUES ('shop/\(role)', 'shop', '\(role)', 'paused', 1, '[]', '2027-01-01T00:00:00.000Z', '2027-01-01T00:00:00.000Z') ON CONFLICT(id) DO UPDATE SET state = 'paused'")
                }
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                s.settle(1)
                s.look(100); s.look(100)
                let cards = s.m.registro().all.filter { $0.isOpen && $0.item.title == "Blocked with nobody to move it" }
                t.expectEqual(cards.count, 1, "\(s.m.registro().all.map(\.item.title)) a: \(s.work("a")) b: \(s.work("b"))")
                // cto, b's own, is paused; ceo, whom it answers to and the one at the top, is paused: the next is qa, the first who can.
                t.expectEqual(cards.first?.item.owner.role, "qa", cards.first?.item.detail ?? "")
                t.expect(cards.first?.item.detail?.contains("which is put aside") == true && cards.first?.item.detail?.contains("qa is the one to look at it (ordered_invokable_fallback)") == true, cards.first?.item.detail ?? "")
                s.put(RetrySwitch.name, "off"); s.look(100)
                s.put(RetrySwitch.name); s.look(100); s.look(100)
                t.expectEqual(s.m.wakes().filter { $0.reason == WakeReason.graphBackstop.rawValue }.count, 0, "nobody is woken by a finding")
                t.expectEqual(s.m.registro().all.filter { $0.isOpen && $0.item.title == "Blocked with nobody to move it" }.count, 1, "said once")
                let inbox = ItemReach.inbox(paths: s.p, state: s.m.registro(), now: s.now, heartbeat: s.now)
                t.expectEqual(inbox.rows.filter { $0.id == cards.first?.item.id }.map(\.section), [.broken], "in the Inbox at once: \(inbox.rows.map { "\($0.id) \($0.section)" })")
            }
        },

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › does not flag a live blocked chain with an active assignee and wake path
        TestCase("E-R13: nothing is said when the blocker has a path: its role is there and may run") { t in
            WorkWakesSuite.with(t) { s in
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                _ = s.person(["assign", "--item", "b", "--to", "cto"])
                s.settle(2)
                sql(s.p, "INSERT INTO workWaits (item, waitsFor) VALUES ('a', 'b')")
                sql(s.p, "UPDATE work SET state = 'blocked' WHERE item = 'a'")
                s.look(100); s.look(100)
                t.expectEqual(s.m.registro().all.filter { $0.item.title == "Blocked with nobody to move it" }.count, 0)
            }
        },
    ])

    // MARK: A-M04, A-M17

    static let prompts = TestSuite("lampd: recover by itself — what a run that goes on reads (A-M04, A-M17)", [

        // theirs (adapted): packages/adapter-utils/src/server-utils.test.ts › renderPaperclipWakePrompt › asks process-loss retries to lead with the work instead of narrating recovery
        TestCase("A-M17: the run that goes on after the machine's shutdown reads the instruction of its cause, and to lead with the work") { t in
            WorkF.with(t) { p in
                let m = RetrySuite.woken(p)
                cut(m, at: t0 + 70)
                for s in stride(from: 75.0, to: 400, by: 5) where m.runs().last?.state != .launched { m.look(t0 + s) }
                let read = m.run(t0 + 400) ?? ""
                t.expect(read.contains("Your previous run on this task was lost (the machine was shut down under it)"), String(read.suffix(600)))
                t.expect(read.contains(RecoveryWords.leadWithWork) && read.contains("- attempt: 1"), String(read.suffix(600)))
            }
        },

        // theirs: packages/adapter-utils/src/server-utils.test.ts › renderPaperclipWakePrompt › renders the simplified-english interaction directive only when the payload enables it
        TestCase("A-M18: with plainWords in lampd's configuration every run is told how to write what it asks the person; without it, nothing") { t in
            for on in [false, true] {
                WorkF.with(t) { p in
                    WorkF.shop(p)
                    if on { ExecutorSuite.config(p, #"{"executor":true,"registro":true,"teams":["shop"],"plainWords":true}"#) }
                    let m = Machine(p)
                    WorkF.item(p, "b1", at: t0)
                    m.look(t0 + 1); m.look(t0 + 61)
                    let read = m.run(t0 + 70) ?? ""
                    t.expectEqual(read.contains("Simplified Technical English"), on, "\(on)")
                }
            }
        },

        // theirs (adapted): packages/adapter-utils/src/prompt-sections.test.ts › task and event section ownership › preserves resumed wake data without reintroducing generic procedures
        TestCase("A-M04: whole on a fresh conversation or a wake that gives work; its title alone on a resumed one woken by the person's words") { t in
            let wake = { (reason: WakeReason) in WakeDesk.make(.init(project: "shop", role: "qa"), reason, source: .onDemand, item: "a", by: .person, "you", at: t0) }
            let run = Engine.Run(execution: "e", n: 2, project: "shop", role: "qa", state: .launched, unit: "u", account: "a", at: t0)
            t.expect(WakeDesk.readsWhole(fresh: true, wakes: [wake(.commented)], run: run), "fresh")
            t.expect(WakeDesk.readsWhole(fresh: false, wakes: [wake(.assigned)], run: run), "work given")
            t.expect(!WakeDesk.readsWhole(fresh: false, wakes: [wake(.commented)], run: run), "resumed, a word: the delta")
            var retry = run
            retry.lane = .restart
            t.expect(WakeDesk.readsWhole(fresh: false, wakes: [wake(.commented)], run: retry), "going on after an end")
        },
    ])

    // MARK: A-M10, A-M11, A-M12

    /// a, with b part of it, both todo and nobody's run on them; ceo watches a.
    static func watched(_ p: LampDPaths) throws {
        CheckoutSuite.team(p, items: ["a", "b"])
        try Store.open(p, now: { t0 }).write { tx in
            try tx.insert(Engine.Work(item: "a", project: "shop", role: "cto", state: .inProgress, at: t0))
            try tx.insert(Engine.Work(item: "b", project: "shop", role: "qa", state: .todo, at: t0))
            try tx.link("b", "child_of", "a", by: "check")
        }
        let set = WatchdogCommand.run(paths: p, item: "a", role: "ceo", instructions: "Mind the release date.", clear: false, now: t0)
        precondition(set.code == 0, set.text)
    }

    static let watchdog = TestSuite("lampd: recover by itself — a watchdog for a piece of work (A-M10, A-M11, A-M12)", [

        TestCase("A-M11, A-M12: the whole has stopped: its watchdog is woken once, with its mandate, the stop and the person's words under it; the same stop again wakes nobody") { t in
            WorkF.with(t) { p in
                try watched(p)
                let desk = WatchdogDesk(paths: p)
                let first = desk.tick(now: t0 + 60, enabled: ["shop"], automatic: true)
                guard case .stopped(let snapshot)? = first["a"] else { t.fail("\(first)"); return }
                t.expectEqual(snapshot.materialLeaves.map(\.issueId), ["b"], "b is the leaf: a has a part")
                let woken = try Store.open(p).read { try $0.all(Engine.Wake.self, where: "reason = ?", [.text(WakeReason.watchdogReview.rawValue)]) }
                t.expectEqual(woken.map { "\($0.role) \($0.item ?? "-")" }, ["ceo a"])
                let words = woken.first.flatMap { RecoveryDesk.text($0, "text") } ?? ""
                t.expect(words.contains("You are this work's watchdog") && words.contains("- b: todo, qa's") && words.contains(snapshot.fingerprint), words)
                t.expect(words.range(of: "Mind the release date.").map { r in words.range(of: "Safety:").map { $0.lowerBound < r.lowerBound } ?? false } ?? false, "the person's words under the mandate")
                _ = desk.tick(now: t0 + 120, enabled: ["shop"], automatic: true)
                _ = try Store.open(p).write { try $0.query("UPDATE wakes SET state = 'delivered'") }
                let again = desk.tick(now: t0 + 180, enabled: ["shop"], automatic: true)
                guard case .alreadyReviewed? = again["a"] else { t.fail("\(again)"); return }
                t.expectEqual(try Store.open(p).read { try $0.all(Engine.Wake.self, where: "reason = ?", [.text(WakeReason.watchdogReview.rawValue)]) }.count, 1, "once a stop")
            }
        },

        TestCase("A-M12: the engine's look ticks the watchdogs, with the monitors (TaskExecutor.watch)") { t in
            WorkF.with(t) { p in
                try watched(p)
                let ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
                ex.watch(now: t0 + 60, enabled: ["shop"], stopped: false, projectStopped: { _ in false })
                t.expectEqual(try Store.open(p).read { try $0.all(Engine.Wake.self, where: "reason = ?", [.text(WakeReason.watchdogReview.rawValue)]) }.count, 1)
            }
        },

        // theirs (adapted): server/src/__tests__/issue-watchdogs-routes.test.ts › issue watchdog routes › does not create an immediate watchdog review for a newly assigned issue
        TestCase("A-M11: a part with a run going on, or a wake waiting for one: alive, and nobody is woken; a part made under 15 s ago waits its first run") { t in
            WorkF.with(t) { p in
                try watched(p)
                try Store.open(p, now: { t0 }).write { tx in
                    _ = try WakeRound.ask(tx, WakeDesk.make(.init(project: "shop", role: "qa"), .assigned, source: .assignment, item: "b", by: .person, "you", at: t0), automatic: true)
                }
                let live = WatchdogDesk(paths: p).tick(now: t0 + 60, enabled: ["shop"], automatic: true)
                guard case .live(let ids)? = live["a"] else { t.fail("\(live)"); return }
                t.expectEqual(ids, ["b"])
                let fresh = WatchdogDesk(paths: p).tick(now: t0 + 5, enabled: ["shop"], automatic: true)
                guard case .live? = fresh["a"] else { t.fail("\(fresh)"); return }
            }
            WorkF.with(t) { p in
                try watched(p)
                let fresh = WatchdogDesk(paths: p).tick(now: t0 + 5, enabled: ["shop"], automatic: true)
                guard case .pendingFirstRun? = fresh["a"] else { t.fail("\(fresh)"); return }
            }
        },

        // theirs (adapted): server/src/__tests__/issue-watchdogs-routes.test.ts › issue watchdog routes › routes watchdog-discovered product bugs outside the watched source tree with evidence links
        TestCase("A-M14: the watchdog's run files a product bug apart from the work, with its evidence; another role, or no evidence, is refused") { t in
            WorkF.with(t) { p in
                try watched(p)
                let ceo = TaskRecord.TeamRef(project: "shop", role: "ceo")
                let filed = WatchdogCommand.bug(paths: p, from: "b", title: "Checkout drops the coupon", detail: "Seen on every order.", evidence: ["https://example.com/log/1"], role: ceo, watching: "a", now: t0 + 60)
                t.expectEqual(filed.code, 0, filed.text)
                let bug = RegistroStore(paths: p).state().all.first { $0.item.title == "Checkout drops the coupon" }
                t.expect(bug?.item.kind == .problem && bug?.item.source.via == "watchdog" && bug?.item.related == ["b"], "\(String(describing: bug?.item))")
                t.expect(bug?.item.detail?.contains("https://example.com/log/1") == true, bug?.item.detail ?? "")
                t.expectEqual(try Store.open(p).read { try $0.query("SELECT 1 FROM workLinks WHERE item = ?", [.text(bug?.item.id ?? "")]) }.count, 0, "not part of the watched work")
                t.expectEqual(WatchdogCommand.bug(paths: p, from: "b", title: "X", detail: nil, evidence: ["https://example.com"], role: .init(project: "shop", role: "qa"), watching: "a", now: t0).code, 1, "qa watches nothing")
                t.expectEqual(WatchdogCommand.bug(paths: p, from: "b", title: "X", detail: nil, evidence: [], role: ceo, watching: "a", now: t0).code, 2, "no evidence")
                t.expectEqual(WatchdogCommand.bug(paths: p, from: "b", title: "X", detail: nil, evidence: ["https://example.com"], role: nil, watching: nil, now: t0).code, 1, "not a run")
                t.expectEqual(WatchdogCommand.bug(paths: p, from: "b", title: "X", detail: nil, evidence: ["https://example.com"], role: ceo, watching: nil, now: t0).code, 1, "ceo's run that is no watchdog's")
            }
        },
        TestCase("A-M14: the command line the watchdog's prompt teaches is the one the parser takes and the usage shows, with --evidence repeated; the real binary does not call it unknown") { t in
            WorkF.with(t) { p in
                try watched(p)
                let prompt = WatchdogMandate.text(item: "a", title: "The shop", fingerprint: "f", leaves: [], instructions: nil)
                guard let line = prompt.components(separatedBy: "\n").first(where: { $0.contains("lampd item bug") }), let at = line.range(of: "lampd item bug") else { return t.fail(prompt) }
                let taught = String(line[at.lowerBound...])
                let filled = taught.replacingOccurrences(of: "<item>", with: "b").replacingOccurrences(of: "<words>", with: "Checkout-drops-the-coupon")
                    .replacingOccurrences(of: "<link>", with: "https://example.com/log/1").replacingOccurrences(of: ". It is not fixed inside this work.", with: "")
                let words = Array(filled.split(separator: " ").map(String.init).dropFirst()) + ["--evidence", "https://example.com/log/2"]
                t.expectEqual(LampDArguments.check(words), .run, words.joined(separator: " "))
                let usage = LampDArguments.verbs.first { $0.path == ["item", "bug"] }?.usage ?? ""
                t.expect(usage.contains("--evidence <link>…") && taught.contains("--evidence <link>"), usage)
                let real = RecoverLaneSuite.binary(p, words)
                t.expect(!real.out.contains("unknown option") && real.out.contains("only a watchdog's run"), real.out)
                let filed = WatchdogCommand.bug(paths: p, from: "b", title: "Checkout drops the coupon", detail: nil, evidence: WatchdogCommand.evidence(words), role: .init(project: "shop", role: "ceo"), watching: "a", now: t0 + 60)
                t.expectEqual(filed.code, 0, filed.text)
                let bug = RegistroStore(paths: p).state().all.first { $0.item.title == "Checkout drops the coupon" }
                t.expect(bug?.item.detail?.contains("- https://example.com/log/1\n- https://example.com/log/2") == true, bug?.item.detail ?? "none")
            }
        },

        // theirs (adapted): server/src/__tests__/issue-watchdogs-routes.test.ts › issue watchdog routes › enforces persisted watchdog scope for issue mutations and child creation
        TestCase("A-M13: a watchdog's run writes inside the work it watches alone; it reads anything; another run is not bound by it") { t in
            WorkF.with(t) { p in
                try watched(p)
                WorkF.item(p, "c", at: t0)
                let run = Engine.Run.id("w", 1)
                try Store.open(p, now: { t0 }).write { tx in
                    try tx.insert(Engine.Execution(id: "w", origin: "auto", status: "ready", spec: StoreChild.spec("w"), createdAt: t0, updatedAt: t0))
                    try tx.insert(Engine.Run(execution: "w", n: 1, project: "shop", role: "ceo", state: .running, unit: "u", account: "a", at: t0))
                    var wake = WakeDesk.make(.init(project: "shop", role: "ceo"), .watchdogReview, source: .automation, item: "a", by: .lampd, "watchdog", at: t0)
                    wake.run = run
                    try tx.insert(wake)
                }
                t.expectNil(WatchdogScope.refusal(["work", "release", "--item", "b"], run: run, paths: p), "a part of it")
                t.expectNil(WatchdogScope.refusal(["item", "show", "--item", "c"], run: run, paths: p), "reading")
                t.expect(WatchdogScope.refusal(["work", "release", "--item", "c"], run: run, paths: p)?.contains("not part of a") == true)
                t.expect(WatchdogScope.refusal(["work", "block", "--item", "b", "--on", "c"], run: run, paths: p)?.contains("c is not part of a") == true, "every item it names")
                t.expectNil(WatchdogScope.refusal(["work", "release", "--item", "c"], run: "other#1", paths: p), "another run")
                // Another watchdog's work inside it.
                _ = WatchdogCommand.run(paths: p, item: "b", role: "qa", instructions: nil, clear: false, now: t0)
                t.expect(WatchdogScope.refusal(["work", "release", "--item", "b"], run: run, paths: p)?.contains("another watchdog's work") == true)
            }
        },

        // theirs (adapted): server/src/__tests__/issue-watchdogs-routes.test.ts › issue watchdog routes › creates, updates, reads, lists, and removes an issue watchdog with activity logs
        TestCase("A-M12: the watch is the person's: an agent is refused by the real binary; a role the team does not have is refused; --clear takes it away; off, the wake is kept held") { t in
            t.expect(PersonOnly.gate(["item", "watchdog", "--item", "a", "--role", "ceo"], caller: { .agent("a run") })?.contains("only the person may set who watches a piece of work") == true)
            t.expectNil(PersonOnly.gate(["item", "watchdog", "--item", "a", "--role", "ceo"], caller: { .person }))
            WorkF.with(t) { p in
                try watched(p)
                t.expectEqual(WatchdogCommand.run(paths: p, item: "a", role: "nobody", instructions: nil, clear: false, now: t0).code, 1)
                _ = WatchdogDesk(paths: p).tick(now: t0 + 60, enabled: ["shop"], automatic: false)
                let held = try Store.open(p).read { try $0.all(Engine.Wake.self, where: "reason = ?", [.text(WakeReason.watchdogReview.rawValue)]) }
                t.expectEqual(held.map { "\($0.state.rawValue) \($0.holdReason ?? "-")" }, ["held automatic_off"])
                t.expectEqual(WatchdogCommand.run(paths: p, item: "a", role: nil, instructions: nil, clear: true, now: t0).code, 0)
                t.expectNil(WatchdogDesk(paths: p).of("a"))
            }
        },
    ])

    // MARK: A-M05, E-R20, A-M15

    static let finish = TestSuite("lampd: recover by itself — the wake rendered whole, stranded work by its class, the watch from the Mac (A-M05, E-R20, A-M15)", [

        TestCase("A-M05: a role's run reads why it is woken, the comment that woke it and whose — an agent's word that woke nobody is not carried —, its parts, and what it waits for") { t in
            WorkWakesSuite.with(t) { s in
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                s.settle(1)
                sql(s.p, "INSERT INTO workLinks (item, kind, other, by, at) VALUES ('b', 'child_of', 'a', 'check', '2027-01-01T00:00:00.000Z')")
                sql(s.p, "INSERT INTO workWaits (item, waitsFor) VALUES ('a', 'c')")
                s.now += 10
                try RegistroStore(paths: s.p).append([
                    RegistroEvent(at: s.now, .said(item: "a", message: ItemMessage(id: "m-cto-1", by: "agent", name: "cto", text: "I would not.", at: s.now), back: nil)),
                    RegistroEvent(at: s.now + 1, .said(item: "a", message: ItemMessage(id: "m-you-1", by: "you", text: "Use the blue button.", at: s.now + 1), back: nil)),
                ])
                s.look(5)
                let read = s.m.run(s.now + 5) ?? ""
                t.expect(read.contains("- reason: issue_commented"), String(read.prefix(1500)))
                t.expect(read.contains("New words, in order:") && read.contains("by person") && read.contains("Use the blue button."), String(read.prefix(2500)))
                t.expect(!read.contains("I would not."), "another agent's word that woke nobody: \(read.prefix(2500))")
                t.expect(read.contains("Its parts:\n- b:"), String(read.suffix(1500)))
                t.expect(read.contains("It waits for: c. c is still open"), String(read.suffix(1500)))
            }
        },

        // theirs: server/src/services/recovery/service.ts#classifyContinuationFailure at dadbc495
        TestCase("E-R20: what no try changes is the person's at once; a passing fault three times, a minute then two apart; anything else once; progress a moment ago waits") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let store = try Store.open(p, now: { t0 })
                try store.write { tx in
                    var x = Engine.Execution(id: "e", origin: "auto", status: "failed", spec: StoreChild.spec("e"), createdAt: t0, updatedAt: t0)
                    x.project = "shop"; x.item = "i"
                    try tx.insert(x)
                    for (n, code) in [(1, RunErrorClass.loginRequired.rawValue), (2, "process_lost"), (3, "it_broke")] {
                        var run = Engine.Run(execution: "e", n: n, project: "shop", role: "qa", state: .failed, unit: "u", account: "a", at: t0)
                        run.errorCode = code; run.endedAt = t0 - 3600
                        try tx.insert(run)
                    }
                }
                func verdict(_ n: Int, at: Date) throws -> RecoveryDesk.Stranded { try Store.open(p, now: { at }).read { try RecoveryDesk.stranded($0, run: Engine.Run.id("e", n), project: "shop", item: "i") } }
                func claim(_ at: Date) throws {
                    try Store.open(p).write { try $0.query("INSERT INTO recoveryClaims (id, project, role, item, violation, stateKey, attempt, outcome, message, at, updatedAt) VALUES (?, 'shop', 'qa', 'i', 'no_pending_path', 'k', 1, 'queued', 'm', ?, ?)",
                                                          [.text(UUID().uuidString), .text(EngineRowCodec.stamp(at)), .text(EngineRowCodec.stamp(at))]) }
                }
                guard case .block = try verdict(1, at: t0) else { return t.fail("never: \(try verdict(1, at: t0))") }
                t.expectEqual(try verdict(2, at: t0), .go, "transient, none spent")
                t.expectEqual(try verdict(3, at: t0), .go, "plain, none spent")
                try claim(t0)
                t.expectEqual(try verdict(2, at: t0 + 10), .wait(t0 + 60), "a minute after the first")
                guard case .block = try verdict(3, at: t0 + 10) else { return t.fail("plain: once") }
                try claim(t0 + 60)
                t.expectEqual(try verdict(2, at: t0 + 70), .wait(t0 + 180), "two after the second")
                try claim(t0 + 180)
                guard case .block = try verdict(2, at: t0 + 400) else { return t.fail("transient: three") }
                // Progress shown a moment ago.
                try Store.open(p, now: { t0 }).write { tx in
                    _ = try tx.query("UPDATE runs SET endedAt = ? WHERE id = ?", [.text(EngineRowCodec.stamp(t0 - 60)), .text(Engine.Run.id("e", 2))])
                    try tx.note(run: Engine.Run.id("e", 2), kind: StoreTransaction.progressKind, sourceEvent: "progress", by: "exec")
                }
                t.expectEqual(try verdict(2, at: t0), .wait(t0 - 60 + RecoveryDesk.progressGrace))
            }
        },

        // The live sweep's two reds (p-alpha 4bcea82f): recovery met P3's review path (A-A18, A-I27).
        TestCase("A-A18, A-I27: work in review is never recovery's leaf: no finding, no action; the person's verdict is not refused for a mend that is not there") { t in
            WorkF.with(t) { p in
                CheckoutSuite.team(p, items: ["a", "b"])
                try Store.open(p, now: { t0 }).write { tx in
                    try tx.insert(Engine.Work(item: "a", project: "shop", role: "cto", state: .blocked, at: t0))
                    try tx.insert(Engine.Work(item: "b", project: "shop", role: "qa", state: .inReview, at: t0))
                    try tx.query("INSERT INTO workWaits (item, waitsFor) VALUES ('a', 'b')")
                }
                let team = TeamsConfig.load(p.teamsFile).projects["shop"]!
                let found = RecoveryDesk(paths: p).graph(project: "shop", team: team, now: t0 + 60)
                t.expectEqual(found.map(\.state.rawValue), [], "a review waits on the person, not on recovery")
                t.expectEqual(try Store.open(p).read { try RecoveryDesk.actions($0, "item = 'b'") }.count, 0)
                t.expectNil(try Store.open(p).read { try ReviewPath.of($0, item: "b", now: t0 + 60) }, "stalled: the verdict is the person's")
            }
        },

        TestCase("A-A18: a recovery covers a review only when it will act — retries on; off, the review is stalled and its card goes to the person") { t in
            WorkF.with(t) { p in
                CheckoutSuite.team(p, items: ["b"])
                try Store.open(p, now: { t0 }).write { tx in
                    try tx.insert(Engine.Work(item: "b", project: "shop", role: "qa", state: .inReview, at: t0))
                    try RecoveryDesk.upsert(tx, RecoveryAction(id: "ra-1", project: "shop", item: "b", role: "qa", cause: .stranded, fingerprint: "f", owner: .role("qa"),
                                                               nextAction: "mend it", maxAttempts: 1, at: t0))
                }
                t.expectNil(try Store.open(p).read { try ReviewPath.of($0, item: "b", now: t0 + 60) }, "off: nobody mends it")
                WorkF.switchOn(p)
                t.expectEqual(try Store.open(p).read { try ReviewPath.of($0, item: "b", now: t0 + 60)?.kind }, .recovery, "on: it is mended")
            }
        },

        // theirs (adapted): server/src/__tests__/issue-watchdogs-routes.test.ts › issue watchdog routes › creates, updates, reads, lists, and removes an issue watchdog with activity logs
        TestCase("A-M15: the Mac's watch: set from the role page as the person's act, refused to an agent, taken off") { t in
            WorkF.with(t) { p in
                try watched(p)
                _ = WatchdogCommand.run(paths: p, item: "a", role: nil, instructions: nil, clear: true, now: t0)
                let desk = CrewDesk(paths: p, environment: ["HOME": p.home], caller: .person, now: { t0 })
                let set = desk.answer(CrewAsk(.watchdog, project: "shop", role: "ceo", text: "Mind the release date.", path: "a", on: true))
                t.expect(set.ok, set.words ?? "")
                t.expectEqual(WatchdogDesk(paths: p).of("a")?.role, "ceo")
                t.expectEqual(WatchdogDesk(paths: p).of("a")?.instructions, "Mind the release date.")
                t.expect(CrewDesk(paths: p, environment: ["HOME": p.home], caller: .agent("a run"), now: { t0 }).answer(CrewAsk(.watchdog, project: "shop", role: "ceo", path: "b", on: true)).ok == false)
                t.expectNil(WatchdogDesk(paths: p).of("b"))
                t.expect(desk.answer(CrewAsk(.watchdog, project: "shop", role: "ceo", path: "a", on: false)).ok)
                t.expectNil(WatchdogDesk(paths: p).of("a"))
            }
        },
    ])

    static func sql(_ p: LampDPaths, _ text: String) { _ = try? Store.open(p).write { try $0.query(text) } }
}
