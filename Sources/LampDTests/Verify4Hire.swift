import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

enum Verify4Hire {
    typealias Bench = BudgetBookSuite.Bench
    static let t0 = BudgetBookSuite.t0
    static func with(_ t: Assertions, _ body: (Bench) throws -> Void) { BudgetBookSuite.with(t, body) }

    final class P: TaskProcess { var line: ((String) -> Bool)?
        func run(_ i: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput { self.line = line; return TaskProcessOutput(status: 0, stdout: "", stderr: "") } }
    static let inv = TaskInvocation(tool: "/x", arguments: [], directory: "/", environment: [:], input: Data())
    static func say(_ id: String, _ n: Int, model: String = "claude-sonnet-5") -> String { CostLedgerSuite.line(id, at: t0, input: n, output: 0, model: model) }

    /// N runs under a cap, each fed lines in the order given; what each read before its stop.
    static func feed(_ b: Bench, runs n: Int, order: [(Int, String, Int)], clock: (() -> Date)? = nil) throws -> (spent: Int, stopped: Set<Int>, lines: Int) {
        var ps: [P] = []
        for r in 0..<n {
            try b.run("r\(r)", role: "w\(r)")
            let p = P(), w = BudgetedProcess(p, paths: b.p, run: "r\(r)#1", windows: { _, _ in nil }, every: 0.5, patience: 0, now: clock ?? { b.clock.now })
            _ = try w.run(inv, deadline: 1) { _ in false }
            ps.append(p)
        }
        var stopped: Set<Int> = [], spent = 0, lines = 0
        for (r, line, tokens) in order where !stopped.contains(r) {
            spent += tokens; lines += 1
            if ps[r].line?(line) == true { stopped.insert(r) }
        }
        for p in ps { p.line = nil }
        return (spent, stopped, lines)
    }

