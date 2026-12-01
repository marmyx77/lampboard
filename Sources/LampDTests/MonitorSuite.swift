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
        TestCase("E-M4: the verb itself, through lampd's own words: every form parsed, none a usage") { t in
            guard let m = RunCircuitSuite.machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            TeamSuite.write(m.paths, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", "Which?", "--id", "m1"], at: Date())
            let set = m.call(["item", "monitor", "--item", "m1", "--in", "3600", "--note", "green?", "--service", "ci", "--max", "3"])
            t.expectEqual(set.code, 0, set.out)
            t.expect(set.out.contains("m1: qa is woken about it at"), set.out)
            t.expectEqual(m.call(["item", "monitor", "--item", "m1", "--at", "2099-01-01T00:00:00Z"]).code, 2, "within a year")
            t.expectEqual(m.call(["item", "monitor", "--item", "m1", "--clear"]).code, 0)
            t.expectEqual(m.call(["item", "monitor", "--item", "m1", "--in", "nan"]).code, 2, "no crash")
        },

        TestCase("E-M4: `lampd item monitor` is a role's on its own items and the person's on any; it is kept, refused when wrong, and cleared") { t in
            // theirs: server/src/__tests__/issue-execution-policy-routes.test.ts › issue execution policy routes › rejects child monitor scheduling by a non-assignee agent even with task assignment permission
            // theirs: server/src/__tests__/issue-execution-policy-routes.test.ts › issue execution policy routes › normalizes spoofed child monitor scheduledBy to the assignee actor
            let p = RunHealSuite.home()
            let now = Date()
            TeamSuite.write(p, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", "Which?", "--id", "m1"], at: now)
            TeamSuite.write(p, ["new", "--kind", "question", "--project", "shop", "--role", "ceo", "--title", "Other?", "--id", "m2"], at: now)
            let qa = TaskRecord.TeamRef(project: "shop", role: "qa")
            func ask(_ o: [String: String], clear: Bool = false, person: Bool = false, role: TaskRecord.TeamRef? = qa) -> (text: String, code: Int32) {
                MonitorCommand.run(paths: p, option: { o[$0] }, clear: clear, person: person, role: role, now: now)
            }
            let set = ask(["item": "m1", "in": "3600", "note": "is the build green?"])
            t.expectEqual(set.code, 0, set.text)
            t.expect(set.text.contains("is woken about it at") && set.text.contains("held"), "said: when its role is woken, and that its wake is kept while nothing starts by itself")
            t.expectEqual(MonitorDesk(paths: p).of("m1")?.setBy, "shop/qa")
            t.expectEqual(MonitorDesk(paths: p).of("m1")?.note, "is the build green?")
            t.expectEqual(ask(["item": "m2", "in": "3600"]).code, 1, "another role's item")
            t.expectEqual(ask(["item": "m1", "in": "3600"], role: nil).code, 1, "nobody's run, not the person")
            t.expectEqual(ask(["item": "m2", "in": "3600"], person: true, role: nil).code, 0, "the person's on any")
            t.expectEqual(ask(["item": "m1", "in": "10"]).text, "--in is a whole number of seconds, a minute at least")
            t.expectEqual(ask(["item": "m1"]).code, 2)
            t.expectEqual(ask(["item": "nope", "in": "3600"]).code, 1)
            t.expectEqual(ask(["item": "m1"], clear: true).code, 0)
            t.expectNil(MonitorDesk(paths: p).of("m1"))
            t.expectEqual(ask(["item": "m1"], clear: true).code, 1, "none to clear")
            t.expectNil(MonitorCommand.role(paths: p, cgroup: "0::/user.slice/app.slice/tmux-spawn-1.scope"))
            // Verifier seven: the person's is the person's; numbers are whole; a minute at least.
            t.expectEqual(ask(["item": "m1", "in": "3600"], person: true, role: nil).code, 0)
            t.expectEqual(ask(["item": "m1", "in": "7200"]).code, 1, "a role does not replace the person's")
            t.expectEqual(ask(["item": "m1"], clear: true).code, 1, "nor takes it away")
            t.expectEqual(MonitorDesk(paths: p).of("m1")?.setBy, "you")
            _ = ask(["item": "m1"], clear: true, person: true, role: nil)
            for bad in ["abc", "1.5", "1e2", "-3"] { t.expectEqual(ask(["item": "m1", "in": "3600", "max": bad]).code, 2, "--max \(bad)") }
            for bad in ["nan", "inf", "59", "1.5e3", "-60", ""] { t.expectEqual(ask(["item": "m1", "in": bad]).code, 2, "--in \(bad)") }
            t.expectEqual(ask(["item": "m1", "in": "60"]).code, 0, "a minute is a minute")
            t.expect(ItemMonitor(item: "x", project: "shop", role: nil, nextAt: Date(timeIntervalSince1970: .nan), setBy: "you").problem(now: now) != nil, "a time that is no time is refused")
        },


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

        TestCase("E-M4: one road sweeps the monitors, the engine's look (TaskExecutor.watch); no verb does") { t in
            let root = (#filePath as NSString).deletingLastPathComponent + "/../"
            var sweepers: [String] = []
            for folder in ["LampDKit", "LampD"] {
                for case let file as String in FileManager.default.enumerator(atPath: root + folder) ?? .init() where file.hasSuffix(".swift") && !file.hasSuffix("MonitorDesk.swift") {
                    let text = (try? String(contentsOfFile: root + folder + "/" + file, encoding: .utf8)) ?? ""
                    if text.contains(".sweep(now") && (text.contains("MonitorDesk(") || text.contains("desk.sweep")) { sweepers.append((file as NSString).lastPathComponent) }
                }
            }
            t.expectEqual(sweepers, ["TaskExecutor+Monitors.swift"])
        },
    ])
}
