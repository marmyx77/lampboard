import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// A run from its row to its end: every change a move from the state its writer saw.
enum RunSuite {

    static let t0 = WorkF.t0
    typealias Machine = WorkF.Machine

    static func spec(_ p: LampDPaths, _ id: String = "t1") -> TaskSpec { ExecutorSuite.spec(p, id: id) }

    static func get(_ p: LampDPaths, _ id: String) -> Engine.Run? { (try? Store.open(p).read { try $0.get(Engine.Run.self, id) }) ?? nil }
    static func events(_ p: LampDPaths, _ run: String) -> [Engine.RunEvent] {
        (try? Store.open(p).read { try $0.all(Engine.RunEvent.self, where: "run = ?", [.text(run)], order: "seq") }) ?? []
    }
    static func text(_ json: Engine.JSON?, _ key: String) -> String? {
        guard case .object(let o)? = json, case .string(let s)? = o[key] else { return nil }
        return s
    }
    /// `running>settling exited`, in order.
    static func trail(_ p: LampDPaths, _ run: String) -> [String] {
        events(p, run).filter { $0.kind == "run.state" }.map { "\(text($0.payload, "from") ?? "")>\(text($0.payload, "to") ?? "") \(text($0.payload, "event") ?? "")" }
    }
    static func losses(_ p: LampDPaths) -> [String] {
        ((try? Store.open(p).read { try $0.query("SELECT * FROM casLosses ORDER BY id") }) ?? []).map { "\($0["wanted"]?.text ?? "") expected \($0["expected"]?.text ?? "") found \($0["found"]?.text ?? "") by \($0["by"]?.text ?? "")" }
    }

    static func launched(_ p: LampDPaths) -> Machine {
        let m = Machine(p)
        _ = m.executor.start(spec(p), origin: .person, now: t0)
        return m
    }
    /// Claimed by its exec, the agent at work.
    static func running(_ p: LampDPaths, _ t: Assertions) -> (Machine, Engine.Run, TaskRecord)? {
        let m = launched(p)
        guard let (run, record) = m.executor.claim(id: "t1", run: 1, now: t0 + 5) else { t.fail("not claimed"); return nil }
        return (m, run, record)
    }
    static func result(_ p: LampDPaths, _ line: String) -> TaskResult {
        TaskRunner.run(spec(p), process: TaskRunnerSuite.FakeProcess(lines: [line]), claude: nil, home: p.home, now: { t0 + 20 })
    }
    static func stop(_ by: RunCancellation.Initiator? = .user, _ id: String? = "you", _ reason: String = "enough") -> RunCancellation {
        .requested(by: by, id: id, reason: reason, at: t0 + 10)
    }

