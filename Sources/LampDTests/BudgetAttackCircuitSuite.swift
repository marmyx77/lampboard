import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The same, with real processes.
enum BudgetAttackCircuitSuite {
    static let suite = TestSuite("lampd: the caps attacked, with processes", [
        TestCase("R2 two caps, two numbers: the silent run's unit") { t in
            CostCircuitSuite.with(t) { c in
                BudgetCircuitSuite.config(c)
                _ = c.lampd(["budget", "set", "--scope", "project:shop", "--amount", "500", "--window", "lifetime"])
                _ = c.lampd(["budget", "set", "--scope", "project:shop", "--amount", "100", "--window", "lifetime"])
                _ = c.lampd(["budget", "set", "--scope", "machine", "--amount", "100", "--window", "lifetime"])
                c.claude([CostCircuit.spent("q1", 1), "echo $$ > \(c.home)/claude.pid", "sleep 60", "touch \(c.home)/survived"].joined(separator: "\n"))
                guard case .launched = BudgetCircuitSuite.start(c, "silent") else { return t.fail("not launched") }
                t.expect(c.until { FileManager.default.fileExists(atPath: c.home + "/claude.pid") }, "it runs")
                c.claude([CostCircuit.spent("b1", 200), "sleep 60"].joined(separator: "\n"))
                let big = BudgetCircuitSuite.start(c, "big", role: "cfo")
                guard case .launched = big else { return t.fail("not launched: \(big) \((try? Store.open(c.paths).read { tx in try BudgetBook(tx).policies().map { "\($0.scope.id) \(try BudgetBook(tx).observe($0))" } }) ?? []) \((try? Store.open(c.paths).read { try $0.query("SELECT * FROM budgetReservations") }) ?? [])") }
                t.expect(c.ended("big"), "big")
                for _ in 0..<4 {
                    try Store.open(c.paths).write { try $0.query("UPDATE budgetStops SET updatedAt = '2020-01-01T00:00:00.000Z' WHERE run = 'silent#1'") }
                    _ = c.lampd(["round"])
                }
                t.expect(!BudgetCircuitSuite.alive(c), "four rounds, each with its grace over, and the silent run still lives")
            }
        },
        TestCase("R3 ten runs at once under one cap: what is seen of them is past it by less than a line each, and what they spent by a call each more (real processes)") { t in
            CostCircuitSuite.with(t) { c in
                let cap = 1000, runs = 10, line = 50
                BudgetCircuitSuite.config(c)
                // Ten roles of the team: a role the team has not is never started (p-roles).
                try? TeamsConfig(projects: ["shop": .init(mode: .org, director: "ceo", folder: c.folder, roles: ["ceo"] + (0..<runs).map { "w\($0)" })]).encoded()
                    .write(to: URL(fileURLWithPath: c.paths.teamsFile))
                _ = c.lampd(["budget", "set", "--scope", "project:shop", "--amount", "\(cap)", "--window", "lifetime"])
                // A call takes longer than a look and a stop do: three seconds, as short calls are.
                c.claude((0..<60).map { CostCircuit.spent("mx-\($0)", line) + "; sleep 3" }.joined(separator: "\n") + "\n" + CostCircuit.ended(3000))
                // Ten roles of the team: one nobody's is nobody to start (p-roles 0aa61b09).
                try? TeamsConfig(projects: ["shop": .init(mode: .org, director: "ceo", folder: c.folder, roles: ["ceo", "cto", "cfo"] + (0..<runs).map { "w\($0)" })]).encoded()
                    .write(to: URL(fileURLWithPath: c.paths.teamsFile))
                // What is left is given in slices: a start that finds none of it is not let start.
                let began = (0..<runs).filter { k in if case .launched = BudgetCircuitSuite.start(c, "r\(k)", role: "w\(k)") { return true }; return false }
                t.expect(began.count >= 2, "\(began)")
                for k in began { t.expect(c.until(90) { c.run("r\(k)").map { $0.state.isEnded } ?? (c.task("r\(k)")?.status == .suspended) }, "r\(k) ended") }
                for _ in 0..<2 { _ = c.lampd(["round"]) }
                let seen = try Store.open(c.paths).read { try $0.query("SELECT sum(tokens) AS n FROM budgetLive").first?["n"]?.int ?? -1 }
                t.expect(seen >= cap && seen < cap + runs * line, "seen \(seen): at most \(cap) and a line each")
                let total = c.costs()?.total.tokens ?? -1
                t.expect(total >= cap && total < cap + 2 * runs * line, "spent \(total): a call each more, begun while it was looked at")
            }
        },
        TestCase("fifty processes under a cap of 1000, as fast as they can: what they read is less than A + N lines, and each was given room (D258, real processes)") { t in
            BudgetBookSuite.with(t) { b in
                let cap = 1000, n = 50, largest = 50
                try b.cap(.project("shop"), cap, .tokens, .lifetime)
                for k in 0..<n { try b.run("p\(k)", role: "w\(k)") }
                let children = (0..<n).map { k in StoreChild.spawn(["spend", b.p.home, "p\(k)#1", "\(largest)"]) }
                func ready() -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: b.p.home)) ?? []).filter { $0.hasPrefix("ready-") }.count }
                for _ in 0..<6000 where ready() < n && children.contains(where: \.isRunning) { usleep(10_000) }
                _ = FileManager.default.createFile(atPath: b.p.home + "/go", contents: nil)
                let said = children.map { StoreChild.finish($0).said.last ?? "nothing" }
                let fed = said.compactMap { line -> (Int, Int)? in
                    let w = line.split(separator: " ")
                    return w.count == 4 && w[0] == "fed" ? (Int(w[1]) ?? 0, Int(w[3]) ?? 0) : nil
                }
                t.expectEqual(fed.count, n, "\(said.filter { !$0.hasPrefix("fed") }.prefix(3))")
                let total = fed.reduce(0) { $0 + $1.0 }
                t.expect(total < cap + n * largest, "read \(total) under a cap of \(cap): the bound is \(cap + n * largest)")
                t.expect(fed.allSatisfy { $0.1 >= 1 }, "every one was given room to read a line: \(fed.filter { $0.1 == 0 }.count) were not")
            }
        },
        TestCase("the bound of N runs under a cap of A is A + N lines, whatever the lines, in tokens and in dollars, with runs that begin meanwhile (D258)") { t in
            for seed in 1...12 {
                BudgetBookSuite.with(t) { b in
                    var r = SpendOneSuite.SplitMix(seed: UInt64(seed))
                    let dollars = seed % 3 == 0, n = 2 + Int(r.next() % 11), cap = 500 + Int(r.next() % 3000)
                    // A dollar of sonnet's input is 3 a million tokens: the cap in millionths, the lines as they are.
                    let each = RateCard.listValue(model: "claude-sonnet-5", tokens: TaskTokens(input: 1_000_000)).map { Double($0.microUsd) / 1_000_000 } ?? 0
                    let policy = try b.cap(.project("shop"), dollars ? Int(Double(cap) * each) : cap, dollars ? .worth : .tokens)
                    let feeds = (0..<n).map { _ in (0..<80).map { _ in 1 + Int(r.next() % 200) } }
                    for k in 0..<n { try b.run("r\(k)") }
                    let spent = Spent(n)
                    DispatchQueue.concurrentPerform(iterations: n) { k in
                        // Half of them begin when the others have spent some.
                        if k % 2 == 1 { usleep(UInt32(20_000 * k)) }
                        let process = BudgetedProcess(Feeder { line in
                            for (i, size) in feeds[k].enumerated() {
                                spent.add(k, size)
                                if line(String(CostCircuit.spent("m\(k)-\(i)", size).dropFirst("printf '%s\\n' '".count).dropLast())) { return }
                            }
                        }, paths: b.p, run: "r\(k)#1", windows: { _, _ in nil }, every: 3600, patience: 0)
                        _ = try? process.run(TaskInvocation(tool: "x", arguments: [], directory: "/", environment: [:], input: Data()), deadline: 0) { _ in false }
                    }
                    let most = feeds.reduce(0) { $0 + ($1.max() ?? 0) }
                    let seen = try b.see { try $0.observe(policy).total }, bound = cap + most
                    t.expect(spent.total >= cap && spent.total < bound, "world \(seed): \(n) runs spent \(spent.total), cap \(cap), bound \(bound)")
                    t.expect(dollars || seen == spent.total, "every line was looked at: \(seen) of \(spent.total)")
                }
            }
        },
        TestCase("R6 the raise's words with the executor off: nothing starts, and it says so; on again, it goes on") { t in
            CostCircuitSuite.with(t) { c in
                BudgetCircuitSuite.config(c)
                _ = c.lampd(["budget", "set", "--scope", "project:shop", "--amount", "100", "--window", "lifetime"])
                BudgetCircuitSuite.spender(c)
                guard case .launched = BudgetCircuitSuite.start(c, "t1") else { return t.fail("not launched") }
                t.expect(c.ended("t1") && c.until { c.task("t1")?.status == .suspended }, "stopped")
                try? Data(#"{"executor":false,"registro":true}"#.utf8).write(to: URL(fileURLWithPath: c.paths.configFile))
                guard let hard = BudgetCircuitSuite.incident(c) else { return t.fail("no incident") }
                let said = c.lampd(["budget", "raise", "--incident", hard.id, "--amount", "5000"]).out
                t.expect(said.hasSuffix("1 task it stopped goes on when the executor is on (it is off: nothing starts)\n"), said)
                c.claude(CostCircuit.ended(1))
                for _ in 0..<3 { _ = c.lampd(["round"]) }
                t.expectEqual(c.runs("t1"), 1)
                BudgetCircuitSuite.config(c)
                for _ in 0..<2 { _ = c.lampd(["round"]) }
                t.expect(c.ended("t1", 2), "on again, it goes on")
            }
        },
        TestCase("R7 a run that says no usage and is killed: not known, never zero") { t in
            CostCircuitSuite.with(t) { c in
                BudgetCircuitSuite.config(c)
                c.claude("kill -9 $$")
                let out = c.lampd(["task", "start", "--spec", c.spec("t1")])
                t.expect(c.ended("t1"), out.out + out.err)
                _ = c.lampd(["round"])
                let said = c.lampd(["costs", "--period", "all"]).out
                t.expect(said.contains("tokens not known (1 run nothing is known of); owed not known (1 run nothing is known of)"), said)
                t.expect(!said.contains("$0.00") && !said.contains("0 tokens"), said)
                let json = c.lampd(["costs", "--period", "all", "--json"]).out
                t.expect(json.contains(#""owedMicroUsd":null"#) && json.contains(#""input":null"#) && json.contains(#""unseen":1"#), json)
                t.expectEqual(c.lampd(["costs", "--system"]).code, 2, "a word with no effect is not a word")
            }
        },
        TestCase("R8 the first cap is set while a run spends: it is seen, and stopped") { t in
            CostCircuitSuite.with(t) { c in
                BudgetCircuitSuite.config(c)
                c.claude((0..<100).map { CostCircuit.spent("m\($0)", 50) + "; sleep 0.1" }.joined(separator: "\n") + "\n" + CostCircuit.ended(5000))
                guard case .launched = BudgetCircuitSuite.start(c, "r") else { return t.fail("not launched") }
                t.expect(c.until { c.run("r")?.state == .running }, "runs")
                usleep(1_000_000)
                let set = c.lampd(["budget", "set", "--scope", "project:shop", "--amount", "100", "--window", "lifetime"])
                t.expectEqual(set.code, 0, set.err)
                t.expect(c.until(8) { c.run("r")?.state.isEnded == true }, "it goes on: \(c.lampd(["budget", "list"]).out)")
                t.expect(c.until { c.task("r")?.status == .suspended }, "and its task waits")
            }
        },
        TestCase("R9 a money cap: the provider's total differs from the sum of its models") { t in
            BudgetBookSuite.with(t) { b in
                try CostLedgerSuite.seed(b.store, "r")
                try CostLedgerSuite.result(b.p, "r", models: [("a", 10, 0.10), ("b", 20, 0.05)], cost: 0.30)
                _ = try RunCosts(paths: b.p).settleAll()
                t.expectEqual(try CostLedgerSuite.total(b.store).owedMicroUsd, 300_000, "what the provider said it cost")
            }
        },
        TestCase("R10 TaskResult with a receipt per model: where a price is missing the whole is known") { t in
            BudgetBookSuite.with(t) { b in
                try CostLedgerSuite.seed(b.store, "r")
                try CostLedgerSuite.write(b.p, "task-results/r-1.json", ["id": "r", "tokens": ["input": 30], "costUsd": 0.3, "run": ["usageComplete": true, "model": "mixed", "billing": ["provider": "anthropic", "biller": "anthropic", "kind": "api"],
                    "receipts": [["model": "a", "tokens": ["input": 10], "costUsd": 0.1], ["model": "b", "tokens": ["input": 20]]]] as [String: Any]])
                try b.cap(.project("shop"), 5_000_000, .owed, .lifetime)
                _ = try RunCosts(paths: b.p).settleAll()
                let x = try CostLedgerSuite.total(b.store)
                t.expectEqual(x.owedMicroUsd, 300_000); t.expectEqual(x.unpriced, 0)
            }
        },
        TestCase("the dispatcher killed between its start's row and the unit: the start ran nothing, and the task goes on, once (real processes)") { t in
            CostCircuitSuite.with(t) { c in
                let launcher = c.home + "/bin/systemd-run"
                let whole = try String(contentsOfFile: launcher, encoding: .utf8)
                func dies(_ yes: Bool) throws {
                    try (yes ? "#!/bin/bash\nkill -9 $PPID\n" : whole).write(toFile: launcher, atomically: true, encoding: .utf8)
                    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher)
                }
                func later(_ seconds: Double) throws {
                    let then = EngineRowCodec.stamp(Date().addingTimeInterval(-seconds))
                    try Store.open(c.paths).write { tx in
                        try tx.query("UPDATE budgetStops SET claimedAt = ? WHERE claimedAt IS NOT NULL", [.text(then)])
                        try tx.query("UPDATE runs SET updatedAt = ? WHERE state = 'launching'", [.text(then)])
                    }
                }
                BudgetCircuitSuite.config(c)
                _ = c.lampd(["budget", "set", "--scope", "project:shop", "--amount", "100", "--window", "lifetime"])
                BudgetCircuitSuite.spender(c)
                guard case .launched = BudgetCircuitSuite.start(c, "t1") else { return t.fail("not launched") }
                t.expect(c.ended("t1") && c.until { c.task("t1")?.status == .suspended }, "stopped and put back")
                guard let hard = BudgetCircuitSuite.incident(c) else { return t.fail("no incident") }
                t.expectEqual(c.lampd(["budget", "raise", "--incident", hard.id, "--amount", "9000"]).code, 0)
                c.claude("echo x >> \(c.home)/starts\n" + CostCircuit.ended(1))
                try dies(true)
                t.expect(c.lampd(["round"]).code != 0, "killed")
                t.expectEqual(c.run("t1", 2)?.state, .launching)
                try dies(false)
                // Looked at while the start may yet come: it waits, and is not given up.
                try Store.open(c.paths).write { try $0.query("UPDATE budgetStops SET claimedAt = NULL") }
                _ = c.lampd(["round"])
                t.expectEqual(BudgetCircuitSuite.stop(c, "t1#1")?.claim, .pending, BudgetCircuitSuite.stop(c, "t1#1")?.outcome ?? "-")
                for _ in 0..<3 { try later(300); _ = c.lampd(["round"]) }
                t.expect(c.ended("t1", 3), "\(c.task("t1")?.status.rawValue ?? "-"): \(BudgetCircuitSuite.stop(c, "t1#1")?.outcome ?? "-")")
                for _ in 0..<2 { try later(300); _ = c.lampd(["round"]) }
                t.expectEqual([c.runs("t1"), BudgetCircuitSuite.units(c)], [3, 2], "the second ran nothing, the third is the last")
                t.expectEqual(try String(contentsOfFile: c.home + "/starts", encoding: .utf8), "x\n")
            }
        },
    ])

    /// A process of nothing but its lines.
    struct Feeder: TaskProcess {
        let feed: (@escaping (String) -> Bool) -> Void
        init(_ feed: @escaping (@escaping (String) -> Bool) -> Void) { self.feed = feed }
        func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
            feed(line)
            return TaskProcessOutput(status: 0, stdout: "", stderr: "")
        }
    }
    final class Spent: @unchecked Sendable {
        private let lock = NSLock()
        private var by: [Int]
        init(_ n: Int) { by = Array(repeating: 0, count: n) }
        func add(_ k: Int, _ n: Int) { lock.withLock { by[k] += n } }
        var total: Int { lock.withLock { by.reduce(0, +) } }
    }
}
