import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// The monitors' rows and sweep (E-M4): Paperclip's scenarios,
/// server/src/services/heartbeat/scheduling.test.ts and
/// server/src/__tests__/issue-monitor-scheduler.test.ts at dadbc495, on the store.
enum MonitorSuite {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static func monitor(_ item: String, at: Date = now - 60, _ change: (inout ItemMonitor) -> Void = { _ in }) -> ItemMonitor {
        var m = ItemMonitor(item: item, project: "shop", role: "qa", nextAt: at, setBy: "qa")
        change(&m)
        return m
    }

    /// Set as it was before it was due.
    static func put(_ desk: MonitorDesk, _ m: ItemMonitor) { _ = try? desk.set(m, now: m.nextAt - 3600) }

    static let suite = TestSuite("lampd: an item's monitor", [

        TestCase("E-M4: a due one is told once and is gone; what is not due stays; another sweep tells nobody") { t in
            // theirs: server/src/__tests__/issue-monitor-scheduler.test.ts › issue monitor scheduler › triggers due issue monitors once and clears the one-shot schedule
            let desk = MonitorDesk(paths: RunHealSuite.home())
            put(desk, monitor("a"))
            put(desk, monitor("b", at: now + 60))
            var told: [String] = []
            let pass = try? desk.sweep(now: now) { m, due in told.append("\(m.item) \(due)"); return .told }
            t.expectEqual(told, ["a check"])
            t.expectEqual(pass?.told, ["a"])
            t.expectEqual(desk.all().map(\.item), ["b"])
            t.expectEqual((try? desk.sweep(now: now) { _, _ in .told })?.told, [])
            t.expectEqual(desk.nextAt { _ in nil }, now + 60)
            t.expectEqual(try? desk.clear("b"), true)
            t.expectEqual(try? desk.clear("b"), false)
            t.expectNil(desk.nextAt { _ in nil })
            t.expectEqual(try? desk.set(monitor("c", at: now), now: now), "a check is at least a minute from now")
            t.expectNil(desk.of("c"), "what is wrong is not kept")
        },

        TestCase("E-M4: many sweeps at once take one up each; one that died with it gives it back after five minutes") { t in
            // theirs: server/src/services/heartbeat/scheduling.test.ts › heartbeat scheduling database boundary › shares database monitor claims across scheduler instances
            let p = RunHealSuite.home()
            let desk = MonitorDesk(paths: p)
            for i in 0..<6 { put(desk, monitor("m\(i)")) }
            let told = RunGrantedSuite.Collected()
            DispatchQueue.concurrentPerform(iterations: 6) { _ in
                _ = try? MonitorDesk(paths: p).sweep(now: now) { m, _ in told.add(m.item); usleep(80_000); return .told }
            }
            t.expectEqual(told.all.sorted(), (0..<6).map { "m\($0)" }, "each once")
            // theirs: server/src/services/heartbeat/scheduling.test.ts › heartbeat scheduling database boundary › issue monitor deadline lifecycle › reconstructs a claim deadline and respects its strict five-minute fence
            put(desk, monitor("dead") { $0.claimedAt = now - 300 })
            t.expectEqual((try? desk.sweep(now: now) { _, _ in .told })?.told, [], "its claimer may be there")
            t.expectEqual(desk.nextAt { _ in nil }, now)
            t.expectEqual((try? desk.sweep(now: now + 1) { _, _ in .told })?.told, ["dead"])
        },

        TestCase("E-M4: one set again while the old was looked at stays; one put off stays and waits; fifty put off hide no other; one that never can goes") { t in
            let desk = MonitorDesk(paths: RunHealSuite.home())
            // theirs: server/src/services/heartbeat/scheduling.test.ts › heartbeat scheduling database boundary › preserves a replacement schedule written during wake admission
            put(desk, monitor("a"))
            _ = try? desk.sweep(now: now) { m, _ in _ = try? desk.set(monitor("a", at: now + 3600) { $0.note = "new" }, now: now); return .told }
            t.expectEqual(desk.of("a")?.note, "new")
            _ = try? desk.clear("a")
            // theirs: server/src/services/heartbeat/scheduling.test.ts › heartbeat scheduling database boundary › retains a deferred monitor, backs off its retry, and releases its claim for a later tick
            put(desk, monitor("b"))
            t.expectEqual((try? desk.sweep(now: now) { _, _ in .later("busy", nil) })?.later, ["b"])
            t.expectEqual(desk.of("b")?.deferral?.retryAt, now + 30)
            t.expectNil(desk.of("b")?.claimedAt, "nobody's again")
            t.expectEqual((try? desk.sweep(now: now + 29) { _, _ in .told })?.told, [])
            t.expectEqual((try? desk.sweep(now: now + 30) { _, _ in .later("busy", nil) })?.later, ["b"])
            t.expectEqual(desk.of("b")?.deferral?.count, 2)
            t.expectEqual(desk.of("b")?.deferral?.retryAt, now + 90)
            _ = try? desk.clear("b")
            // theirs: server/src/services/heartbeat/scheduling.test.ts › heartbeat scheduling database boundary › lets a ready tied monitor pass fifty deferred monitors on the next sweep without bumping updatedAt
            for i in 0..<50 { put(desk, monitor(String(format: "a%02d", i))) }
            for _ in 0..<3 { _ = try? desk.sweep(now: now) { _, _ in .later("busy", nil) } }
            put(desk, monitor("z"))
            t.expectEqual((try? desk.sweep(now: now + 1) { _, _ in .told })?.told, ["z"], "the next sweep reaches it")
            // theirs: server/src/__tests__/issue-monitor-scheduler.test.ts › issue monitor scheduler › clears due monitors that cannot be dispatched and records a skip
            put(desk, monitor("gone", at: now - 90))
            t.expectEqual((try? desk.sweep(now: now + 1) { m, _ in m.item == "gone" ? .never("its item is over") : .later("busy", nil) })?.dropped, ["gone"])
            t.expectNil(desk.of("gone"))
        },

        TestCase("E-M4, E-M5: under STOP it is parked, one fire when it goes; its checks or its time over, said once and gone") { t in
            // theirs: server/src/__tests__/issue-monitor-deferral-parking.test.ts › issue monitor deferral parking › parks a monitor deferred by $cause without bumping updatedAt or spamming activity_log, and fires once reconciliation clears
            let desk = MonitorDesk(paths: RunHealSuite.home())
            put(desk, monitor("a"))
            let stop = MonitorHold(id: "stop", since: now - 100.4)
            t.expectEqual((try? desk.sweep(now: now, hold: { _ in stop }) { _, _ in .later("STOP", stop) })?.later, ["a"])
            var asked = 0
            for i in 1...20 { _ = try? desk.sweep(now: now + Double(i) * 600, hold: { _ in stop }) { _, _ in asked += 1; return .later("STOP", stop) } }
            t.expectEqual(asked, 0, "parked: nobody is asked")
            t.expectNil(desk.nextAt { _ in stop }, "and nothing is to come")
            t.expectEqual((try? desk.sweep(now: now + 99_000) { _, _ in .told })?.told, ["a"], "one fire when it goes")
            // theirs: server/src/__tests__/issue-monitor-scheduler.test.ts › issue monitor scheduler › clears exhausted monitors and queues bounded owner recovery instead of another due check
            put(desk, monitor("max") { $0.maxAttempts = 1; $0.attempts = 1 })
            // theirs: server/src/__tests__/issue-monitor-scheduler.test.ts › issue monitor scheduler › clears timed-out monitors and creates a visible recovery issue when requested
            put(desk, monitor("time") { $0.timeoutAt = now - 1; $0.atTheEnd = .raiseProblem })
            var over: [String] = []
            let pass = try? desk.sweep(now: now) { m, due in over.append("\(m.item) \(m.atTheEnd.rawValue) \(due)"); return .told }
            t.expectEqual(over.sorted(), [#"max wake_owner over(reason: "its 1 checks are done")"#, #"time raise_problem over(reason: "its time is over")"#])
            t.expectEqual(pass?.over.sorted(), ["max", "time"])
            t.expectEqual(desk.all().count, 0)
        },

        TestCase("E-M4: nothing fires by itself: no round, no verb and no timer sweeps the monitors") { t in
            let root = (#filePath as NSString).deletingLastPathComponent + "/../"
            for folder in ["LampDKit", "LampD"] {
                for case let file as String in FileManager.default.enumerator(atPath: root + folder) ?? .init() where file.hasSuffix(".swift") && !file.hasSuffix("MonitorDesk.swift") {
                    let text = (try? String(contentsOfFile: root + folder + "/" + file, encoding: .utf8)) ?? ""
                    t.expect(!text.contains("MonitorDesk("), "\(file) calls it: its brakes first (T9, R19, Q3, B1)")
                }
            }
        },
    ])
}
