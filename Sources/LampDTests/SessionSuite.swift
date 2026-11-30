import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The session of the next run, and the clock of the engine.
enum SessionSuite {

    static let t0 = WorkF.t0

    static func scope(_ p: LampDPaths, _ scope: String) -> Engine.Session? { (try? Store.open(p).read { try $0.get(Engine.Session.self, scope) }) ?? nil }

    /// A run of `t1`, answered with `line`: the session it was given, and it starts the next.
    static func run(_ p: LampDPaths, _ m: WorkF.Machine, _ n: Int, session: String, outcome: String = "pass", failure: String = "null") -> String? {
        let process = TaskRunnerSuite.FakeProcess(lines: [ExecutorSuite.answer("t1", session: session, outcome: outcome, failure: failure)])
        m.executor.exec(id: "t1", run: n, process: process, claude: nil, home: p.home, now: { t0 + Double(n) * 100 })
        m.control.states["lampboard-task-t1"] = .inactive
        let given = process.invocations.last.flatMap { try? TaskContract.decoder.decode(TaskSpec.self, from: $0.input) }?.session
        _ = m.executor.resume(id: "t1", now: t0 + Double(n) * 100 + 50)
        return given ?? nil
    }

    static let suite = TestSuite("lampd: the next run's session, and the engine's clock", [

        TestCase("a dead session is not taken up again: cleared by the run that met it, and the next starts fresh; a failure of another kind keeps it") { t in
            WorkF.with(t) { p in
                let m = WorkF.Machine(p)
                _ = m.executor.start(RunSuite.spec(p), origin: .person, now: t0)
                t.expectNil(run(p, m, 1, session: "ses_1"))
                t.expectEqual(scope(p, "task:t1")?.session, "ses_1"); t.expectEqual(RunSuite.get(p, "t1#1")?.sessionDecision, "new")
                t.expectEqual(run(p, m, 2, session: "ses_1", outcome: "fail", failure: WorkF.busy), "ses_1")
                t.expectEqual(scope(p, "task:t1")?.session, "ses_1", "a busy provider is no reason to lose it"); t.expectEqual(RunSuite.get(p, "t1#2")?.sessionDecision, "kept")
                // The echo of the dead id comes back with the refusal: it is not adopted.
                t.expectEqual(run(p, m, 3, session: "ses_1", outcome: "fail", failure: WorkF.gone), "ses_1")
                t.expectNil(scope(p, "task:t1")?.session); t.expectEqual(RunSuite.get(p, "t1#3")?.sessionDecision, "cleared")
                t.expectEqual(scope(p, "task:t1")?.error, "No conversation found")
                t.expectNil(run(p, m, 4, session: "ses_2"), "fresh")
                t.expectEqual(RunSuite.get(p, "t1#4")?.sessionBefore, nil); t.expectEqual(scope(p, "task:t1")?.run, "t1#4")
                t.expectEqual(run(p, m, 5, session: "ses_3"), "ses_2", "and it goes on from the new one")
                t.expectEqual(scope(p, "task:t1")?.session, "ses_3"); t.expectEqual(scope(p, "task:t1")?.version, 5); t.expectNil(scope(p, "task:t1")?.error)
            }
        },

        TestCase("a role's session is its own, whatever the execution; one from before the rows is the latest a run named") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = WorkF.Machine(p)
                try TaskLedger(paths: p).write(
                    tasks: [TaskRecord(id: "old", spec: RunSuite.spec(p, "old"), origin: .auto, team: .init(project: "shop", role: "ceo"), status: .done, at: t0 - 900)],
                    runs: [TaskRunRecord(task: "old", run: 1, unit: "u", phase: .finished, at: t0 - 900, account: "a", outcome: .pass, session: "from-before")])
                try Store.open(p).read { tx in
                    t.expectEqual(try tx.lastSession(project: "shop", role: "ceo"), "from-before")
                    t.expectNil(try tx.lastSession(project: "shop", role: "qa"), "another role's is not")
                    let record = try tx.record("old")!
                    t.expectEqual(try tx.session(of: record), "from-before")
                    t.expectNil(try tx.session(of: TaskRecord(id: "t9", spec: RunSuite.spec(p, "t9"), origin: .person, status: .ready, at: t0)))
                }
                WorkF.item(p, "b1", at: t0)
                m.look(t0 + 1); m.look(t0 + 61)
                _ = m.run(t0 + 70)
                t.expectEqual(scope(p, "shop/ceo")?.session, "ses_1"); t.expectEqual(m.runs().last?.sessionBefore, "from-before")
            }
        },