    static let moves = TestSuite("lampd: a run, by moves", [

        TestCase("from its row to its end: each state from the one before, numbered with no gap, and the older files told") { t in
            WorkF.with(t) { p in
                let m = launched(p)
                _ = m.run(t0 + 5)
                t.expectEqual(trail(p, "t1#1"), [">queued admit", "queued>launching dispatch", "launching>launched accepted", "launched>running claim",
                                                "running>settling exited", "settling>succeeded succeed"])
                t.expectEqual(events(p, "t1#1").map(\.seq), Array(1...events(p, "t1#1").count))
                let run = get(p, "t1#1")
                t.expectEqual(run?.version, 6); t.expectEqual(run?.queuedAt, t0); t.expectEqual(run?.launchedAt, t0); t.expectEqual(run?.startedAt, t0 + 5); t.expectEqual(run?.endedAt, t0 + 5)
                t.expectEqual(run?.bootId, "boot-1"); t.expectEqual(run?.outcome, .pass); t.expectEqual(run?.session, "ses_1"); t.expectEqual(run?.tokens?.total, 30)
                let phases = StoreSuite.lines(p, .taskRuns).compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])?["phase"] as? String }
                t.expectEqual(phases, ["launching", "launched", "started", "started", "finished"], "an older lampd reads each")
                t.expectEqual(TaskLedger(paths: p).files().runs["t1"]?.last?.phase, .finished)
                t.expectEqual(TaskLedger(paths: p).files().tasks["t1"]?.status, .done)
                t.expectEqual(losses(p), [], "nobody lost")
            }
        },

        TestCase("the run's own Stop is read again at the last look, and nothing of it is started; a later run starts on its scope's session and not on the one it was asked with") { t in
            WorkF.with(t) { p in
                guard let (m, run, record) = running(p, t) else { return }
                t.expectNil(m.executor.lastGate(run, record))
                _ = try m.executor.ledger.transact(now: t0 + 10) { try TaskExecutor.askStop($0, "t1", stop()) }
                t.expectEqual(m.executor.lastGate(run, record), .stopAsked)
            }
            // Verifier six, E-X1 at d7f26012: whose a Stop is was written as the person's whatever asked it.
            for (asked, source) in [(stop(), "operator"), (stop(.system, "role"), "control_plane"),
                                    (RunCancellation(source: .controlPlane, expected: true, initiator: .system, by: "budget", reason: "the cap", at: t0 + 10), "control_plane")] {
                WorkF.with(t) { p in
                    guard let (m, _, _) = running(p, t) else { return }
                    _ = try m.executor.ledger.transact(now: t0 + 10) { try TaskExecutor.askStop($0, "t1", asked) }
                    let row = get(p, "t1#1")
                    t.expectEqual(row?.stopSource, source, "\(asked.by ?? "-")'s Stop")
                    t.expectEqual(row.map(TaskExecutor.stoppedByPerson), source == "operator", "the person's only when it is theirs")
                }
            }
            // Verifier six, E-Q17 at d7f26012: the role's own life asked at the last look had no case.
            WorkF.with(t) { p in
                WorkF.shop(p)
                guard let (m, run, record) = running(p, t) else { return }
                var mine = record
                mine.team = TaskRecord.TeamRef(project: "shop", role: "ceo")
                t.expectNil(m.executor.lastGate(run, mine), "a role that may run")
                m.executor.roleGate = { project, role in "\(project)/\(role): its test failed" }
                t.expectEqual(m.executor.lastGate(run, mine), .role("shop/ceo: its test failed"), "its test failed since the dispatch")
            }
            WorkF.with(t) { p in
                let m = launched(p)
                _ = m.run(t0 + 5)
                t.expectEqual(get(p, "t1#1")?.session, "ses_1")
                var asked = spec(p); asked.session = "ses_old"
                try Store.open(p).write { try $0.put(TaskRecord(id: "t1", spec: asked, origin: .person, status: .done, at: t0 + 6)) }
                _ = m.executor.resume(id: "t1", now: t0 + 10)
                t.expectEqual(m.executor.claim(id: "t1", run: 2, now: t0 + 11)?.1.spec.session, "ses_1")
            }
        },

        TestCase("a session that a run ended at its turn limit, or poisoned, is not the next run's, whoever kept it") { t in
            for code in ["max_turns", "poisoned_session", "unknown_session", "image_processing", "busy"] {
                WorkF.with(t) { p in
                    let m = launched(p)
                    _ = m.run(t0 + 5)
                    _ = m.executor.resume(id: "t1", now: t0 + 10)
                    _ = m.run(t0 + 15, failure: #"{"category":"other","code":"\#(code)","detail":"x","resetsAt":null}"#)
                    guard let record = ExecutorSuite.task(p, "t1") else { return t.fail("no task") }
                    t.expectEqual(m.executor.nextSession(of: record, prompt: nil).session, code == "busy" ? "ses_1" : nil, code)
                }
            }
        },

        TestCase("E-Q12: while lampd closes nothing of the queue starts, and it stays queued") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                m.executor.draining = { true }
                t.expectEqual(m.executor.start(spec(p), origin: .person, now: t0), .queued(run: 1, reason: "t1#1 waits: lampd is stopping"))
                _ = m.look(t0 + 10)
                t.expectEqual(m.launcher.units.count, 0)
                m.executor.draining = { false }
                _ = m.executor.dispatchDue(now: t0 + 60, enabled: [])
                t.expectEqual(m.launcher.units.count, 1)
            }
        },

        // Verifier six, E-Q12 at d7f26012: the look's own drain guard had no case (the dispatcher's covered it).
        TestCase("E-Q12: while lampd closes a look writes nothing: no wake, no end, no recovery; the next lampd's look does") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                WorkF.item(p, "b1", at: t0)
                m.executor.draining = { true }
                m.look(t0 + 1); m.look(t0 + 61)
                t.expectEqual(m.said(), [], "nothing while it closes")
                t.expectEqual(try Store.open(p).read { try $0.query("SELECT count(*) AS n FROM recoveryRuns") }.first?["n"]?.int, 0)
                m.executor.draining = { false }
                m.look(t0 + 62); m.look(t0 + 122)
                t.expect(!m.said().isEmpty, "the next look takes it up: \(m.said())")
            }
        },

        TestCase("E-Q11: nothing starts behind a run whose unit is still there, whatever its row says; it goes when the unit does") { t in
            WorkF.with(t) { p in
                let m = launched(p)
                _ = m.run(t0 + 5)
                t.expectEqual(get(p, "t1#1")?.state, .succeeded)
                m.control.states["lampboard-task-t1"] = .active(invocation: nil)
                t.expectEqual(m.executor.resume(id: "t1", now: t0 + 10), .queued(run: 2, reason: "t1#2 waits for t1#1, whose unit is still there, to end"))
                t.expectEqual(m.executor.dispatchDue(now: t0 + 20, enabled: []).values.filter { if case .launched = $0 { return true }; return false }.count, 0)
                t.expectEqual(m.launcher.units.count, 1)
                m.control.states["lampboard-task-t1"] = .inactive
                _ = m.executor.dispatchDue(now: t0 + 60, enabled: [])
                t.expectEqual(m.launcher.units.count, 2, "\(get(p, "t1#2")?.state.rawValue ?? "-")")
            }
        },

        TestCase("what it cost is written with its end, in one; settled after it, it is the same") { t in
            WorkF.with(t) { p in
                guard let (m, run, record) = running(p, t) else { return }
                func charged() throws -> [Int] { try Store.open(p).read { try $0.query("SELECT input + output AS n FROM costEvents").compactMap { $0["n"]?.int } } }
                t.expect(m.executor.finish(run, record, result(p, ExecutorSuite.answer("t1")), now: t0 + 20), "ended")
                let first = try charged()
                t.expectEqual(first.count, 1, "nothing settled it yet")
                m.executor.settleCosts(run: run.id)
                t.expectEqual(try charged(), first)
            }
        },

        TestCase("a Stop and a natural end: whichever came first, one end, and the one that lost is written down") { t in
            // The Stop first: the end is a cancel, its tokens kept.
            WorkF.with(t) { p in
                guard let (m, run, record) = running(p, t) else { return }
                _ = try m.executor.ledger.transact(now: t0 + 10) { try TaskExecutor.askStop($0, "t1", stop()) }
                t.expectEqual(get(p, run.id)?.state, .stopping)
                t.expect(m.executor.finish(run, record, result(p, ExecutorSuite.answer("t1")), now: t0 + 20), "ended")
                let after = get(p, run.id)
                t.expectEqual(after?.state, .cancelled); t.expectEqual(after?.tokens?.total, 30); t.expectEqual(after?.stopBy, "you"); t.expectEqual(after?.stopSource, "operator")
                t.expectEqual(after?.stopReason, "enough"); t.expectEqual(after?.cause, "asked")
                t.expectEqual(losses(p), ["exited expected running found stopping@5 by exec"], "the exec saw running, and lost")
                t.expectEqual(events(p, run.id).filter { $0.kind == "run.stop_asked" }.count, 1)
                t.expectEqual(ExecutorSuite.task(p, "t1")?.status, .suspended)
                t.expect(ExecutorSuite.task(p, "t1")?.reason == "stopped by you: enough", ExecutorSuite.task(p, "t1")?.reason ?? "")
            }
            // The end first: the Stop is told it had ended, and changes nothing.
            WorkF.with(t) { p in
                let m = launched(p)
                _ = m.run(t0 + 5)
                t.expectEqual(m.executor.stop(id: "t1", stop(), now: { t0 + 10 }), .already("t1#1", .succeeded))
                t.expectEqual(get(p, "t1#1")?.state, .succeeded); t.expectNil(get(p, "t1#1")?.stopRequestedAt)
                t.expectEqual(m.control.stops, [], "no unit is touched")
            }
        },

        TestCase("a Stop racing the end, many times at once: exactly one end each time") { t in
            var cancelled = 0, succeeded = 0
            for i in 0..<25 {
                WorkF.with(t) { p in
                    guard let (m, run, record) = running(p, t) else { return }
                    let outcome = result(p, ExecutorSuite.answer("t1"))
                    DispatchQueue.concurrentPerform(iterations: 2) { side in
                        if side == i % 2 { usleep(UInt32.random(in: 0...2500)) }
                        if side == 0 { _ = try? m.executor.ledger.transact(now: t0 + 10) { try TaskExecutor.askStop($0, "t1", stop()) } }
                        else { m.executor.finish(run, record, outcome, now: t0 + 20) }
                    }
                    let end = get(p, run.id)
                    t.expect(end?.state.isEnded == true, "\(end?.state.rawValue ?? "?")")
                    t.expectEqual(end?.state == .cancelled, end?.stopRequestedAt != nil, "stopped exactly when it was asked before the end")
                    t.expectEqual(trail(p, run.id).filter { $0.contains("settling>") }.count, 1, "one end")
                    if end?.state == .cancelled { cancelled += 1 } else { succeeded += 1 }
                }
            }
            t.expect(cancelled > 0 && succeeded > 0, "both orders were seen: \(cancelled) and \(succeeded)")
        },

        TestCase("a second exec of the same run, and one of a run that is over, run nothing") { t in
            WorkF.with(t) { p in
                guard let (m, _, _) = running(p, t) else { return }
                t.expectNil(m.executor.claim(id: "t1", run: 1, now: t0 + 6)?.0, "claimed once")
                t.expectNil(m.executor.claim(id: "t1", run: 2, now: t0 + 6)?.0, "no such run")
                let process = TaskRunnerSuite.FakeProcess(lines: [])
                t.expectNil(m.executor.exec(id: "t1", run: 1, process: process, claude: nil, home: p.home))
                t.expectEqual(process.invocations.count, 0)
            }
        },

        TestCase("systemd-run said no: failed, nothing ran; answered late: its exec claims it and the task goes on") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                m.launcher.outcome = .failed("no bus")
                t.expectEqual(m.executor.start(spec(p), origin: .person, now: t0), .launchFailed("no bus"))
                let run = get(p, "t1#1")
                t.expectEqual(run?.state, .failed); t.expectEqual(run?.errorCode, "launch_failed"); t.expectEqual(run?.workStarted, false); t.expectEqual(run?.endedAt, t0)
                t.expectEqual(ExecutorSuite.task(p, "t1")?.status, .failed)
                t.expectEqual(ExecutorSuite.runs(p, "t1").last?.phase, .launchFailed)
                m.launcher.outcome = .timedOut
                t.expectEqual(m.executor.start(spec(p, "t2"), origin: .person, now: t0), .launchTimedOut)
                t.expectEqual(get(p, "t2#1")?.state, .launchUnsure)
                guard case .refused = m.executor.start(spec(p, "t2"), origin: .person, now: t0 + 5) else { return t.fail("started beside one that may exist") }
                t.expect(m.executor.claim(id: "t2", run: 1, now: t0 + 40) != nil, "late, and itself")
                t.expectEqual(get(p, "t2#1")?.state, .running); t.expectEqual(ExecutorSuite.task(p, "t2")?.status, .ready)
            }
        },

        TestCase("a run whose process is gone: ended only with proof, and left alone while it may be there") { t in
            // [what systemd says, this boot] → the end.
            for (name, unit, boot, dead) in [("inactive", UnitState.inactive, "boot-1", true), ("alive", .active(invocation: nil), "boot-1", false),
                                             ("another boot, whatever it says", .active(invocation: nil), "boot-2", true),
                                             ("no answer", .unknown, "boot-1", false), ("no answer, another boot", .unknown, "boot-2", true)] {
                WorkF.with(t) { p in
                    guard let (m, run, _) = running(p, t) else { return }
                    m.control.other = unit
                    m.executor.bootId = boot
                    t.expectEqual(m.executor.reap(now: t0 + 60), dead ? ["t1"] : [], name)
                    let after = get(p, run.id)
                    t.expectEqual(after?.state, dead ? .failed : .running, name)
                    if dead {
                        t.expectEqual(after?.errorCode, "process_lost", name)
                        t.expectEqual(ExecutorSuite.task(p, "t1")?.status, .failed, name)
                        t.expect(ExecutorSuite.task(p, "t1")?.reason?.hasPrefix("its run was cut short: ") == true, name)
                        t.expectEqual(m.executor.reap(now: t0 + 61), [], "once")
                    }
                }
            }
            // A process that is seen alive is never called gone.
            WorkF.with(t) { p in
                guard let (m, run, _) = running(p, t) else { return }
                m.control.other = .inactive
                m.executor.spawned = { $0.id == run.id ? .alive : nil }
                t.expectEqual(m.executor.reap(now: t0 + 60), [])
                m.executor.spawned = { _ in .dead }
                t.expectEqual(m.executor.reap(now: t0 + 61), ["t1"])
            }
            // One nobody can tell is not gone: a real process, recorded in another PID namespace. Its run is
            // not ended, and no other starts; past any end it is the person's.
            WorkF.with(t) { p in
                guard let (m, run, _) = running(p, t) else { return }
                let process = Foundation.Process()
                process.executableURL = URL(fileURLWithPath: "/bin/sleep")
                process.arguments = ["60"]
                try process.run()
                defer { process.terminate() }
                let identity = RunIdentity.of(process.processIdentifier)
                try Store.open(p).write { tx in
                    let words = (identity.column ?? "").split(separator: " ")
                    guard words.count == 3 else { return t.fail("no identity here") }
                    try tx.query("UPDATE runs SET pid = ?, processStart = ? WHERE id = ?", [.int(Int64(process.processIdentifier)), .text("\(words[0]) pid:[1] \(words[2])"), .text(run.id)])
                }
                m.control.other = .inactive
                m.executor.spawned = { RunIdentity($0)?.verdict() }
                t.expectEqual(get(p, run.id).flatMap { RunIdentity($0)?.verdict() }, .unsure)
                t.expectEqual(m.executor.reap(now: t0 + 600), [], "not ended")
                t.expectEqual(get(p, run.id)?.state, .running)
                guard case .refused = m.executor.resume(id: "t1", now: t0 + 601) else { return t.fail("a second run beside it") }
                t.expectEqual(m.executor.reap(now: t0 + 90_000), ["t1"])
                t.expectEqual(get(p, run.id)?.state, .unknown, "the person's")
            }
            // Nobody to ask of the unit: the lock of who ran it, free, is proof; held, or with its agent alive, it is none.
            WorkF.with(t) { p in
                guard let (m, run, _) = running(p, t) else { return }
                m.control.other = .unknown
                guard case .held(let lock) = RunLock.take(p, "t1", 1) else { return t.fail("no lock") }
                t.expectEqual(m.executor.reap(now: t0 + 60), [], "held")
                lock.letGo()
                m.executor.spawned = { $0.id == run.id ? .alive : nil }
                t.expectEqual(m.executor.reap(now: t0 + 61), [], "its agent is alive")
                m.executor.spawned = { _ in .dead }
                t.expectEqual(m.executor.reap(now: t0 + 62), ["t1"])
                t.expect(RegistroStore(paths: p).state().all.contains { $0.isOpen && $0.item.title == "Task t1 ended and said nothing" }, "said, once")
            }
            // A unit of the same name with another InvocationID is another run's.
            WorkF.with(t) { p in
                let m = launched(p)
                m.executor.invocation = "inv-1"
                _ = m.executor.claim(id: "t1", run: 1, now: t0 + 5)
                t.expectEqual(get(p, "t1#1")?.invocation, "inv-1")
                m.control.other = .active(invocation: "inv-1")
                t.expectEqual(m.executor.reap(now: t0 + 60), [])
                m.control.other = .active(invocation: "inv-2")
                t.expectEqual(m.executor.reap(now: t0 + 61), ["t1"])
            }
        },

        TestCase("a start that never came: left for as long as a launch may take, then ended as never started; its task is not called lost") { t in
            WorkF.with(t) { p in
                let m = launched(p)
                try Store.open(p, now: { t0 }).write { tx in
                    try tx.query("UPDATE runs SET state = 'launching', launchedAt = NULL WHERE id = 't1#1'")
                }
                m.control.other = .inactive
                t.expectEqual(m.executor.reap(now: t0 + TaskExecutor.launchLost), [], "somebody may be asking now")
                t.expectEqual(m.executor.reap(now: t0 + TaskExecutor.launchLost + 1), ["t1"])
                t.expectEqual(get(p, "t1#1")?.state, .failed); t.expectEqual(get(p, "t1#1")?.errorCode, "never_started"); t.expectEqual(get(p, "t1#1")?.workStarted, false)
                t.expect(ExecutorSuite.task(p, "t1")?.reason?.hasPrefix("it never started: ") == true, ExecutorSuite.task(p, "t1")?.reason ?? "")
                t.expectEqual(m.executor.resume(id: "t1", now: t0 + 200), .launched(run: 2, unit: "lampboard-task-t1"), "the person starts it again")
            }
        },

        TestCase("killed between its result and its end: the next look ends it from the result it kept, once, items and all") { t in
            for state in ["running", "settling"] {
                WorkF.with(t) { p in
                    guard let (m, run, _) = running(p, t) else { return }
                    let asking = ExecutorSuite.answer("t1", text: "QUESTION FOR YOU: Pay?\nPROPOSAL: Pay it\nDEADLINE: 2027-03-01 10:00")
                    m.executor.keep(result(p, asking), run: 1)
                    if state == "settling" { _ = m.executor.exited(run, now: t0 + 21) }
                    m.control.other = .inactive
                    t.expectEqual(m.executor.reap(now: t0 + 60), ["t1"], state)
                    t.expectEqual(get(p, run.id)?.state, .succeeded, state)
                    t.expectEqual(ExecutorSuite.task(p, "t1")?.status, .deferred, state)
                    t.expectEqual(m.registro().all.filter { $0.item.kind == .question }.count, 1, state)
                    t.expectEqual(m.executor.reap(now: t0 + 61), [], state)
                    t.expectEqual(get(p, run.id)?.items.count, 1, state)
                }
            }
        },

        TestCase("with no proof either way a run is given up at its limit, to the second, and the person's resume is what ends it") { t in
            WorkF.with(t) { p in
                guard let (m, run, _) = running(p, t) else { return }
                m.control.other = .unknown
                let limit = t0 + 5 + m.executor.deadline + TaskExecutor.lostAfter
                t.expectEqual(m.executor.reap(now: limit), [])
                t.expectEqual(m.executor.reap(now: limit + 1), ["t1"])
                t.expectEqual(get(p, run.id)?.state, .unknown); t.expectEqual(ExecutorSuite.task(p, "t1")?.status, .unknown)
                guard case .refused = m.executor.start(spec(p), origin: .person, now: limit + 2) else { return t.fail("started again by itself") }
                t.expectEqual(m.executor.resume(id: "t1", now: limit + 3), .launched(run: 2, unit: "lampboard-task-t1"))
                t.expectEqual(get(p, run.id)?.state, .cancelled)
            }
        },

        TestCase("interrupted by the machine: neither a pass nor a failure; one that had ended well is what it was") { t in
            WorkF.with(t) { p in
                guard let (m, run, record) = running(p, t) else { return }
                m.executor.finish(run, record, result(p, ExecutorSuite.answer("t1", outcome: "fail", failure: WorkF.busy)), interrupted: true, now: t0 + 20)
                t.expectEqual(get(p, run.id)?.state, .interrupted); t.expectEqual(get(p, run.id)?.stopSource, "shutdown"); t.expectEqual(get(p, run.id)?.cause, "asked")
            }
            WorkF.with(t) { p in
                guard let (m, run, record) = running(p, t) else { return }
                m.executor.finish(run, record, result(p, ExecutorSuite.answer("t1")), interrupted: true, now: t0 + 20)
                t.expectEqual(get(p, run.id)?.state, .succeeded)
            }
        },

        TestCase("E-Q7: what can never start is cancelled with its reason and said, and what is queued behind it goes on") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                try m.executor.ledger.transact(now: t0) { tx in
                    for id in ["a", "b"] {
                        var one = spec(p, id)
                        if id == "a" { one.folder = p.home + "/gone" }
                        let record = TaskRecord(id: id, spec: one, origin: .person, status: .ready, at: t0)
                        try tx.put(record)
                        _ = try TaskExecutor.queue(tx, record, by: "t")
                    }
                }
                let out = m.executor.dispatchDue(now: t0 + 1, enabled: [])
                t.expectEqual(out["a#1"], .refused("\(p.home)/gone is not a folder here"))
                t.expectEqual(out["b#1"], .launched(run: 1, unit: "lampboard-task-b"))
                t.expectEqual(get(p, "a#1")?.state, .cancelled); t.expectEqual(get(p, "a#1")?.errorCode, "queued_run_claim_rejected"); t.expectEqual(get(p, "a#1")?.workStarted, false)
                t.expectEqual(ExecutorSuite.task(p, "a")?.status, .failed)
                t.expectEqual(m.registro().all.filter { $0.item.title == "a cannot start" && $0.isOpen }.count, 1)
                t.expectEqual(m.executor.dispatchDue(now: t0 + 2, enabled: []).count, 0, "said once")
            }
        },

        TestCase("Item 55: an item whose own work cannot start is the person's to do, though their words on it wait on its role; one that starts again is not") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                let item = RegistroItem(id: "first-a", kind: .question, title: "First task of gone", owner: ItemOwner(project: "gone"), account: "default",
                                        author: "you", source: ItemSource(text: "Write NOTE.md", via: "lampd interview start"), createdAt: t0)
                let word = ItemMessage(id: "m-1", by: "you", text: "Did you write NOTE.md?", at: t0)
                try RegistroStore(paths: p).append([RegistroEvent(at: t0, .created(item)), RegistroEvent(at: t0, .said(item: "first-a", message: word, back: nil))])
                var one = spec(p, "a")
                one.folder = p.home + "/gone"
                try m.executor.ledger.transact(now: t0) { tx in
                    let record = TaskRecord(id: "a", spec: one, origin: .person, status: .ready, item: "first-a", at: t0)
                    try tx.put(record)
                    _ = try TaskExecutor.queue(tx, record, by: "t")
                }
                func place() -> String? {
                    ItemReach.payload(paths: p, state: m.registro(), now: t0 + 3, heartbeat: t0 + 3).rows.first { $0.id == "first-a" }?.place.map { "\($0.view) \($0.group)" }
                }
                t.expectEqual(place(), "waiting agent", "queued: its words wait on the run about to start")
                t.expectEqual(m.executor.dispatchDue(now: t0 + 1, enabled: [])["a#1"], .refused("\(p.home)/gone is not a folder here"))
                t.expectEqual(place(), "todo do", "its start refused: in To do, where lampd lists it")
                // The folder back and the task started again: its words wait on its run once more.
                try m.executor.ledger.transact(now: t0 + 4) { tx in
                    var record = try tx.record("a")!
                    record.status = .ready
                    record.reason = nil
                    try tx.put(record)
                }
                t.expectEqual(place(), "waiting agent", "a hold that no longer stands holds nothing")
            }
        },

        TestCase("Item 56: a team's «cannot start» card names no command, and goes once its team is gone from teams.json; a session's question stays") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                var one = spec(p, "c")
                one.folder = p.home + "/gone"
                try m.executor.ledger.transact(now: t0) { tx in
                    let record = TaskRecord(id: "c", spec: one, origin: .auto, team: .init(project: "shop", role: "ceo"), status: .ready, at: t0)
                    try tx.put(record)
                    _ = try TaskExecutor.queue(tx, record, by: "t")
                }
                let question = RegistroItem(id: "q-shop", kind: .question, title: "Which colour?", owner: ItemOwner(project: "shop"), account: "default",
                                            author: "agent", source: ItemSource(session: "s1", text: "Which colour?", via: "hook"), createdAt: t0)
                try RegistroStore(paths: p).append([RegistroEvent(at: t0, .created(question))])
                _ = m.executor.dispatchDue(now: t0 + 1, enabled: ["shop"])
                func card() -> RegistroState.Entry? { m.registro().all.first { $0.item.title == "c cannot start" } }
                t.expectEqual(card()?.isOpen, true, "its start refused, said")
                t.expect(!(card()?.item.detail ?? "lampd ").contains("lampd "), "no command for the person to type: \(card()?.item.detail ?? "-")")
                AttentionDesk(paths: p).look(try Store.open(p), now: t0 + 2)
                t.expectEqual(card()?.isOpen, true, "its team is there: it stays")
                // The team gone, as the old Remove left it: its folder and its team, no forget.
                try Data("{}".utf8).write(to: URL(fileURLWithPath: p.teamsFile))
                AttentionDesk(paths: p).look(try Store.open(p), now: t0 + 3)
                t.expectEqual(card()?.isOpen, false, "no team is left to start it: it goes")
                t.expectEqual(card().flatMap { ItemActor($0.closedBy ?? "").by }, nil, "closed by a rule, not «by you»")
                t.expectEqual(m.registro()["q-shop"]?.isOpen, true, "a session's question is not lampd's card")
            }
        },

        TestCase("Item 59: Remove from the app closes a project's items as the person's, never «from the command line»") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let question = RegistroItem(id: "q-shop", kind: .question, title: "Which colour?", owner: ItemOwner(project: "shop"), account: "default",
                                            author: "agent", source: ItemSource(session: "s1", text: "Which colour?", via: "hook"), createdAt: t0)
                try RegistroStore(paths: p).append([RegistroEvent(at: t0, .created(question))])
                t.expectEqual(TeamCommand.forget(paths: p, project: "shop", now: t0 + 1, tmux: ProjectTmux(list: { nil }, kill: { _ in })).code, 0)
                let closed = RegistroStore(paths: p).state()["q-shop"]
                t.expectEqual(closed?.isOpen, false)
                t.expectEqual(closed.flatMap { ItemActor($0.closedBy ?? "").by }, "by you")
            }
        },

        TestCase("Item 58: Remove closes the tmux sessions the app opened in the project's folder, and no other") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let folder = ExecutorSuite.folder(p)
                let other = (folder as NSString).deletingLastPathComponent + "/elsewhere"
                let base = NewSession.tmuxName(for: folder, taken: [])
                let listing = ["\(base)\t\(folder)", "\(base)-2\t\(folder)/sub", "\(base)-x\t\(folder)", "mine\t\(folder)", "\(base)\t\(other)", "elsewhere\t\(other)"].joined(separator: "\n")
                var killed: [String] = []
                let said = TeamCommand.forget(paths: p, project: "shop", now: t0 + 1, tmux: ProjectTmux(list: { listing }, kill: { killed.append($0) }))
                t.expectEqual(said.code, 0, said.text)
                t.expectEqual(killed, [base, "\(base)-2"], "its own, by the app's name, started in its folder")
                t.expect(said.text.contains("2 sessions closed"), said.text)
            }
        },

        TestCase("E-Q10, E-Q11: at the claim the caps are asked again, and nothing starts behind a run that may be there") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                func queued(_ id: String) throws {
                    try m.executor.ledger.transact(now: t0) { tx in
                        let record = TaskRecord(id: id, spec: spec(p, id), origin: .auto, team: .init(project: "shop", role: "ceo"), status: .ready, at: t0)
                        try tx.put(record)
                        _ = try TaskExecutor.queue(tx, record, by: "t")
                    }
                }
                try queued("a"); try queued("b")
                let first = m.executor.dispatchDue(now: t0 + 1, enabled: ["shop"])
                t.expectEqual(first["a#1"], .launched(run: 1, unit: "lampboard-task-a"))
                t.expectEqual(first["b#1"], .refused("b#1 waits for a#1 to end"))
                for state in ["running", "stopping", "settling", "launch_unsure"] {
                    try Store.open(p).write { try $0.query("UPDATE runs SET state = ? WHERE id = 'a#1'", [.text(state)]) }
                    t.expectEqual(m.executor.dispatch("b#1", now: t0 + 2), .refused("b#1 waits for a#1 to end"), state)
                }
                try Store.open(p).write { try $0.query("UPDATE runs SET state = 'succeeded' WHERE id = 'a#1'") }
                // The same task's own, with no role to ask.
                try m.executor.ledger.transact(now: t0) { tx in
                    let record = TaskRecord(id: "c", spec: spec(p, "c"), origin: .person, status: .ready, at: t0)
                    try tx.put(record)
                    for _ in 1...2 { _ = try TaskExecutor.queue(tx, record, by: "t") }
                }
                t.expectEqual(m.executor.dispatch("c#2", now: t0 + 2), .refused("c#2 waits for c#1 to end"), "behind one that waits")
                try Store.open(p).write { try $0.query("UPDATE runs SET state = 'stopping' WHERE id = 'c#1'") }
                t.expectEqual(m.executor.dispatch("c#2", now: t0 + 2), .refused("c#2 waits for c#1 to end"))
                try Store.open(p).write { try $0.query("UPDATE runs SET state = 'cancelled' WHERE id LIKE 'c#%'") }
                // The window filled while it waited: cancelled, with the cap that did it; a project that is not lampd's is not started.
                t.expectEqual(m.executor.dispatchDue(now: t0 + 3, enabled: ["blog"]), [:])
                m.executor.windows = { _ in .read(session: .init(percent: 85, resetsAt: t0 + 3600), week: nil) }
                guard case .parked(_, let why) = m.executor.dispatch("b#1", now: t0 + 3) else { return t.fail("not held") }
                t.expect(why.contains("85%"), why)
                t.expectEqual(get(p, "b#1")?.state, .cancelled); t.expectEqual(get(p, "b#1")?.errorCode, "cap")
                t.expectEqual(ExecutorSuite.task(p, "b")?.status, .suspended)
                t.expectEqual(m.launcher.units.count, 1)
            }
        },

        TestCase("E-Q13, E-Q6: what is queued says its place, a person's first; a claim refused is not asked again at once, and is when the task changes") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                try m.executor.ledger.transact(now: t0) { tx in
                    for (id, origin) in [("auto1", TaskRecord.Origin.auto), ("mine", .person), ("auto2", .auto)] {
                        let record = TaskRecord(id: id, spec: spec(p, id), origin: origin, team: .init(project: "shop", role: "ceo"), status: .ready, at: t0)
                        try tx.put(record)
                        _ = try TaskExecutor.queue(tx, record, by: "t")
                    }
                }
                t.expectEqual(Array(m.executor.listLines().suffix(3)), ["queued  mine#1: next", "queued  auto1#1: 2 in line, after mine#1", "queued  auto2#1: 3 in line, after auto1#1"])
                let first = m.executor.dispatchDue(now: t0 + 1, enabled: ["shop"])
                t.expectEqual(first["mine#1"], .launched(run: 1, unit: "lampboard-task-mine"), "the person's first")
                t.expectEqual(first["auto1#1"], .refused("auto1#1 waits for mine#1 to end"))
                t.expectEqual(m.executor.dispatchDue(now: t0 + 5.9, enabled: ["shop"]), [:], "five seconds")
                t.expectEqual(m.executor.dispatchDue(now: t0 + 6, enabled: ["shop"]).count, 2)
                t.expectEqual(m.executor.dispatchDue(now: t0 + 15.9, enabled: ["shop"]), [:], "then ten")
                t.expectEqual(m.executor.dispatchDue(now: t0 + 16, enabled: ["shop"]).count, 2)
                // STOP put on and taken away is another thing to refuse for, and then nothing.
                try RegistroSwitches(paths: p).setStopped(true)
                t.expectEqual(m.executor.dispatchDue(now: t0 + 17, enabled: ["shop"]).count, 2)
                try RegistroSwitches(paths: p).setStopped(false)
                t.expectEqual(m.executor.dispatchDue(now: t0 + 18, enabled: ["shop"]).count, 2, "asked again at once")
            }
        },

        TestCase("E-Q17: STOP between systemd-run and the spawn: no agent; the wake waits for the resume and goes then") { t in
            WorkF.with(t) { p in
                let m = WorkSuite.woken(p, t)
                try RegistroSwitches(paths: p).setStopped(true)
                t.expectNil(m.run(t0 + 65), "no agent is started")
                let run = m.runs()[0]
                t.expectEqual(run.state, .cancelled); t.expectEqual(run.errorCode, "stopped_before_start"); t.expectEqual(run.workStarted, false)
                m.look(t0 + 300)
                t.expectEqual(m.said(), ["item_blocked:b1 held(stopped)"])
                t.expectEqual(m.launcher.units.count, 1)
                try RegistroSwitches(paths: p).setStopped(false)
                m.look(t0 + 400)
                t.expectEqual(m.launcher.units.count, 2)
                t.expect(m.run(t0 + 410)?.contains("b1") == true, "read")
            }
            // A task started under STOP waits too, and starts once when it goes.
            WorkF.with(t) { p in
                let m = Machine(p)
                try RegistroSwitches(paths: p).setStopped(true)
                guard case .queued(_, let why) = m.executor.start(spec(p), origin: .person, now: t0) else { return t.fail("started") }
                t.expect(why.contains("STOP is on"), why)
                try RegistroSwitches(paths: p).setStopped(false)
                t.expectEqual(m.executor.dispatchDue(now: t0 + 5, enabled: []), ["t1#1": .launched(run: 1, unit: "lampboard-task-t1")])
            }
        },

        TestCase("E-Q16: a wake on a run that ended without saying it is nobody's no more, and one on a run that lives stays") { t in
            WorkF.with(t) { p in
                let m = WorkSuite.woken(p, t)
                let scope = WakeDesk.Scope(project: "shop", role: "ceo")
                func release() throws -> String { try Store.open(p, now: { t0 + 70 }).write { try WakeDesk.release($0, scope) }; return m.said()[0] }
                for state in RunState.live.map(\.rawValue) + ["queued", "scheduled", "unknown"] {
                    try Store.open(p).write { try $0.query("UPDATE runs SET state = ?", [.text(state)]) }
                    t.expectEqual(try release(), "item_blocked:b1 queued", state)
                }
                // Never reached: it goes again by itself. Read, or stopped by the person: it does not.
                for (name, sql, wake, held) in [("never reached", "state = 'failed', startedAt = NULL", "queued", "gathering"),
                                                ("read", "state = 'failed', startedAt = createdAt", "claimed", "retry_off"),
                                                ("nothing spawned", "state = 'cancelled', startedAt = createdAt, workStarted = 0", "claimed", "gathering"),
                                                ("the person stopped it", "state = 'cancelled', startedAt = createdAt, stopRequestedAt = createdAt, stopSource = 'operator'", "claimed", "stopped_by_person"),
                                                ("an agent stopped it", "state = 'cancelled', startedAt = createdAt, stopRequestedAt = createdAt, stopSource = 'control_plane'", "claimed", "retry_off")] {
                    try Store.open(p).write { tx in
                        try tx.query("UPDATE runs SET stopRequestedAt = NULL, stopSource = NULL, workStarted = NULL")
                        try tx.query("UPDATE runs SET " + sql)
                        try tx.query("UPDATE wakes SET state = ?, holdReason = NULL, run = (SELECT id FROM runs)", [.text(wake)])
                    }
                    t.expectEqual(try release(), "item_blocked:b1 held(\(held))", name)
                    t.expectEqual(try release(), "item_blocked:b1 held(\(held))", "again, the same")
                    t.expectNil(m.wakes()[0].run, "no run has it")
                }
            }
        },

        TestCase("E-Q2: a launcher that hangs holds its own run and nobody else's") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                final class Hung: UnitLauncher {
                    let go = DispatchSemaphore(value: 0)
                    func launch(_ unit: TransientUnit) -> LaunchOutcome { go.wait(); return .timedOut }
                }
                let hung = Hung()
                let slow = { () -> TaskExecutor in var ex = m.executor; ex.launcher = hung; return ex }()
                let done = DispatchGroup()
                DispatchQueue.global().async(group: done) { _ = slow.start(spec(p, "slow"), origin: .person, now: t0) }
                for _ in 0..<500 where get(p, "slow#1")?.state != .launching { usleep(10_000) }
                t.expectEqual(get(p, "slow#1")?.state, .launching)
                WorkF.item(p, "b1", at: t0)
                m.look(t0 + 1); m.look(t0 + 61)
                t.expectEqual(m.launcher.units.count, 1, "the director's run starts while the other launch hangs")
                hung.go.signal(); done.wait()
                t.expectEqual(get(p, "slow#1")?.state, .launchUnsure)
            }
        },
    ])
}
