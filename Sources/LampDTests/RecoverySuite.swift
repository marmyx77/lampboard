import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// Work that has no one to take it on, with the real `lampd`, a systemd of scripts and an
/// agent that is a process: broken on purpose, then looked at.
enum RecoverySuite {

    static let project = EngineCircuitSuite.project

    static func with(_ t: Assertions, _ body: (CostCircuit) throws -> Void) { EngineCircuitSuite.with(t, body) }

    static func sql(_ c: CostCircuit, _ words: String, _ values: [SQLValue] = []) { _ = try? Store.open(c.paths).write { try $0.query(words, values) } }
    static func ago(_ seconds: TimeInterval) -> SQLValue { .text(EngineRowCodec.stamp(Date().addingTimeInterval(-seconds))) }

    static let start = TestSuite("lampd: a start cut short", [

        TestCase("a cap raised, and lampd killed -9 between the run's row and systemd-run: looked at while its start may be under way the claim waits, and it goes on once") { t in
            with(t) { c in
                t.expectEqual(c.lampd(["budget", "set", "--scope", "role:\(project)/qa", "--amount", "100", "--window", "lifetime"]).code, 0)
                BudgetCircuitSuite.spender(c)
                guard case .launched = BudgetCircuitSuite.start(c, "t1", project: project, role: "qa"), c.ended("t1"), c.until(20, { BudgetCircuitSuite.stop(c, "t1#1")?.state == .settled }),
                      let hard = BudgetCircuitSuite.incident(c) else { return t.fail("not stopped at its cap") }
                c.claude(CostCircuit.ended(1))
                // systemd-run kills the one that asks it, and starts nothing: it is dead between its row and its unit.
                let tool = c.home + "/bin/systemd-run", real = try String(contentsOfFile: tool, encoding: .utf8)
                _ = TaskRunnerSuite.script(in: c.home + "/bin", "systemd-run", "kill -9 $PPID; exit 1")
                t.expectEqual(c.lampd(["budget", "raise", "--incident", hard.id, "--amount", "1000"]).code, 0)
                // Its role stands again in steps.
                t.expect(c.until(60) { c.lampd(["round"]); return c.run("t1", 2) != nil }, "no second run")
                t.expectEqual(c.run("t1", 2)?.state, .launching, "its row, and no unit")
                t.expectEqual(BudgetCircuitSuite.stop(c, "t1#1")?.claim, .pending)
                try Data(real.utf8).write(to: URL(fileURLWithPath: tool))
                chmod(tool, 0o755)
                // The claim is stale, and the start may still be under way.
                sql(c, "UPDATE budgetStops SET claimedAt = ?", [ago(BudgetStop.claimStale + 5)])
                c.lampd(["round"])
                t.expectEqual(BudgetCircuitSuite.stop(c, "t1#1").map { "\($0.claim.rawValue) \($0.outcome ?? "-")" }, "pending a start of it is under way", "not closed as work that went on")
                // Past any launch: proven never to have been.
                sql(c, "UPDATE runs SET updatedAt = ? WHERE id = 't1#2'", [ago(TaskExecutor.launchLost + 5)])
                c.lampd(["round"])
                t.expectEqual(c.run("t1", 2).map { "\($0.state.rawValue) \($0.errorCode ?? "-")" }, "failed never_started")
                t.expect(c.until(30) { c.lampd(["round"]); return c.run("t1", 3)?.state.isEnded == true }, "it goes on: \(BudgetCircuitSuite.stop(c, "t1#1")?.outcome ?? "-")")
                c.lampd(["round"])
                t.expectEqual([c.runs("t1"), BudgetCircuitSuite.units(c)], [3, 2], "once")
                t.expectEqual(BudgetCircuitSuite.stop(c, "t1#1")?.claim, .filed)
            }
        },
    ])
}
