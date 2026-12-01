import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The brakes with real processes: a run stopped at its cap, its task put back,
/// gone on with once after a raise, and not when the person had stopped it.
enum BudgetCircuitSuite {

    /// Starts a role's task as the waker does: `systemd-run` (a script), `lampd task exec`, `claude` (a script).
    static func start(_ c: CostCircuit, _ id: String, project: String = "shop", role: String = "ceo") -> TaskExecutor.Outcome {
        let environment = ["HOME": c.home, ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin"]
        let executor = TaskExecutor(paths: c.paths, launcher: SystemdRunLauncher(tool: c.home + "/bin/systemd-run"), selfPath: c.binary, windows: { _ in .none }, environment: environment)
        return executor.start(TaskSpec(id: id, adapter: .claude, folder: c.folder, instructions: "Tidy."), origin: .person, team: .init(project: project, role: role), now: Date())
    }

    static func incident(_ c: CostCircuit) -> BudgetIncident? { (try? Store.open(c.paths).read { try BudgetBook($0).incidents(open: true).first { $0.threshold == .hard } }) ?? nil }
    static func cards(_ c: CostCircuit) -> [RegistroState.Entry] { RegistroStore(paths: c.paths).state().all.filter { $0.item.id.hasPrefix("budget-") && $0.item.kind == .onlyYou } }
    static func config(_ c: CostCircuit) { try? Data(#"{"executor":true,"registro":true}"#.utf8).write(to: URL(fileURLWithPath: c.paths.configFile)) }
    static func units(_ c: CostCircuit) -> Int { ((try? String(contentsOfFile: c.home + "/units", encoding: .utf8)) ?? "").split(separator: "\n").count }
    static func stop(_ c: CostCircuit, _ run: String) -> BudgetBook.StopRow? { (try? Store.open(c.paths).read { try BudgetBook($0).stops("run = ?", [.text(run)]).first }) ?? nil }

    /// A claude that passes the cap of 100 at its second message, and would go on for a minute.
    static func spender(_ c: CostCircuit, _ id: String = "m") {
        c.claude([CostCircuit.spent("\(id)1", 60), "sleep 0.2", CostCircuit.spent("\(id)2", 60), "echo $$ > \(c.home)/claude.pid",
                  "sleep 60", "touch \(c.home)/survived", CostCircuit.ended(500)].joined(separator: "\n"))
    }

    static func alive(_ c: CostCircuit) -> Bool {
        guard let pid = (try? String(contentsOfFile: c.home + "/claude.pid", encoding: .utf8)).flatMap({ Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }) else { return false }
        return kill(pid, 0) == 0
    }

    static let suite = TestSuite("lampd: the caps, with real processes", [

        TestCase("a run is stopped at its cap and its task put back; nothing else starts; an agent cannot raise; raised, it goes on once (E-B1, E-B3, budget-resume-continuation :135)") { t in
            // theirs: server/src/services/budget-resume-continuation.test.ts › dispatches the continuation through the real Retry path into a queued run
            CostCircuitSuite.with(t) { c in
                config(c)
                t.expectEqual(c.lampd(["budget", "set", "--scope", "role:shop/ceo", "--amount", "100", "--window", "lifetime"]).code, 0)
                spender(c)
                guard case .launched = start(c, "t1") else { return t.fail("not launched") }
                t.expect(c.ended("t1"), "stopped")
                t.expect(c.until { !alive(c) }, "its claude is gone")
                t.expectEqual(c.run("t1")?.endedAt.map { $0.timeIntervalSinceNow > -30 }, true)
                t.expect(c.until { c.task("t1")?.status == .suspended }, "put back: \(c.task("t1")?.status.rawValue ?? "-")")
                t.expectEqual(c.task("t1")?.reason, "stopped at its cap: 100 tokens over all its life, for shop/ceo")
                t.expect(c.until { stop(c, "t1#1")?.state == .settled }, "\(stop(c, "t1#1")?.state.rawValue ?? "-")")
                t.expectEqual(c.costs()?.total.input, 120, "what it spent is charged, once")
                t.expectEqual(cards(c).filter(\.isOpen).count, 1, "one card")

                // Nothing of that role starts; another's does.
                guard case .parked(let item, _) = start(c, "t2") else { return t.fail("t2 started") }
                t.expectEqual(item, cards(c).first?.item.id, "the same card")
                t.expectEqual(units(c), 1)
                c.claude(CostCircuit.ended(1))
                guard case .launched = start(c, "other", role: "cto") else { return t.fail("another role is held too") }
                t.expect(c.ended("other"), "ended")

                guard let hard = incident(c) else { return t.fail("no incident") }
                t.expectEqual(c.lampd(["round"]).code, 0)
                t.expectEqual([c.runs("t1"), c.runs("t2")], [1, 0], "before the raise nothing goes on")
                let agent = c.lampd(["budget", "raise", "--incident", hard.id, "--amount", "1000"], environment: ["CLAUDECODE": "1"])
                t.expect(agent.code == 1 && agent.err.contains("only the person may change a cap"), agent.err)
                let answer = c.lampd(["item", "answer", "--item", item, "--option", "raise:1000", "--device", "d"], environment: ["CLAUDECODE": "1"])
                t.expect(answer.code == 1 && answer.err.contains("only the person may answer for a cap"), answer.err)
                t.expectEqual(c.lampd(["budget", "raise", "--incident", hard.id, "--amount", "120"]).code, 1, "not past what was spent")
                t.expectEqual(c.lampd(["round"]).code, 0)
                t.expectEqual(c.runs("t1"), 1)

                let raised = c.lampd(["budget", "raise", "--incident", hard.id, "--amount", "1000"])
                t.expectEqual(raised.out, "1000 tokens over all its life, for shop/ceo; 2 tasks it stopped go on at the next round\n", raised.err)
                // Its role stands again first, in the keeper's passes; then it goes on.
                for _ in 0..<4 { t.expectEqual(c.lampd(["round"]).code, 0) }
                t.expectEqual(try Store.open(c.paths).read { try $0.get(Engine.Role.self, "shop/ceo") }.map { "\($0.state.rawValue) \($0.holds)" }, "ready []")
                t.expect(c.ended("t1", 2), "t1 went on")
                // One role, one run: it is queued behind.
                t.expect(c.until { _ = c.lampd(["round"]); return c.run("t2", 1)?.state.isEnded == true }, "t2, that had not started, did")
                t.expect(c.until { c.task("t1")?.status == .done }, "and ended well")
                for _ in 0..<2 { t.expectEqual(c.lampd(["round"]).code, 0) }
                t.expectEqual([c.runs("t1"), c.runs("t2")], [2, 1], "each once")
                t.expectEqual(cards(c).filter(\.isOpen).count, 0, "no card is left")
                t.expectNil(try? String(contentsOfFile: c.home + "/survived", encoding: .utf8))
            }
        },
        TestCase("the person stopped it, or paused the role: a raise does not start it again (T-B11, T-B13)") { t in
            CostCircuitSuite.with(t) { c in
                config(c)
                t.expectEqual(c.lampd(["budget", "set", "--scope", "project:shop", "--amount", "100"]).code, 0)
                spender(c)
                guard case .launched = start(c, "mine") else { return t.fail("not launched") }
                t.expect(c.ended("mine") && c.until { c.task("mine")?.status == .suspended }, "stopped")
                let store = try Store.open(c.paths)
                try store.write { tx in
                    guard var run = try tx.get(Engine.Run.self, "mine#1") else { return t.fail("no run") }
                    run.stopRequestedAt = tx.at; run.stopBy = "person"; run.stopSource = "terminal"
                    try tx.save(run)
                }
                guard case .parked = start(c, "held", role: "cto") else { return t.fail("held started") }
                var cto = Engine.Role(project: "shop", role: "cto", state: .paused, at: Date())
                cto.holds = [.manual]
                try store.write { try $0.insert(cto) }
                guard let hard = incident(c) else { return t.fail("no incident") }
                c.claude(CostCircuit.ended(1))
                t.expectEqual(c.lampd(["budget", "raise", "--incident", hard.id, "--amount", "5000"]).code, 0)
                for _ in 0..<2 { _ = c.lampd(["round"]) }
                t.expectEqual([c.runs("mine"), c.runs("held")], [1, 0], "neither")
                t.expectEqual(try store.read { try $0.get(Engine.Role.self, "shop/cto")?.holds }, [.manual], "the pause is the person's, and stands")
                cto.holds = []; cto.state = .ready
                try store.write { try $0.save(cto) }
                for _ in 0..<2 { _ = c.lampd(["round"]) }
                t.expect(c.ended("held"), "the pause lifted by the person, it goes on")
                t.expectEqual(c.runs("mine"), 1, "what they stopped stays stopped")
            }
        },
        TestCase("the cap reached between the start and the process: the process is never started, and the task waits (E-B1, the last look)") { t in
            CostCircuitSuite.with(t) { c in
                config(c)
                _ = c.lampd(["budget", "set", "--scope", "role:shop/ceo", "--amount", "100", "--window", "lifetime"])
                c.claude("touch \(c.home)/ran\n" + CostCircuit.ended(1))
                _ = FileManager.default.createFile(atPath: c.home + "/wait", contents: nil)
                guard case .launched = start(c, "t1") else { return t.fail("not launched") }
                try Store.open(c.paths).write { tx in
                    let receipt = CostReceipt(complete: true, billing: .meteredApi, model: "m", tokens: TaskTokens(input: 100), microUsd: 0)
                    let scope = CostLedger.Scope(project: "shop", role: "ceo", account: "a", source: "import")
                    _ = try CostLedger(tx: tx).insert(CostLedger.event(receipt.shares[0], of: receipt, scope: scope, key: "x", supersedes: nil, occurredAt: tx.at, at: tx.at), receipt: receipt, scope: scope)
                }
                try FileManager.default.removeItem(atPath: c.home + "/wait")
                t.expect(c.ended("t1"), "it ended")
                t.expect(c.until { c.task("t1")?.status == .suspended }, "and waits")
                t.expect(!FileManager.default.fileExists(atPath: c.home + "/ran"), "claude never ran")
                t.expectEqual([c.run("t1")?.errorCode, c.run("t1")?.stopBy], ["budget", "budget"], "seen before anything of it was made ready")
                guard let hard = incident(c) else { return t.fail("no incident") }
                _ = c.lampd(["budget", "raise", "--incident", hard.id, "--amount", "1000"])
                for _ in 0..<4 { _ = c.lampd(["round"]) }
                t.expect(c.ended("t1", 2), "raised, it runs")
                t.expect(FileManager.default.fileExists(atPath: c.home + "/ran"), "now")
            }
        },
        TestCase("another's spending reaches the cap: a run that talks stops at its next line, one that is silent has its unit stopped") { t in
            CostCircuitSuite.with(t) { c in
                config(c)
                _ = c.lampd(["budget", "set", "--scope", "machine", "--amount", "100", "--window", "lifetime"])
                c.claude([CostCircuit.spent("q1", 1), "echo $$ > \(c.home)/claude.pid", "sleep 60", "touch \(c.home)/survived"].joined(separator: "\n"))
                guard case .launched = start(c, "silent") else { return t.fail("not launched") }
                t.expect(c.until { FileManager.default.fileExists(atPath: c.home + "/claude.pid") }, "it runs")
                c.claude((["touch \(c.home)/talking", CostCircuit.spent("t0", 1)] + (0..<400).map { CostCircuit.spent("t", $0 % 2) + "\nsleep 0.1" }).joined(separator: "\n"))
                let talks = start(c, "talks", role: "cto")
                guard case .launched = talks else { return t.fail("not launched: \(talks)") }
                // Its agent, and not its claim: the next one is written over the same file.
                t.expect(c.until { FileManager.default.fileExists(atPath: c.home + "/talking") }, "it runs too")
                c.claude([CostCircuit.spent("b1", 200), "sleep 60"].joined(separator: "\n"))
                let big = start(c, "big", role: "cfo")
                guard case .launched = big else { return t.fail("not launched: \(big) \(try Store.open(c.paths).read { tx in try BudgetBook(tx).policies().map { try BudgetBook(tx).observe($0) } })") }
                t.expect(c.ended("big") && c.ended("talks"), "the one that passed it, and the one that talks")
                t.expectEqual(c.run("silent")?.state.isLive, true, "nothing told the silent one yet")
                try Store.open(c.paths).write { try $0.query("UPDATE budgetStops SET updatedAt = '2020-01-01T00:00:00.000Z' WHERE run = 'silent#1'") }
                _ = c.lampd(["round"])
                t.expect(c.until { !alive(c) }, "its unit was stopped")
                let said = (try? String(contentsOfFile: c.home + "/systemctl", encoding: .utf8)) ?? ""
                t.expect(said.contains("--user stop --no-block lampboard-task-silent.service"), said)
                // Delivered, or its end already told: how soon the unit says it is the machine's load.
                t.expect([.delivered, .settled].contains(stop(c, "silent#1")?.state), "\(stop(c, "silent#1")?.state.rawValue ?? "-")")
            }
        },
    ])
}
