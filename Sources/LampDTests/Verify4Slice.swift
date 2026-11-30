import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

enum Verify4Slice {
    typealias Bench = BudgetBookSuite.Bench
    static let t0 = BudgetBookSuite.t0
    static func with(_ t: Assertions, _ body: (Bench) throws -> Void) { BudgetBookSuite.with(t, body) }
    final class P: TaskProcess { var line: ((String) -> Bool)?
        func run(_ i: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput { self.line = line; return TaskProcessOutput(status: 0, stdout: "", stderr: "") } }
    static let inv = TaskInvocation(tool: "/x", arguments: [], directory: "/", environment: [:], input: Data())
    static func say(_ id: String, _ n: Int, model: String = "claude-sonnet-5") -> String { CostLedgerSuite.line(id, at: t0, input: n, output: 0, model: model) }
    static func proc(_ b: Bench, _ run: String, patience: TimeInterval = 0) throws -> P {
        let p = P(), w = BudgetedProcess(p, paths: b.p, run: run, windows: { _, _ in nil }, every: 1e9, patience: patience, now: { b.clock.now })
        _ = try w.run(inv, deadline: 1) { _ in false }
        return p
    }
    static func held(_ b: Bench) throws -> [Int] { try b.see { book in try book.policies().map { try book.observe($0).held } } }

