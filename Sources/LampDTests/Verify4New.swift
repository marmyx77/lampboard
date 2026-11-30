import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

enum Verify4New {
    typealias Bench = BudgetBookSuite.Bench
    static let t0 = BudgetBookSuite.t0, role = BudgetBookSuite.role, ceo = BudgetBookSuite.ceo
    static func with(_ t: Assertions, _ body: (Bench) throws -> Void) { BudgetBookSuite.with(t, body) }
    static func rows(_ b: Bench) throws -> [String] { try b.see { try $0.stops() }.map { "\($0.execution) \($0.state) \($0.claim) \($0.attempts) \($0.outcome ?? "-")" } }

    /// Stopped at its cap over the project, raised: a pending claim.
    static func stopped(_ b: Bench, _ ids: [String], cap: Int = 100, to: Int = 500, roleName: String? = "ceo") throws {
        try b.cap(.project("shop"), cap)
        for id in ids { try b.run(id, role: roleName) }
        try b.charge("x", cap)
        for id in ids { try b.write { try $0.told(id + "#1") }; try b.end(id, .cancelled, by: "budget"); try b.suspend(id) }
        _ = b.round()
        guard let hard = try b.open(.hard).first else { return }
        try b.write { try $0.raise(hard, to: to, by: "person") }
    }

    /// A dispatcher that dies between its row and the unit.
    final class Dying: UnitLauncher {
        var n = 0
        struct Dead: Error {}
        let body: () -> Void
        init(_ body: @escaping () -> Void) { self.body = body }
        func launch(_ unit: TransientUnit) -> LaunchOutcome { n += 1; body(); return .launched }
    }

    static func die(_ b: Bench, _ id: String) throws {
        // what launch writes before the unit, by hand: the row, and the claim taken
        try b.store.write { tx in
            let book = BudgetBook(tx)
            for row in try book.pendingClaims() where row.execution == id { _ = try book.take(row, holds: { _, _ in [] }) }
            guard let x = try tx.get(Engine.Execution.self, id), var record = TaskRecord(x) else { return }
            let last = try tx.query("SELECT max(n) AS n FROM runs WHERE execution = ?", [.text(id)]).first?["n"]?.int ?? 0
            record.status = .ready; record.reason = nil; record.at = tx.at
            try tx.write(record)
            try tx.write(TaskRunRecord(task: id, run: last + 1, unit: "u\(last + 1)", phase: .launching, at: tx.at, account: "claude:default"), by: "exec")
        }
    }

    static func last(_ b: Bench, _ id: String) throws -> String { try b.see { try $0.tx.query("SELECT n, state FROM runs WHERE execution = ? ORDER BY n DESC LIMIT 1", [.text(id)]).first.map { "\($0["n"]?.int ?? 0) \($0["state"]?.text ?? "")" } ?? "-" } }

