import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The retries whose time came, and what stops them, over the engine.
extension RetrySuite {

    static let due = TestSuite("lampd: retries when their time comes", [

        // theirs: server/src/__tests__/heartbeat-retry-scheduling.test.ts › heartbeat bounded retry scheduling › orders due retries by due time, honors the cutoff, and caps a sweep at 50 runs
        TestCase("E-T5: in the order of their times, fifty a look, none before its own") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                try Store.open(p).write { try RetryDesk.set($0, "machine", .configured(nil), by: "check") }
                for n in 1...60 { taskFailed(p, m, "t\(n)", at: t0 + Double(n) / 100, failure: WorkF.busy) }
                t.expectEqual(m.states().filter { $0 == "scheduled" }.count, 60)
                m.executor.dispatchDue(now: t0 + 35.5, enabled: [])
                t.expectEqual(m.states().filter { $0 == "scheduled" }.count, 10, "the last fifty wait for the next look")
                let left = m.runs().filter { $0.state == .scheduled }.compactMap(\.notBefore).min() ?? t0
                let gone = m.runs().filter { $0.lane != nil && $0.state != .scheduled }.compactMap(\.notBefore).max() ?? t0
                t.expect(gone <= left, "the earliest first")
                m.executor.dispatchDue(now: t0 + 35.6, enabled: [])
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
                let card = m.registro().all.last { $0.isOpen && $0.item.kind == .quotaExhausted }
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
    ])
}