    static let suite = TestSuite("VERIFY4 slices", [
        TestCase("X1 a cap lowered mid-run: what the slices given before still let through") { t in
            with(t) { b in
                try b.cap(.project("shop"), 1000, .tokens, .lifetime)
                var ps: [P] = []
                for r in 0..<4 { try b.run("r\(r)", role: "w\(r)"); ps.append(try proc(b, "r\(r)#1")); _ = ps[r].line?(say("a\(r)", 10)) }
                print("X1 slices held before", try held(b))
                try b.cap(.project("shop"), 100, .tokens, .lifetime)
                var total = 40, stopped: Set<Int> = [], k = 0
                while stopped.count < 4, k < 4000 { let r = k % 4; k += 1; if stopped.contains(r) { continue }; total += 10; if ps[r].line?(say("b\(r)-\(k)", 10)) == true { stopped.insert(r) } }
                for p in ps { p.line = nil }
                print("X1 cap 1000 -> 100 with four runs going: read", total)
                t.expect(total < 100 + 4 * 10 + 40, "the slices of before passed the lowered cap: \(total) of 100")
            }
        },
        TestCase("X2 a run killed while it holds its slice: the others under the cap, and what they are told") { t in
            with(t) { b in
                try b.cap(.project("shop"), 1000, .tokens, .lifetime)
                try b.run("dead", role: "a")
                let dead = try proc(b, "dead#1"); _ = dead.line?(say("d", 10)); dead.line = nil   // killed: its process is gone, its row still running
                // Quiet: what it held and did not use may be taken back (D258).
                usleep(UInt32((BudgetedProcess.quiet + 0.5) * 1_000_000))
                try b.run("live", role: "b")
                let live = try proc(b, "live#1")
                var total = 0, k = 0, stoppedAt = -1
                while k < 2000 { k += 1; total += 10; if live.line?(say("l\(k)", 10)) == true { stoppedAt = k; break } }
                live.line = nil
                let incidents = try b.see { try $0.incidents(open: true).map { "\($0.threshold) \($0.observed)/\($0.amountLimit)" } }
                print("X2 the dead one held", try held(b), "the live one read", total, "stopped at line", stoppedAt, "incidents", incidents, "stops", try b.see { try $0.stops().map { "\($0.run ?? "-") \($0.state) \($0.reason)" } })
                t.expect(total > 900, "a run killed with its slice stops the other at \(total) of 1000 free")
                // Asked only of a cap that is reached: what the dead one held was taken back (D258).
                let unreached = try b.see { try $0.incidents(open: true).filter { $0.threshold == .hard && $0.observed < $0.amountLimit } }
                t.expect(unreached.isEmpty, "the person is asked to raise a cap that is not reached: \(incidents)")
            }
        },
        TestCase("X8 a run that finds the room held by runs still at work: the held-room card, its task waits, and goes on when the room is given back") { t in
            with(t) { b in
                try b.cap(.project("shop"), 200, .tokens, .lifetime)
                try b.run("a", role: "a"); let a = try proc(b, "a#1"); _ = a.line?(say("a0", 1))
                try b.run("b", role: "b"); let pb = try proc(b, "b#1")
                var k = 0
                while k < 400 { k += 1; if pb.line?(say("b\(k)", 5)) == true { break } }
                a.line = nil; pb.line = nil
                let held = try b.see { try $0.incidents(open: true).filter { $0.threshold == .hard } }
                t.expectEqual(held.count, 1, "the held-room card")
                t.expect(held.allSatisfy { $0.observed < $0.amountLimit }, "not reached: held \(held.map(\.observed))")
                t.expectNotNil(try b.see { try $0.stops("run = 'b#1'").first }, "its stop is the cap's")
                try b.end("b", .cancelled, by: "budget"); try b.suspend("b")
                _ = b.round()
                t.expectEqual(try b.see { try $0.incidents(open: true).count }, 1, "the card stays while the room is held")
                try b.end("a", .succeeded)
                _ = try RunCosts(paths: b.p).settleAll()
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                var went: [String] = []
                for _ in 0..<3 { b.clock.tick(120); went += b.round(b.executor(launcher)).resumed }
                t.expectEqual(went, ["b"], "the room given back, it goes on, once")
            }
        },
        TestCase("X3 fifty runs, 300 worlds, lines up to 400, round robin and bursts, two caps at once") { t in
            var r = Verify4Pure.RNG(77); var bad = 0, worst = 0.0
            for w in 0..<60 {
                with(t) { b in
                    let capP = 500 + r.n(5000), capR = 300 + r.n(3000), n = 2 + r.n(49)
                    try b.cap(.project("shop"), capP, .tokens, .lifetime)
                    try b.cap(.role("shop", "w0"), capR, .tokens, .lifetime)
                    var ps: [P] = []
                    for k in 0..<n { try b.run("r\(k)", role: "w\(k % 3)"); ps.append(try proc(b, "r\(k)#1")) }
                    var stopped: Set<Int> = [], spent = 0, spentR = 0, most = 0
                    for k in 0..<6000 where stopped.count < n {
                        let run = r.yes(30) ? 0 : r.n(n); if stopped.contains(run) { continue }
                        let x = 1 + r.n(400); most = max(most, x)
                        spent += x; if run % 3 == 0 { spentR += x }
                        if ps[run].line?(say("w\(w)-\(k)", x)) == true { stopped.insert(run) }
                    }
                    for p in ps { p.line = nil }
                    let nR = (0..<n).filter { $0 % 3 == 0 }.count
                    worst = max(worst, Double(spent - capP) / Double(n * most))
                    if spent >= capP + n * most || spentR >= capR + nR * most { bad += 1; print("X3 world", w, "runs", n, "project", spent, "/", capP, "role", spentR, "/", capR, "most", most) }
                }
            }
            print("X3 worst overshoot of the project's cap, in N x largest line:", worst)
            t.expectEqual(bad, 0)
        },
        TestCase("X4 the ten seconds: a run whose slice is used while another holds the rest") { t in
            with(t) { b in
                try b.cap(.project("shop"), 200, .tokens, .lifetime)
                try b.run("a", role: "a"); let a = try proc(b, "a#1"); _ = a.line?(say("a0", 1))
                try b.run("b", role: "b"); let pb = try proc(b, "b#1", patience: 10)
                let start = Date(); var k = 0, total = 0
                while k < 400 { k += 1; total += 5; if pb.line?(say("b\(k)", 5)) == true { break } }
                print("X4 b read", total, "and waited", Int(Date().timeIntervalSince(start)), "s; a holds", try held(b))
                a.line = nil; pb.line = nil
            }
        },
        TestCase("X5 a cap set while runs go, and nobody touches the file") { t in
            with(t) { b in
                try b.run("r", role: "a"); let p = try proc(b, "r#1"); _ = p.line?(say("a0", 1))
                try b.store.write { tx in _ = try tx.query("INSERT INTO budgetPolicies (id, scope, metric, window, zone, amount, warnPercent, hardStop, notify, unpriced, reservation, isActive, enforcement, closed, updatedBy, createdAt, updatedAt) VALUES ('project:shop|tokens|lifetime','project:shop','tokens','lifetime','UTC',100,80,1,1,'block',0,1,1,0,'person','2026-01-01T00:00:00.000Z','2026-01-01T00:00:00.000Z')") }
                var k = 0, total = 1
                while k < 300 { k += 1; total += 10; if p.line?(say("x\(k)", 10)) == true { break } }
                p.line = nil
                print("X5 a cap written by another writer than the verb: read", total, "of 100")
            }
        },
        TestCase("X6 real: one run thinks for 40 s holding its slice, the other spends: what becomes of the other's task") { t in
            CostCircuitSuite.with(t) { c in
                BudgetCircuitSuite.config(c)
                _ = c.lampd(["budget", "set", "--scope", "project:shop", "--amount", "1000", "--window", "lifetime"])
                let lines = (0..<30).map { CostCircuit.spent("m-\($0)", 50) + "; sleep 0.05" }.joined(separator: "\n")
                c.claude("if mkdir \(c.home)/first 2>/dev/null; then\n" + CostCircuit.spent("t0", 10) + "\nsleep 40\n" + CostCircuit.ended(10) + "\nelse\n" + lines + "\n" + CostCircuit.ended(1500) + "\nfi")
                _ = BudgetCircuitSuite.start(c, "a", role: "wa")
                _ = c.until(20) { FileManager.default.fileExists(atPath: c.home + "/first") }
                usleep(1_500_000)
                _ = BudgetCircuitSuite.start(c, "b", role: "wb")
                _ = c.until(60) { c.run("b")?.state.isEnded == true }
                for _ in 0..<2 { _ = c.lampd(["round"]) }
                let b = c.run("b"), task = c.task("b")
                let cards = (try? Store.open(c.paths).read { tx in try BudgetBook(tx).incidents(open: true).map { "\($0.threshold) \($0.observed)/\($0.amountLimit)" } }) ?? []
                print("X6 b", b?.state.rawValue ?? "-", "task", task?.status.rawValue ?? "-", task?.reason ?? "-", "run", b?.failure.map { String(describing: $0).prefix(200) } ?? "-", "ledger", c.costs()?.total.tokens ?? -1, "cards", cards)
                print("X6 budget list:", c.lampd(["budget", "list"]).out.replacingOccurrences(of: "\n", with: " | "))
                t.expect(task?.status != .failed, "a run stopped at half the cap, because another thinks, fails its task")
                _ = c.until(60) { c.run("a")?.state.isEnded == true }
            }
        },
        TestCase("X7 real: ten let go together, a line every 50 ms or every 1 s: what was read, what was spent") { t in
            for gap in ["0.05", "1"] {
                CostCircuitSuite.with(t) { c in
                    BudgetCircuitSuite.config(c)
                    _ = c.lampd(["budget", "set", "--scope", "project:shop", "--amount", "1000", "--window", "lifetime"])
                    c.claude((0..<60).map { CostCircuit.spent("m-\($0)", 50) + "; sleep \(gap)" }.joined(separator: "\n") + "\n" + CostCircuit.ended(3000))
                    _ = FileManager.default.createFile(atPath: c.home + "/wait", contents: nil)
                    for k in 0..<10 { _ = BudgetCircuitSuite.start(c, "r\(k)", role: "w\(k)") }
                    try FileManager.default.removeItem(atPath: c.home + "/wait")
                    for k in 0..<10 { _ = c.until(120) { c.run("r\(k)").map { $0.state.isEnded } ?? true } }
                    for _ in 0..<2 { _ = c.lampd(["round"]) }
                    let seen = (try? Store.open(c.paths).read { try $0.query("SELECT sum(tokens) AS n FROM budgetLive").first?["n"]?.int ?? -1 }) ?? -2
                    let load = (try? String(contentsOfFile: "/proc/loadavg", encoding: .utf8)) ?? ""
                    let spent = c.costs()?.total.tokens ?? -1
                    print("X7 gap", gap, "read (budgetLive)", seen, "ledger", spent, "load", load.prefix(5), (0..<10).map { c.run("r\($0)")?.failure?.detail.prefix(40) ?? "-" })
                    // Frozen at the line that stops it, and while it asks (D258): A + 2N lines at any load.
                    t.expect(spent >= 0 && spent < 1000 + 2 * 10 * 50, "gap \(gap): spent \(spent) of 1000")
                }
            }
        },
    ])
}
