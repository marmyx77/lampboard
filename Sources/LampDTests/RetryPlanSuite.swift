import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The retries whose time came, and what stops them, over the engine.
extension RetrySuite {

    static let due = TestSuite("lampd: retries when their time comes", [

        // theirs: server/src/__tests__/heartbeat-retry-scheduling.test.ts › heartbeat bounded retry scheduling › orders due retries by due time, honors the cutoff, and caps a sweep at 50 runs
        // theirs: server/src/services/heartbeat/retries.test.ts › heartbeat retry module callbacks › does not publish effects when promotion rejects
        TestCase("E-T5: in the order of their times, fifty a look, none before its own") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                try Store.open(p).write { try RetryDesk.set($0, "machine", .configured(nil), by: "check") }
                for n in 1...60 { taskFailed(p, m, "t\(n)", at: t0 + Double(n) / 100, failure: WorkF.busy) }
                t.expectEqual(m.states().filter { $0 == "scheduled" }.count, 60)
                // All sixty are due by now: a look takes fifty of them.
                m.executor.dispatchDue(now: t0 + 40, enabled: [])
                t.expectEqual(m.states().filter { $0 == "scheduled" }.count, 10, "the last ten wait for the next look")
                let left = m.runs().filter { $0.state == .scheduled }.compactMap(\.notBefore).min() ?? t0
                let gone = m.runs().filter { $0.lane != nil && $0.state != .scheduled }.compactMap(\.notBefore).max() ?? t0
                t.expect(gone <= left, "the earliest first")
                m.executor.dispatchDue(now: t0 + 40.1, enabled: [])
                t.expectEqual(m.states().filter { $0 == "scheduled" }.count, 0)
            }
        },