    static let suite = TestSuite("VERIFY4 hire", [
        TestCase("H1 the bound: 150 worlds, round robin, bursts, a message that grows, sizes up to 400") { t in
            var r = Verify4Pure.RNG(4242); var bad = 0, worst = 0.0
            for w in 0..<150 {
                with(t) { b in
                    let cap = 500 + r.n(3000), n = 1 + r.n(12)
                    try b.cap(.project("shop"), cap, .tokens, .lifetime)
                    var order: [(Int, String, Int)] = [], grow: [Int: Int] = [:], most = 0
                    for k in 0..<3000 {
                        let run = r.yes(30) ? 0 : r.n(n)
                        if r.yes(25) { let before = grow[run] ?? 0, now = before + 1 + r.n(400); grow[run] = now; most = max(most, now - before); order.append((run, say("g\(run)", now), now - before)) }
                        else { let x = 1 + r.n(400); most = max(most, x); order.append((run, say("w\(w)-\(k)", x), x)) }
                    }
                    let got = try feed(b, runs: n, order: order)
                    worst = max(worst, Double(got.spent - cap) / Double(n * most))
                    if got.spent >= cap + n * most { bad += 1; print("H1 world", w, "cap", cap, "runs", n, "spent", got.spent, "bound", cap + n * most) }
                    if got.stopped.count != Set(order.map(\.0)).count { bad += 1; print("H1 not all stopped", w, got.stopped.count) }
                }
            }
            print("H1 worst overshoot, in N × largest line:", worst)
            t.expectEqual(bad, 0)
        },
        TestCase("H8 the store cannot be written (a full disk): the run under a cap goes on unbraked") { t in
            with(t) { b in
                try b.cap(.project("shop"), 1000, .tokens, .lifetime)
                try b.run("r")
                let p = P(), w = BudgetedProcess(p, paths: b.p, run: "r#1", windows: { _, _ in nil }, every: 0.5, patience: 0, now: { b.clock.now })
                _ = try w.run(inv, deadline: 1) { _ in false }
                _ = p.line?(say("a", 10))
                // what a full disk does to every write: they fail
                try b.store.write { try $0.query("CREATE TRIGGER v4full BEFORE INSERT ON budgetLive BEGIN SELECT RAISE(ABORT, 'database or disk is full'); END") }
                try b.store.write { try $0.query("CREATE TRIGGER v4full2 BEFORE UPDATE ON budgetLive BEGIN SELECT RAISE(ABORT, 'database or disk is full'); END") }
                var k = 0; while k < 500, p.line?(say("m\(k)", 100)) != true { k += 1 }
                p.line = nil
                print("H8 lines read with the store failing:", k, "=", 10 + 100 * k, "tokens of a cap of 1000")
                t.expect(k < 20, "fails open: \(10 + 100 * k) of 1000 and not stopped")
            }
        },
        TestCase("H2 a cap in dollars over a model with no price: what is seen of it") { t in
            with(t) { b in
                try b.cap(.project("shop"), 1_000_000, .worth, .lifetime)
                let got = try feed(b, runs: 1, order: (0..<1000).map { (0, say("m\($0)", 100_000, model: "claude-nobody-9"), 100_000) })
                print("H2 lines read", got.lines, "stopped", got.stopped)
                try b.store.write { tx in let book = BudgetBook(tx); print("H2 observed", try book.policies().map { try book.observe($0) }) }
                t.expect(!got.stopped.isEmpty, "100M tokens of a model with no card under a $1 cap: never stopped")
            }
        },
        TestCase("H3 the first cap set while runs go: what passes before a look") { t in
            with(t) { b in
                let got: (Int, Int) = try {
                    var ps: [P] = []
                    for r in 0..<5 { try b.run("r\(r)", role: "w\(r)"); let p = P(); _ = try BudgetedProcess(p, paths: b.p, run: "r\(r)#1", windows: { _, _ in nil }, every: 0.5, patience: 0, now: { b.clock.now }).run(inv, deadline: 1) { _ in false }; ps.append(p); _ = p.line?(say("x\(r)", 1)) }
                    try b.cap(.project("shop"), 1000, .tokens, .lifetime)
                    var spent = 5, k = 0
                    var stopped: Set<Int> = []
                    while stopped.count < 5, k < 5000 { let r = k % 5; k += 1; if stopped.contains(r) { continue }; spent += 100; if ps[r].line?(say("y\(k)", 100)) == true { stopped.insert(r) } }
                    return (spent, stopped.count)
                }()
                print("H3 no time passing, spent", got.0, "stopped", got.1)
                t.expect(got.1 == 5, "a cap set while five runs go: with no half second passing, none is ever looked at again")
            }
        },
        TestCase("H4 ten hellos asked at once at one token from the cap") { t in
            with(t) { b in
                // The project's cap: a hello is held under its project's and its account's, never its role's own (J6).
                try b.cap(.project("core-exec-team"), 1000, .tokens, .lifetime)
                try b.charge("x", 999, project: "core-exec-team", role: "cto")
                let cfg = HelloSpendSuite.config()
                var begun = 0
                for _ in 0..<10 { if case .begun = HelloCosts(paths: b.p).begin(cfg) { begun += 1 } }
                print("H4 begun", begun)
                t.expect(begun <= 1, "\(begun) hellos began with one token left: none holds anything for the others")
            }
        },
        TestCase("H5 one figure: costs, the team's page and the cap's card, with a clock that went back") { t in
            with(t) { b in
                try b.cap(.role("shop", "ceo"), 100_000, .tokens, .sevenDays)
                try b.charge("now", 300)
                b.clock.tick(3600); try b.charge("ahead", 500); b.clock.tick(-3600)
                let costs = try b.see { try CostReports($0.tx).report(TeamSpend.range(now: b.clock.now), by: .role, .init(project: "shop"), zone: .current) }.rows.first { $0.key == "shop/ceo" }?.totals.tokens
                let page = TeamSpend.measures(paths: b.p, project: "shop", now: b.clock.now)["ceo"]?.tokens
                let card = try b.see { book in try book.policies().map { try book.observe($0).total } }
                print("H5 costs --period 7d", costs ?? -1, "team page", page ?? -1, "cap card", card)
                t.expect(costs == page && [costs ?? -1] == card, "three figures of one week")
            }
        },
        TestCase("H6 one figure: a run that ended and is not looked at yet, a hello that said nothing") { t in
            with(t) { b in
                try CostLedgerSuite.seed(b.store, "a", project: "core-exec-team", role: "ceo", started: b.clock.now - 60, ended: b.clock.now - 30)
                var hc = HelloCosts(paths: b.p); hc.open = { _ in b.store }; _ = hc.begin(HelloSpendSuite.config("ceo"))
                let r = try b.see { try CostReports($0.tx).report(TeamSpend.range(now: b.clock.now), by: .role, .init(project: "core-exec-team"), zone: .current) }
                let row = r.rows.first { $0.key == "core-exec-team/ceo" }
                let page = TeamSpend.measures(paths: b.p, project: "core-exec-team", now: b.clock.now)["ceo"]
                print("H6 costs row", row.map { "tokens \($0.totals.tokens) unseen \($0.totals.unseen)" } ?? "none", "| page", page.map { "tokens \($0.tokens) runs \($0.runs) uncounted \($0.uncounted)" } ?? "none")
                print("H6 words", CostsCommand.run(["period": "7d", "by": "role", "project": "core-exec-team"], flags: [], paths: b.p, zone: .current, now: b.clock.now).text)
                t.expectEqual(row?.totals.unseen, page?.uncounted, "what nobody knows, said once on each")
                t.expect(!CostsCommand.run(["period": "7d", "by": "role", "project": "core-exec-team"], flags: [], paths: b.p, zone: .current, now: b.clock.now).text.contains("owed $0.00"), "a run and a hello nobody knows of read $0.00")
            }
        },
    ])
}