        TestCase("E-E35: a run that starts without its conversation is told what is left of it, once; one that resumes it is not") { t in
            WorkF.with(t) { p in
                let m = WorkF.Machine(p)
                let old = "d1e2f3a4-1111-4aaa-8bbb-000000000001"
                let dir = p.claudeDirectory + "/projects/-work-shop"
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                let lines = [#"{"type":"user","uuid":"u1","timestamp":"2027-01-15T07:00:00Z","cwd":"/work/shop","origin":{"kind":"human"},"message":{"role":"user","content":"Review the board."}}"#,
                             #"{"type":"assistant","uuid":"a1","timestamp":"2027-01-15T07:01:00Z","cwd":"/work/shop","message":{"id":"m1","role":"assistant","stop_reason":"end_turn","usage":{"input_tokens":1},"content":[{"type":"text","text":"Reviewed: two blocked."}]}}"#]
                try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: URL(fileURLWithPath: "\(dir)/\(old).jsonl"))
                func footing(_ session: String?) throws -> WakeDesk.Footing {
                    try Store.open(p).write { tx in
                        try tx.save(Engine.Session(scope: "task:c", adapter: "claude", session: session, updatedAt: t0))
                        try tx.query("UPDATE runs SET session = ?", [.text(old)])
                    }
                    return m.executor.footing(execution: "c", run: 2, state: RegistroState(), now: t0)
                }
                let spec = TaskSpec(id: "c", adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "Go on.")
                _ = m.executor.start(spec, origin: .person, now: t0)
                let gone = try footing(nil)
                t.expect(gone.note?.contains("Reviewed: two blocked.") == true && gone.note?.contains("Review the board.") == true, gone.note ?? "no note")
                t.expectNil(gone.session); t.expectEqual(gone.leaving, old)
                let resumed = try footing(old)
                t.expectNil(resumed.note); t.expectEqual(resumed.session, old); t.expectNil(resumed.leaving)
                // Into the prompt, at the claim.
                try Store.open(p).write { try $0.save(Engine.Session(scope: "task:c", adapter: "claude", session: nil, updatedAt: t0)) }
                try Store.open(p).write { try $0.query("UPDATE runs SET state = 'failed'") }
                _ = m.executor.resume(id: "c", now: t0 + 10)
                let claimed = m.executor.claim(id: "c", run: 2, now: t0 + 11)
                let said = claimed?.1.spec.instructions ?? ""
                // E-E12 (lane work's yes): told it is new, the handoff quoted as data.
                t.expect(said.hasPrefix(TeamWaker.freshNote) && said.contains("What is left of your conversation before") && said.contains("Reviewed: two blocked.") && said.hasSuffix("Go on."), said)
                t.expectNil(claimed?.1.spec.session)
                t.expectEqual(said.components(separatedBy: "What is left of your conversation before").count, 2, "once")
                t.expectEqual(ExecutorSuite.task(p, "c")?.spec.instructions, "Go on.", "and not carried")
            }
        },

        TestCase("E-W25: the next moment is the earliest that waits, read from the store; a write is seen; past moments ask once") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = WorkF.Machine(p)
                t.expectNil(EngineClock(paths: p).next(after: .distantPast), "nothing yet, and nothing made")
                WorkF.item(p, "b1", at: t0)
                m.look(t0 + 1)
                t.expectEqual(EngineClock(paths: p).next(after: t0), t0 + 61, "the end of the gathering, by any process that asks")
                t.expectNil(EngineClock(paths: p).next(after: t0 + 61))
                try Store.open(p).write { tx in
                    let record = TaskRecord(id: "s", spec: RunSuite.spec(p, "s"), origin: .person, status: .ready, at: t0)
                    try tx.put(record)
                    var run = Engine.Run(execution: "s", n: 1, state: .scheduled, lane: .transient, notBefore: t0 + 30, unit: "u", account: "a", at: t0)
                    run.queuedAt = t0
                    try tx.insert(run)
                }
                t.expectEqual(EngineClock(paths: p).next(after: t0), t0 + 61, "retries off: a scheduled run is nobody's deadline")
                WorkF.switchOn(p)
                let on: Date? = try Store.open(p).read { try EngineClock.next($0, after: t0, built: Set(RetrySwitch.Brake.allCases)) }
                t.expectEqual(on, t0 + 30)
                // Looked at: not again for what it saw, not too soon for what it did not.
                var clock = EngineClock(paths: p)
                t.expect(clock.isDue(now: t0 + 2), "the first look")
                t.expect(!clock.isDue(now: t0 + 8), "nothing written, nothing due")
                t.expect(clock.isDue(now: t0 + 61), "its moment")
                t.expect(!clock.isDue(now: t0 + 67), "once")
                WorkF.item(p, "b2", at: t0 + 68)
                t.expect(!clock.isDue(now: t0 + 65.9), "two looks are five seconds apart")
                t.expect(clock.isDue(now: t0 + 68), "somebody wrote")
                try RegistroSwitches(paths: p).setStopped(true)
                t.expect(clock.isDue(now: t0 + 75), "STOP is a write too")
            }
        },

        TestCase("E-W25: a look between two rounds starts what is due, and does nothing with the executor off") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = WorkF.Machine(p)
                WorkF.item(p, "b1", at: t0)
                EngineClock.tick(p, now: t0 + 1, waker: m.waker)
                EngineClock.tick(p, now: t0 + 61, waker: m.waker)
                t.expectEqual(m.launcher.units.count, 1)
                ExecutorSuite.config(p, #"{"executor":false,"registro":true,"teams":["shop"]}"#)
                _ = m.run(t0 + 70)
                WorkF.item(p, "b2", at: t0 + 300)
                EngineClock.tick(p, now: t0 + 301, waker: m.waker); EngineClock.tick(p, now: t0 + 400, waker: m.waker)
                t.expectEqual(m.launcher.units.count, 1)
            }
        },
    ])
}