        TestCase("E-T5: what it was for closed while it counted down: cancelled with its code, and never launched; a role that is over too") { t in
            WorkF.with(t) { p in
                let m = woken(p)
                _ = m.run(t0 + 70, failure: WorkF.busy)
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 80, .withdrawn(item: "b1", by: "qa"))])
                m.look(t0 + 101); m.look(t0 + 200)
                t.expectEqual(m.runs().last?.errorCode, RetryGate.Code.terminal.rawValue); t.expectEqual(m.launcher.units.count, 1)
                t.expect(!m.said().contains { $0.hasSuffix("queued") }, "\(m.said())")
            }
            WorkF.with(t) { p in
                let m = woken(p)
                _ = m.run(t0 + 70, failure: WorkF.busy)
                try Store.open(p).write { try $0.save(Engine.Role(project: "shop", role: "ceo", state: .terminated, at: t0)) }
                m.look(t0 + 101)
                t.expectEqual(m.runs().last?.errorCode, RetryGate.Code.notInvokable.rawValue); t.expectEqual(m.launcher.units.count, 1)
            }
        },

        // theirs: server/src/services/heartbeat/retries.test.ts › heartbeat retry module database wiring › reuses one successor across concurrent factories and keeps writes committed before callbacks
        TestCase("E-T4: a run that has somebody behind it already gets no second successor") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                _ = m.executor.start(RunSuite.spec(p), origin: .person, now: t0)
                // Somebody else's, behind it, written first.
                try Store.open(p).write { try $0.insert(Engine.Run(execution: "t1", n: 7, state: .scheduled, lane: .monitor, notBefore: t0 + 500, predecessor: "t1#1", unit: "u", account: "a", at: t0)) }
                _ = m.run(t0 + 5, failure: WorkF.busy)
                let behind = m.runs().filter { $0.predecessor == "t1#1" && $0.state != .cancelled }
                t.expectEqual(behind.map(\.n), [7])
            }
        },

        TestCase("E-T6: five steps, two at a time: three runs and done; a fourth limit in a row is the person's") { t in
            let limit = #"{"category":"maxTurns","detail":"the run reached its turn limit","resetsAt":null}"#
            WorkF.with(t) { p in
                let m = machine(p)
                taskFailed(p, m, failure: limit)
                t.expectEqual(m.runs().last?.notBefore, t0 + 6); t.expectEqual(m.runs().last?.lane, .maxTurns)
                m.executor.dispatchDue(now: t0 + 6, enabled: []); _ = m.run(t0 + 7, failure: limit)
                m.executor.dispatchDue(now: t0 + 8, enabled: []); _ = m.run(t0 + 9)
                t.expectEqual(m.states(), ["failed", "failed", "succeeded"]); t.expectEqual(problems(m).count, 0)
            }
            WorkF.with(t) { p in
                let m = machine(p)
                taskFailed(p, m, failure: limit)
                for s in [6.0, 20] { m.executor.dispatchDue(now: t0 + s, enabled: []); _ = m.run(t0 + s + 1, failure: limit) }
                for s in [30.0, 300, 4000] { m.executor.dispatchDue(now: t0 + s, enabled: []) }
                t.expectEqual(m.launcher.units.count, 3); t.expectEqual(problems(m).count, 1)
            }
        },

        TestCase("E-R8: a boot that finds fifteen dead runs starts ten in the first minute, and the rest after") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                for n in 1...15 {
                    _ = m.executor.start(RunSuite.spec(p, "t\(n)"), origin: .person, now: t0 + Double(n))
                    _ = m.executor.claim(id: "t\(n)", run: 1, now: t0 + Double(n) + 0.5)
                }
                m.executor.bootId = "boot-2"
                m.executor.reap(now: t0 + 30)
                m.executor.dispatchDue(now: t0 + 31, enabled: [])
                t.expectEqual(m.launcher.units.count, 25, "ten more")
                m.executor.dispatchDue(now: t0 + 150, enabled: [])
                t.expectEqual(m.launcher.units.count, 30)
            }
        },

        TestCase("E-L4: three resumes in a row that meet the limit again are the last; nothing promises another") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                _ = m.executor.start(RunSuite.spec(p), origin: .person, now: t0)
                var now = t0 + 5
                for _ in 1...6 {
                    _ = m.run(now, failure: LimitSuite.quota(now + 100))
                    m.executor.dispatchDue(now: now + 101, enabled: [])
                    now += 110
                }
                t.expectEqual(m.launcher.units.count, 4, "the first, and three")
                t.expectEqual(kinds(p, m.runs()[3].id), ["retry.exhausted"])
                // As it was last said (it is gone by now: its reset passed and nothing waits).
                let card = m.registro().all.last { $0.item.kind == .quotaExhausted }
                t.expect(card?.item.detail?.contains("by itself") == false, card?.item.detail ?? "no card")
            }
        },

        TestCase("a clock that goes back promotes nothing early and loses nothing; across a change of hour a reset is the instant the words name") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                taskFailed(p, m, failure: WorkF.busy)
                m.executor.dispatchDue(now: t0 - 7200, enabled: []); t.expectEqual(m.launcher.units.count, 1)
                m.executor.dispatchDue(now: t0 + 35, enabled: []); t.expectEqual(m.launcher.units.count, 2)
            }
            let iso = ISO8601DateFormatter()
            let before = iso.date(from: "2026-10-25T00:30:00Z")!
            t.expectEqual(QuotaReset.parse("resets 3:30am (Europe/Paris)", now: before).map(iso.string), "2026-10-25T02:30:00Z", "the clocks go back at 01:00Z")
        },

        TestCase("E-T5, at its time: a resume of a limit more than a day after its reset is not made; nor a fourth in a row, whoever wrote it; nor a continuation of a task no longer going") { t in
            // lampd was down for a day: the reset passed long ago.
            WorkF.with(t) { p in
                let m = machine(p)
                taskFailed(p, m, failure: LimitSuite.quota(t0 + 100))
                m.executor.dispatchDue(now: t0 + 100 + 25 * 3600, enabled: [])
                t.expectEqual(m.launcher.units.count, 1); t.expectEqual(m.runs().last?.errorCode, RetryGate.Code.terminal.rawValue)
                t.expect(m.runs().last?.detail?.contains("more than a day") == true, m.runs().last?.detail ?? "")
            }
            // Three resumes behind it, written by anybody: the fourth does not go.
            WorkF.with(t) { p in
                let m = machine(p)
                _ = m.executor.start(RunSuite.spec(p), origin: .person, now: t0)
                try Store.open(p).write { tx in
                    for n in 2...5 {
                        var run = Engine.Run(execution: "t1", n: n, state: n < 5 ? .failed : .scheduled, lane: .quota, attempt: 1, notBefore: t0 + 100,
                                             predecessor: "t1#\(n - 1)", unit: "lampboard-task-t1", account: "a", at: t0 + Double(n))
                        if n < 5 { run.endedAt = t0 + Double(n) }
                        try tx.insert(run)
                    }
                    try tx.query("UPDATE runs SET state = 'failed', endedAt = ? WHERE id = 't1#1'", [.text(EngineRowCodec.stamp(t0 + 1))])
                }
                m.executor.dispatchDue(now: t0 + 101, enabled: [])
                t.expectEqual(m.runs().last?.state, .cancelled); t.expect(m.runs().last?.detail?.contains("three resumes") == true, m.runs().last?.detail ?? "")
            }
            // A turn limit's continuation, the task stopped meanwhile.
            WorkF.with(t) { p in
                let m = machine(p)
                taskFailed(p, m, failure: #"{"category":"maxTurns","detail":"the run reached its turn limit","resetsAt":null}"#)
                try Store.open(p).write { tx in
                    guard var record = try tx.record("t1") else { return }
                    record.status = .suspended
                    try tx.put(record)
                }
                m.executor.dispatchDue(now: t0 + 10, enabled: [])
                t.expectEqual(m.launcher.units.count, 1); t.expectEqual(m.runs().last?.errorCode, RetryGate.Code.notInProgress.rawValue)
            }
        },

        // theirs: server/src/services/heartbeat/retries.test.ts › heartbeat retry module database wiring › re-checks the task's hourly cap under the task lock when the sweep records an attempt while the retry is being prepared
        TestCase("E-T9 at the launch: a repair nothing scheduled (recovery's) is counted there, the seventh in an hour waits") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                // Nothing of the earlier runs is alive: only the hour can hold it.
                m.control.other = .inactive
                _ = m.executor.start(RunSuite.spec(p), origin: .auto, now: t0)
                try Store.open(p).write { tx in
                    try tx.query("UPDATE runs SET state = 'failed', endedAt = ?, startedAt = ? WHERE id = 't1#1'", [.text(EngineRowCodec.stamp(t0 + 1)), .text(EngineRowCodec.stamp(t0))])
                    for n in 2...8 {
                        var run = Engine.Run(execution: "t1", n: n, state: n < 8 ? .failed : .queued, unit: "lampboard-task-t1", account: "a", at: t0 + Double(n) * 60)
                        run.queuedAt = run.createdAt
                        if n < 8 { run.endedAt = t0 + Double(n) * 60 + 5; run.startedAt = t0 + Double(n) * 60 }
                        try tx.insert(run)
                        if n < 8 { try tx.note(run: run.id, kind: RetryDesk.repairKind, sourceEvent: RetryDesk.repairKind, by: "check") }
                    }
                    let wake = WakeDesk.make(.init(project: "t1", role: "task:t1"), .continuationNeeded, source: .automation, by: .lampd, "recovery", at: t0 + 480)
                    try tx.insert(wake)
                    try WakeDesk.attach(tx, wake, to: "t1#8")
                }
                m.executor.dispatchDue(now: t0 + 500, enabled: [])
                t.expectEqual(m.launcher.units.count, 1, "held: six repairs in the hour")
                t.expectEqual(m.runs().last?.state, .queued, "waiting, not given up")
                m.executor.dispatchDue(now: t0 + 120 + 3600 + 1, enabled: [])
                t.expectEqual(m.launcher.units.count, 2, "when the oldest leaves the hour")
            }
        },

        TestCase("E-B1 at the launch: queued under its window, and the window spent before it launches: not launched, and said") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                try RegistroSwitches(paths: p).setStopped(true)
                _ = m.executor.start(RunSuite.spec(p), origin: .person, now: t0)
                t.expectEqual(m.runs().last?.state, .queued)
                m.executor.windows = { _ in .read(session: .init(percent: 93, resetsAt: t0 + 3600), week: nil) }
                try RegistroSwitches(paths: p).setStopped(false)
                m.executor.dispatchDue(now: t0 + 10, enabled: [])
                t.expectEqual(m.launcher.units.count, 0)
                t.expectEqual(m.runs().last?.errorCode, "cap")
                t.expect(m.registro().all.contains { $0.isOpen && $0.item.kind == .quotaExhausted }, "one card says why")
            }
        },

        TestCase("E-T9: a role's recovery runs carry their item on their wake, not on their execution: counted with the role's, and the seventh in an hour waits") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = machine(p)
                m.control.other = .inactive
                func run(_ n: Int, item: String, state: RunState) throws {
                    let id = "r\(n)"
                    try Store.open(p).write { tx in
                        try tx.put(TaskRecord(id: id, spec: RunSuite.spec(p, id), origin: .auto, team: .init(project: "shop", role: "ceo"), status: .ready, at: t0))
                        var row = Engine.Run(execution: id, n: 1, project: "shop", role: "ceo", state: state, unit: "lampboard-task-\(id)", account: "a", at: t0 + Double(n) * 60)
                        row.queuedAt = row.createdAt
                        if state != .queued { row.startedAt = row.createdAt; row.endedAt = row.createdAt + 5 }
                        try tx.insert(row)
                        let wake = WakeDesk.make(.init(project: "shop", role: "ceo"), .continuationNeeded, source: .automation, item: item, by: .lampd, "recovery", at: row.createdAt)
                        try tx.insert(wake)
                        try WakeDesk.attach(tx, wake, to: row.id)
                    }
                }
                for n in 1...5 { try run(n, item: "i1", state: .failed) }
                try run(6, item: "i1", state: .queued)
                // E-R6: past the fifth's 15 minutes of spacing, so that only the hour's cap is asked.
                m.executor.dispatchDue(now: t0 + 1300, enabled: ["shop"])
                t.expectEqual(m.launcher.units.count, 1, "the sixth goes")
                try Store.open(p).write { try $0.query("UPDATE runs SET state = 'failed', startedAt = ?, endedAt = ? WHERE id = 'r6#1'", [.text(EngineRowCodec.stamp(t0 + 1300)), .text(EngineRowCodec.stamp(t0 + 1301))]) }
                try run(7, item: "i1", state: .queued)
                m.executor.dispatchDue(now: t0 + 2300, enabled: ["shop"])
                t.expectEqual(m.launcher.units.count, 1, "the seventh in an hour waits, though no execution names i1")
                t.expectEqual(m.runs().first { $0.execution == "r7" }?.state, .queued)
            }
        },
    ])
}
