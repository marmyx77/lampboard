import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// What the sixth verifier planted and nothing caught: a case each, over the engine.
extension RetrySuite {

    static let verified = TestSuite("lampd: retries, what the sixth verifier found", [

        TestCase("E-T3: a busy provider that names when to come back is not asked sooner than that, nor sooner than its thirty seconds") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                let later = ISO8601DateFormatter().string(from: t0 + 500)
                taskFailed(p, m, failure: #"{"category":"transient","detail":"529 overloaded","resetsAt":"\#(later)"}"#)
                t.expectEqual(m.runs().last?.notBefore, t0 + 500)
                m.executor.dispatchDue(now: t0 + 499, enabled: []); t.expectEqual(m.launcher.units.count, 1)
                m.executor.dispatchDue(now: t0 + 500, enabled: []); t.expectEqual(m.launcher.units.count, 2)
            }
        },

        TestCase("E-T11: a machine that restarts under a run: continued at once, six times, then not; a death more than an hour after the window's first begins a new one") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                m.control.other = .inactive
                _ = m.executor.start(RunSuite.spec(p), origin: .person, now: t0)
                var boot = 1
                func die(_ at: Date) {
                    guard let run = m.runs().last else { return }
                    if run.state == .scheduled || run.state == .queued { m.executor.dispatchDue(now: at, enabled: []) }
                    guard let live = m.runs().last, live.state == .launched else { return }
                    _ = m.executor.claim(id: "t1", run: live.n, now: at + 1)
                    boot += 1
                    m.executor.bootId = "boot-\(boot)"
                    m.executor.reap(now: at + 2)
                }
                for k in 0..<8 { die(t0 + Double(k) * 300) }
                t.expectEqual(m.runs().filter { $0.lane == .restart }.count, 6, "\(m.runs().map { "\($0.lane?.rawValue ?? "-") \($0.state.rawValue)" })")
                t.expect(m.runs().last?.state.isEnded == true, "the seventh is not continued")
                // The person goes on with it, and the machine restarts more than an hour after the window's first.
                _ = m.executor.resume(id: "t1", now: t0 + 2 * 3600)
                die(t0 + 2 * 3600 + 10)
                t.expectEqual(m.runs().last?.lane, .restart, "a new window: continued again")
            }
        },

        TestCase("E-T15: a run asked again that has newer work behind it is refused, with the newer named") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                taskFailed(p, m)
                guard case .started = m.executor.retry(.init(execution: "t1", observed: "t1#1", key: "a"), now: t0 + 10) else { return t.fail("not started") }
                _ = m.run(t0 + 11, failure: WorkF.busy)
                t.expectEqual(m.executor.retry(.init(execution: "t1", observed: "t1#1", key: "z"), now: t0 + 12), .already(run: "t1#2"), "the same run seen: the same answer")
                guard case .started = m.executor.retry(.init(execution: "t1", observed: "t1#2", key: "b"), now: t0 + 13) else { return t.fail("second not started") }
                _ = m.run(t0 + 14, failure: WorkF.busy)
                try Store.open(p).write { try $0.query("DELETE FROM retryReceipts WHERE observed = 't1#1'") }
                t.expectEqual(m.executor.retry(.init(execution: "t1", observed: "t1#1", key: "c"), now: t0 + 15), .refused(RetryAsk.Refusal.newerWork("t1#3").words))
            }
        },

        TestCase("E-X6: a Stop asked again goes to the run's own unit, never to a unit that is another run's now") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                _ = m.executor.start(RunSuite.spec(p), origin: .person, now: t0)
                m.executor.invocation = "inv-1"
                _ = m.executor.claim(id: "t1", run: 1, now: t0 + 1)
                _ = try m.executor.ledger.transact(now: t0 + 2) { try TaskExecutor.askStop($0, "t1", RunSuite.stop()) }
                m.control.states["lampboard-task-t1"] = .active(invocation: "inv-2")
                m.executor.dispatchDue(now: t0 + 200, enabled: [])
                t.expectEqual(m.control.stops, [], "another run's unit is not stopped")
                m.control.states["lampboard-task-t1"] = .active(invocation: "inv-1")
                m.executor.dispatchDue(now: t0 + 210, enabled: [])
                t.expectEqual(m.control.stops, ["lampboard-task-t1"])
            }
        },

        TestCase("E-Q3: with nothing said, twenty at once on a machine, and the twenty-first waits") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                for n in 1...25 { _ = m.executor.start(RunSuite.spec(p, "t\(n)"), origin: .person, now: t0 + Double(n)) }
                t.expectEqual(m.launcher.units.count, 20); t.expectEqual(m.states().filter { $0 == "queued" }.count, 5)
            }
        },

        TestCase("E-R6, R8 at the launch: ten repairs a minute for the machine, and the eleventh waits for the minute") { t in
            WorkF.with(t) { p in
                let m = machine(p)
                for n in 1...12 {
                    _ = m.executor.start(RunSuite.spec(p, "t\(n)"), origin: .person, now: t0)
                    _ = m.executor.claim(id: "t\(n)", run: 1, now: t0 + 1)
                }
                m.executor.bootId = "boot-2"
                m.executor.reap(now: t0 + 5)
                m.executor.dispatchDue(now: t0 + 10, enabled: [])
                t.expectEqual(m.launcher.units.count, 22, "twelve first starts and ten repairs")
                m.executor.dispatchDue(now: t0 + 71, enabled: [])
                t.expectEqual(m.launcher.units.count, 24)
            }
        },

        TestCase("E-T9: what lampd's own cards wake (part B, D329) is a repair: the seventh in an hour waits") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = machine(p)
                m.control.other = .inactive
                for n in 1...7 {
                    let id = "c\(n)"
                    try Store.open(p).write { tx in
                        try tx.put(TaskRecord(id: id, spec: RunSuite.spec(p, id), origin: .auto, team: .init(project: "shop", role: "ceo"), status: .ready, at: t0))
                        var row = Engine.Run(execution: id, n: 1, project: "shop", role: "ceo", state: n < 7 ? .failed : .queued, unit: "lampboard-task-\(id)", account: "a", at: t0 + Double(n) * 60)
                        row.queuedAt = row.createdAt
                        if n < 7 { row.startedAt = row.createdAt; row.endedAt = row.createdAt + 5 }
                        try tx.insert(row)
                        let wake = WakeDesk.make(.init(project: "shop", role: "ceo"), .problemBroken, source: .automation, item: "f1", by: .lampd, RetryDesk.cardActor, at: row.createdAt)
                        try tx.insert(wake)
                        try WakeDesk.attach(tx, wake, to: row.id)
                    }
                }
                m.executor.dispatchDue(now: t0 + 500, enabled: ["shop"])
                t.expectEqual(m.launcher.units.count, 0, "six runs a card woke in the hour: the seventh waits")
            }
        },
    ])
}