    static let suite = TestSuite("VERIFY4 new", [
        TestCase("N1 a dispatcher dead before its unit: waits, then once; and no later") { t in
            with(t) { b in
                try stopped(b, ["r"])
                try die(b, "r")
                let l = ExecutorSuite.FakeLauncher(paths: b.p), e = b.executor(l)
                var log: [String] = []
                for k in 0..<12 { b.clock.tick(30); e.reap(now: b.clock.now); let r = b.round(e).resumed; log.append("\(30 * (k + 1))s \(r) \(try last(b, "r")) | \(try rows(b).joined(separator: ","))") }
                print("N1\n  " + log.joined(separator: "\n  "))
                t.expectEqual(l.units.count, 1, "once")
                t.expectEqual(try last(b, "r").hasPrefix("3"), true)
            }
        },
        TestCase("N2 it dies every time: three starts in all, then never") { t in
            with(t) { b in
                try stopped(b, ["r"])
                let l = ExecutorSuite.FakeLauncher(paths: b.p), e = b.executor(l)
                var deaths = 0
                for _ in 0..<40 {
                    b.clock.tick(40); e.reap(now: b.clock.now); _ = b.round(nil)
                    // the next dispatcher takes it when it may, and dies
                    let may = try b.write { book in try book.pendingClaims().contains { try BudgetStop.next(book.facts($0, holds: { _, _ in [] })) == .resume } }
                    if may, try !last(b, "r").hasSuffix("launching") { deaths += 1; try die(b, "r") } else { _ = try b.write { book in for r in try book.pendingClaims() { _ = try book.take(r, holds: { _, _ in [] }) } } }
                }
                print("N2 deaths", deaths, try last(b, "r"), try rows(b), try b.see { try $0.tx.get(Engine.Execution.self, "r")?.status ?? "-" }, try b.items().filter(\.isOpen).map { $0.item.title })
                t.expectEqual(deaths, 3)
                t.expectEqual(l.units.count, 0)
            }
        },
        TestCase("N3 the hold of a start that never ran is given back") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100, .tokens, .lifetime, zone: "UTC", .init(reservation: 60))
                let l = ExecutorSuite.FakeLauncher(paths: b.p), e = b.executor(l)
                _ = e.start(TaskSpec(id: "t1", adapter: .claude, folder: b.p.home, instructions: "x"), origin: .person, team: .init(project: "shop", role: "ceo"), now: b.clock.now)
                // the dispatcher died: the row goes back to launching and nobody moves it
                try b.store.write { tx in if var r = try tx.get(Engine.Run.self, "t1#1") { r.state = .launching; r.launchedAt = nil; try tx.save(r) } }
                e.reap(now: b.clock.now + 400)
                _ = try RunCosts(paths: b.p).settleAll()
                let o = try b.see { x in try x.policies().map { "held \(try x.observe($0).held)" } }
                let say = e.start(TaskSpec(id: "t2", adapter: .claude, folder: b.p.home, instructions: "x"), origin: .person, team: .init(project: "shop", role: "ceo"), now: b.clock.now + 500)
                print("N3", try last(b, "t1"), o, say)
                t.expectEqual(o, ["held 0"], "a lost start that ran nothing holds its 60 for ever")
            }
        },
        TestCase("N3b a raise, a dispatcher dead before its unit, a hold for each start: it goes on") { t in
            with(t) { b in
                let now = Date(); b.clock.now = now
                try b.cap(.project("shop"), 100, .tokens, .lifetime, zone: "UTC", .init(reservation: 300))
                try b.run("r"); try b.charge("x", 100)
                try b.write { try $0.told("r#1") }; try b.end("r", .cancelled, by: "budget"); try b.suspend("r")
                _ = b.round()
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 600, by: "person") }
                // a dispatcher that dies: admitted, its row launching, its hold made, no unit
                let l0 = ExecutorSuite.FakeLauncher(paths: b.p)
                _ = b.round(b.executor(l0))
                try b.store.write { tx in if var r = try tx.get(Engine.Run.self, "r#2") { r.state = .launching; r.launchedAt = nil; r.startedAt = nil; try tx.save(r) }
                    try tx.query("UPDATE budgetStops SET claim = 'pending', claimedAt = ?, outcome = NULL", [.text(EngineRowCodec.stamp(tx.at))])
                    if var x = try tx.get(Engine.Execution.self, "r") { x.status = "ready"; x.reason = nil; try tx.save(x) } }
                let l = ExecutorSuite.FakeLauncher(paths: b.p), e = b.executor(l)
                var log: [String] = []
                for k in 0..<20 { b.clock.tick(120); e.reap(now: b.clock.now); _ = try RunCosts(paths: b.p).settleAll(); let r = b.round(e).resumed; if k < 4 || k == 19 { log.append("\(r) \(try last(b, "r")) \(try rows(b))") } }
                print("N3b\n  " + log.joined(separator: "\n  "))
                t.expectEqual(l.units.count, 1, "it waits for ever on the hold of its own lost start")
            }
        },
        TestCase("N4 a hundred claims that wait, and one that may go") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100)
                for k in 0..<100 { try b.run(String(format: "a%03d", k), role: "cto") }
                try b.run("z", role: "cfo")
                try b.charge("x", 100)
                let ids = (0..<100).map { String(format: "a%03d", $0) } + ["z"]
                for id in ids { try b.write { try $0.told(id + "#1") }; try b.end(id, .cancelled, by: "budget"); try b.suspend(id) }
                _ = b.round()
                var cto = Engine.Role(project: "shop", role: "cto", state: .paused, at: b.clock.now); cto.holds = [.manual]
                try b.store.write { try $0.insert(cto) }
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                let l = ExecutorSuite.FakeLauncher(paths: b.p)
                var got: [String] = []
                for _ in 0..<4 { b.clock.tick(120); got += b.round(b.executor(l)).resumed }
                print("N4", got)
                t.expectEqual(got, ["z"], "a paused role's hundred keep another role's one waiting for ever")
            }
        },
        TestCase("N5 a cap stopped by usage with no price, then let: what it stopped goes on") { t in
            with(t) { b in
                try b.cap(.project("shop"), 5_000_000, .owed)
                try b.run("r")
                try b.charge("x", 10, micro: nil)
                try b.write { try $0.told("r#1") }; try b.end("r", .cancelled, by: "budget"); try b.suspend("r")
                _ = b.round()
                print("N5", try rows(b), try b.open(.hard).count)
                try b.write { try $0.set(.project("shop"), .owed, .week, zone: "UTC", .init(unpriced: .allow), by: "person") }
                let l = ExecutorSuite.FakeLauncher(paths: b.p)
                let got = b.round(b.executor(l)).resumed
                print("N5 after allow", got, try rows(b), try b.open(.hard).count)
                t.expectEqual(got, ["r"], "D260: «a cap set past what was spent … goes on»; the person let it, and it stays")
            }
        },
        TestCase("N6 the clock was ahead and came back: a cap does not hold past its window") { t in
            with(t) { b in
                try b.cap(.project("p"), 100, .tokens, .fiveHours)
                b.clock.tick(30 * 86400)
                try b.charge("x", 100, project: "p")
                b.clock.tick(-30 * 86400)
                let w = BudgetWork(project: "p", role: "ceo", account: "claude:default")
                var days = 0
                while try b.blocked(w) != nil, days < 60 { b.clock.tick(86400); days += 1; _ = b.round() }
                print("N6 a 5h cap held for", days, "days")
                t.expect(days <= 1, "a five-hour cap held \(days) days")
            }
        },
        TestCase("N7 an hour back over the week's or the month's start: the cap reached is still reached") { t in
            with(t) { b in
                for w in [CostWindow.week, .month] {
                    b.clock.now = w.span(at: t0, zone: TimeZone(identifier: "UTC")!).start.addingTimeInterval(1800)
                    try b.cap(.project("p-\(w.rawValue)"), 100, .tokens, w)
                    try b.charge("x\(w.rawValue)", 100, project: "p-\(w.rawValue)")
                    b.clock.tick(-3600)
                    let h = try b.blocked(BudgetWork(project: "p-\(w.rawValue)", role: "ceo", account: "claude:default"))
                    print("N7", w.rawValue, h ?? "FREE")
                    t.expectNotNil(h, "D258 as written: a clock that went back frees nothing")
                }
            }
        },
        TestCase("N8 a second attempt in one run is looked at near the cap as the first was") { t in
            with(t) { b in
                try b.cap(.project("shop"), 1000, .tokens, .lifetime)
                try b.run("r")
                final class P: TaskProcess {
                    var lines: [String] = []; var stoppedAt: Int?
                    func run(_ i: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
                        stoppedAt = nil
                        for (k, l) in lines.enumerated() where line(l) { stoppedAt = k; break }
                        return TaskProcessOutput(status: 0, stdout: "", stderr: "")
                    }
                }
                func say(_ a: String, _ k: Int, _ n: Int) -> String { CostLedgerSuite.line("\(a)\(k)", at: t0, input: n, output: 0) }
                let p = P()
                let w = BudgetedProcess(p, paths: b.p, run: "r#1", windows: { _, _ in nil }, every: 1e9, patience: 0, now: { b.clock.now })
                let inv = TaskInvocation(tool: "/x", arguments: [], directory: "/", environment: [:], input: Data())
                p.lines = (0..<90).map { say("a", $0, 10) }
                _ = try w.run(inv, deadline: 10) { _ in false }
                print("N8 first", p.stoppedAt.map(String.init) ?? "not stopped")
                p.lines = (0..<400).map { say("b", $0, 10) }
                _ = try w.run(inv, deadline: 10) { _ in false }
                print("N8 second stopped at line", p.stoppedAt.map(String.init) ?? "never", "spent", 900 + 10 * ((p.stoppedAt ?? 399) + 1))
                t.expect((p.stoppedAt ?? 399) < 30, "the second attempt is not looked at until it has spent what the first did: \(900 + 10 * ((p.stoppedAt ?? 399) + 1)) of 1000")
            }
        },
        TestCase("N10 a dollar cap has no room: what one half second may spend") { t in
            with(t) { b in
                try b.cap(.project("shop"), 1_000_000, .worth, .lifetime)
                try b.run("r")
                final class P: TaskProcess { var n = 0
                    func run(_ i: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
                        for k in 0..<1000 { n = k + 1; if line(CostLedgerSuite.line("m\(k)", at: BudgetBookSuite.t0, input: 100_000, output: 0, model: "claude-opus-5-5")) { break } }
                        return TaskProcessOutput(status: 0, stdout: "", stderr: "") } }
                let p = P()
                let w = BudgetedProcess(p, paths: b.p, run: "r#1", windows: { _, _ in nil }, every: 1e9, patience: 0, now: { b.clock.now })
                _ = try w.run(TaskInvocation(tool: "/x", arguments: [], directory: "/", environment: [:], input: Data()), deadline: 10) { _ in false }
                print("N10 a cap of $1: lines before a stop with no time passing", p.n, "= $", Double(p.n) * 0.4)
                t.expect(p.n < 10, "no room in dollars: only the half second bounds it")
            }
        },
        TestCase("N11 costs accounts of an account with a run nothing is known of; costs --item of no item") { t in
            with(t) { b in
                try CostLedgerSuite.account(b.store, "claude:default", "subscription_included")
                try CostLedgerSuite.seed(b.store, "lost", state: .unknown, ended: nil)
                _ = try RunCosts(paths: b.p).settleAll()
                let said = CostAccounts.run([:], flags: [], paths: b.p, zone: .current, notPerson: { _ in nil }, now: { b.clock.now }).text
                let js = CostAccounts.run([:], flags: ["json"], paths: b.p, zone: .current, notPerson: { _ in nil }, now: { b.clock.now }).text
                print("N11", said); print("N11 json", js)
                print("N11 item", CostsCommand.run(["item": "no-such"], flags: [], paths: b.p, zone: .current, now: b.clock.now).text)
                try b.cap(role, 100, .tokens, .lifetime)
                print("N11 list", BudgetCommand.run(["list"], [:], flags: [], paths: b.p, zone: .current, notPerson: { _ in nil }, now: { b.clock.now }).text)
                t.expect(!said.contains("$0.00") || said.contains("not known"), "an account's card reads $0.00 beside a run nothing is known of")
            }
        },
        TestCase("N12 a role ends, and is hired again under its name: nothing of the one before goes on, by whatever raise") { t in
            with(t) { b in
                try b.cap(role, 100, .tokens, .lifetime); try b.cap(.project("shop"), 100, .tokens, .lifetime); try b.cap(.machine, 1000, .tokens, .lifetime)
                try b.run("r"); try b.run("q")
                try b.charge("x", 100)
                for id in ["r", "q"] { try b.write { try $0.told(id + "#1") }; try b.end(id, .cancelled, by: "budget"); try b.suspend(id) }
                _ = b.round()
                print("N12 before", try rows(b), try b.open(.hard).map(\.policy))
                try b.write { try $0.close(role, by: "lampd") }
                print("N12 closed", try rows(b), try b.open(.hard).map(\.policy))
                // hired again: whatever opens its policy again
                try b.store.write { try $0.query("UPDATE budgetPolicies SET closed = 0 WHERE scope = 'role:shop/ceo'") }
                for i in try b.see({ try $0.incidents() }) where i.threshold == .hard { _ = try? b.write { try $0.raise(i, to: 900, by: "person") } }
                let l = ExecutorSuite.FakeLauncher(paths: b.p)
                var got: [String] = []
                for _ in 0..<5 { b.clock.tick(120); got += b.round(b.executor(l)).resumed }
                print("N12 after", got, try rows(b))
                t.expectEqual(got, [])
            }
        },
        TestCase("N13 a role ends while its run is still being stopped, and is hired again: the old run's stop gives nothing to the new one") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100, .tokens, .lifetime)
                try b.run("r")
                try b.charge("x", 100)
                print("N13 asked", try rows(b))
                try b.write { try $0.close(role, by: "lampd") }
                // the round looks again while the run still goes
                _ = b.round()
                print("N13 looked", try rows(b))
                try b.write { try $0.told("r#1") }; try b.end("r", .cancelled, by: "budget"); try b.suspend("r")
                _ = b.round()
                // a parked start of the old role after its end
                for i in try b.see({ try $0.incidents() }) where i.threshold == .hard { _ = try? b.write { try $0.raise(i, to: 900, by: "person") } }
                let l = ExecutorSuite.FakeLauncher(paths: b.p)
                var got: [String] = []
                for _ in 0..<4 { b.clock.tick(120); got += b.round(b.executor(l)).resumed }
                print("N13", got, try rows(b))
                t.expectEqual(got, [])
            }
        },
        TestCase("N14 the role ended and nobody called close (this branch): the old task, and a role ready again under its name") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100, .tokens, .lifetime)
                try b.run("r")
                try b.charge("x", 100)
                try b.write { try $0.told("r#1") }; try b.end("r", .cancelled, by: "budget"); try b.suspend("r")
                _ = b.round()
                try b.store.write { tx in var r = Engine.Role(project: "shop", role: "ceo", state: .terminated, at: b.clock.now); try tx.insert(r); r.state = .ready; try tx.save(r) }
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 900, by: "person") }
                let l = ExecutorSuite.FakeLauncher(paths: b.p)
                let got = b.round(b.executor(l)).resumed
                print("N14", got)
                t.expectEqual(got, [], "caller of close missing: T-L18")
            }
        },
        TestCase("N15 the person's raise after three failed starts begins anew") { t in
            with(t) { b in
                try stopped(b, ["r"])
                let l = ExecutorSuite.FakeLauncher(paths: b.p); l.outcome = .failed("no bus")
                let e = b.executor(l)
                for _ in 0..<6 { b.clock.tick(120); _ = b.round(e) }
                print("N15", l.units.count, try rows(b), try b.see { try $0.tx.get(Engine.Execution.self, "r")?.status ?? "-" }, try b.items().filter(\.isOpen).map { $0.item.title })
                l.outcome = .launched
                guard let i = try b.see({ try $0.incidents().last { $0.threshold == .hard } }) else { return t.fail("none") }
                _ = try? b.write { try $0.raise(i, to: 2000, by: "person") }
                b.clock.tick(120)
                print("N15 raised again", b.round(e).resumed, try rows(b))
                t.expectEqual(l.units.count, 3, "three tries")
            }
        },
        TestCase("N16 fuzz: 250 stories of stops, raises, keeps, windows, deaths, pauses: nothing goes on twice for one word, nor with none") { t in
            var bad = 0, gone = 0
            for seed in 1...250 {
                var r = Verify4Pure.RNG(UInt64(seed * 7919))
                with(t) { b in
                    try b.cap(.project("shop"), 100, .tokens, .week); if r.yes() { try b.cap(.machine, 150, .tokens, .week) }
                    let ids = ["a", "b", "c"]
                    for id in ids { try b.run(id, role: id) }
                    let l = ExecutorSuite.FakeLauncher(paths: b.p)
                    var word: [String: Bool] = [:], story: [String] = [], k = 0
                    func starts(_ id: String) -> Int { l.units.filter { $0.name.hasSuffix("-" + id) }.count }
                    var seen: [String: Int] = [:]
                    for _ in 0..<14 {
                        k += 1
                        switch r.n(9) {
                        case 0: try b.charge("e\(k)", 20 + r.n(80)); story.append("charge")
                        case 1:
                            for id in ids { if let s = try b.see({ try $0.stops("execution = ? AND state IN ('asked','delivered')", [.text(id)]).last }), let run = s.run, try b.see({ try $0.tx.get(Engine.Run.self, run)?.state.isEnded == false }) {
                                try b.write { try $0.told(run) }
                                try b.store.write { tx in if var x = try tx.get(Engine.Run.self, run) { x.state = .cancelled; x.endedAt = b.clock.now; x.updatedAt = b.clock.now; x.stopRequestedAt = b.clock.now; x.stopBy = "budget"; try tx.save(x) } }
                                try b.store.write { tx in if var x = try tx.get(Engine.Execution.self, id) { x.status = "suspended"; x.reason = try BudgetBook(tx).stops("run = ?", [.text(run)]).first?.reason; try tx.save(x) } }
                            } }
                            story.append("stops land")
                        case 2: for i in try b.open(.hard) { let o = try b.see { book in try book.policy(i.policy).map { try book.observe($0).total } ?? 0 }; _ = try? b.write { try $0.raise(i, to: o + 50 + r.n(200), by: "person") } }; for id in ids { word[id] = true }; story.append("raise")
                        case 3: for i in try b.open(.hard) { _ = try? b.write { try $0.keep(i, by: "person") } }; for id in ids { word[id] = false }; story.append("keep")
                        case 4: b.clock.tick(8 * 86400); story.append("week")
                        case 5: b.clock.tick(130); story.append("time")
                        case 6: for id in ids { try b.store.write { tx in for var x in try tx.all(Engine.Run.self, where: "execution = ? AND state = 'launched'", [.text(id)]) { x.state = r.yes() ? .running : .unknown; x.startedAt = b.clock.now; x.updatedAt = b.clock.now; try tx.save(x) } } }; story.append("move")
                        default: break
                        }
                        let e = b.executor(l)
                        _ = b.round(e)
                        for id in ids where starts(id) > (seen[id] ?? 0) {
                            gone += 1
                            if starts(id) > (seen[id] ?? 0) + 1 { bad += 1; print("N16 twice", seed, id, story) }
                            if word[id] != true { bad += 1; if bad < 8 { print("N16 with no word", seed, id, story, try rows(b)) } }
                            seen[id] = starts(id); word[id] = false
                        }
                    }
                }
            }
            print("N16 went on", gone, "bad", bad)
            t.expectEqual(bad, 0)
        },
    ])
}
