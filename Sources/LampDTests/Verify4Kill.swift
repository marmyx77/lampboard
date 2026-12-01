import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit
#if canImport(Glibc)
import Glibc
#endif

enum Verify4Kill {
    static func ready(_ t: Assertions, _ c: CostCircuit) -> Bool {
        BudgetCircuitSuite.config(c)
        _ = c.lampd(["budget", "set", "--scope", "project:shop", "--amount", "100", "--window", "lifetime"])
        BudgetCircuitSuite.spender(c)
        guard case .launched = BudgetCircuitSuite.start(c, "t1") else { t.fail("not launched"); return false }
        guard c.until(60, { c.run("t1")?.state.isEnded == true && c.task("t1")?.status == .suspended }) else { t.fail("not stopped"); return false }
        guard let hard = BudgetCircuitSuite.incident(c) else { t.fail("no incident"); return false }
        _ = c.lampd(["budget", "raise", "--incident", hard.id, "--amount", "9000"])
        c.claude("echo x >> \(c.home)/starts\n" + CostCircuit.ended(1))
        return true
    }
    static func starts(_ c: CostCircuit) -> Int { ((try? String(contentsOfFile: c.home + "/starts", encoding: .utf8)) ?? "").split(separator: "\n").count }

    static let suite = TestSuite("VERIFY4 kill", [
        TestCase("K1 lampd round killed -9 at any moment after a raise; real time, 5 minutes of rounds: once") { t in
            var cs: [CostCircuit] = []
            for _ in 0..<18 { if let c = CostCircuit.make(t) { if ready(t, c) { cs.append(c) } else { c.remove() } } }
            // how long a round takes here
            let probe = Process(); probe.executableURL = URL(fileURLWithPath: cs[0].binary); probe.arguments = ["version"]; try? probe.run(); probe.waitUntilExit()
            var at: [Int] = []
            for (k, c) in cs.enumerated() {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: c.binary); p.arguments = ["round"]
                p.environment = ["HOME": c.home, "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin", "LAMPD_CLAUDE_ENGINE": "cli", "LAMPD_SYSTEMD_RUN": c.home + "/bin/systemd-run", "LAMPD_SYSTEMCTL": c.home + "/bin/systemctl", "TZ": "UTC"]
                p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                try? p.run()
                let ms = 10 + k * 14; at.append(ms)
                usleep(UInt32(ms * 1000)); kill(p.processIdentifier, SIGKILL); p.waitUntilExit()
            }
            let after = cs.map { c in "\(c.runs("t1"))/\(c.run("t1", 2)?.state.rawValue ?? "-")" }
            print("K1 just after", zip(at, after).map { "\($0)ms:\($1)" })
            let end = Date().addingTimeInterval(330)
            while Date() < end {
                for c in cs { _ = c.lampd(["round"]) }
                sleep(15)
                if cs.allSatisfy({ starts($0) >= 1 && $0.task("t1")?.status == .done }) && Date().timeIntervalSince(end) > -200 { break }
            }
            let got = cs.map(starts)
            print("K1 claude ran", zip(at, got).map { "\($0)ms:\($1)" }, "\n   claims", cs.map { BudgetCircuitSuite.stop($0, "t1#1").map { "\($0.claim) \($0.attempts) \($0.outcome ?? "-")" } ?? "-" })
            t.expectEqual(got, cs.map { _ in 1 })
            for c in cs { c.remove() }
        },
        TestCase("R3b ten runs let go together under a cap of 1000, 50 tokens every 50 ms each") { t in
            for round in 0..<2 {
                CostCircuitSuite.with(t) { c in
                    BudgetCircuitSuite.config(c)
                    _ = c.lampd(["budget", "set", "--scope", "project:shop", "--amount", "1000", "--window", "lifetime"])
                    c.claude((0..<60).map { CostCircuit.spent("m-\($0)", 50) + "; sleep 0.05" }.joined(separator: "\n") + "\n" + CostCircuit.ended(3000))
                    _ = FileManager.default.createFile(atPath: c.home + "/wait", contents: nil)
                    for k in 0..<10 { _ = BudgetCircuitSuite.start(c, "r\(k)", role: "w\(k)") }
                    try FileManager.default.removeItem(atPath: c.home + "/wait")
                    for k in 0..<10 { _ = c.until(90) { c.run("r\(k)").map { $0.state.isEnded } ?? true } }
                    for _ in 0..<2 { _ = c.lampd(["round"]) }
                    let load = (try? String(contentsOfFile: "/proc/loadavg", encoding: .utf8)) ?? ""
                    print("R3b", round, "ledger", c.costs()?.total.tokens ?? -1, "units", BudgetCircuitSuite.units(c), "load", load.prefix(5), (0..<10).map { c.run("r\($0)")?.state.rawValue ?? "-" })
                }
            }
        },
        TestCase("K3 real: a hold for each start, the dispatcher dead before its unit") { t in
            CostCircuitSuite.with(t) { c in
                BudgetCircuitSuite.config(c)
                _ = c.lampd(["budget", "set", "--scope", "project:shop", "--amount", "1000", "--window", "lifetime", "--reserve", "800"])
                c.claude([CostCircuit.spent("m1", 1200), "sleep 60"].joined(separator: "\n"))
                guard case .launched = BudgetCircuitSuite.start(c, "t1") else { return t.fail("not launched") }
                t.expect(c.until(60) { c.run("t1")?.state.isEnded == true && c.task("t1")?.status == .suspended }, "stopped")
                guard let hard = BudgetCircuitSuite.incident(c) else { return t.fail("no incident") }
                _ = c.lampd(["budget", "raise", "--incident", hard.id, "--amount", "2300"])
                c.claude("echo x >> \(c.home)/starts\n" + CostCircuit.ended(1))
                let launcher = c.home + "/bin/systemd-run", whole = try String(contentsOfFile: launcher, encoding: .utf8)
                try "#!/bin/bash\nkill -9 $PPID\n".write(toFile: launcher, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher)
                _ = c.lampd(["round"])
                print("K3 dead:", c.run("t1", 2)?.state.rawValue ?? "-")
                try whole.write(toFile: launcher, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher)
                for _ in 0..<8 {
                    try Store.open(c.paths).write { tx in
                        let then = EngineRowCodec.stamp(Date().addingTimeInterval(-300))
                        try tx.query("UPDATE budgetStops SET claimedAt = ? WHERE claimedAt IS NOT NULL", [.text(then)])
                        try tx.query("UPDATE runs SET updatedAt = ? WHERE state = 'launching'", [.text(then)])
                    }
                    _ = c.lampd(["round"])
                }
                _ = c.until(10) { starts(c) > 0 }
                print("K3", BudgetCircuitSuite.stop(c, "t1#1").map { "\($0.claim) \($0.attempts) \($0.outcome ?? "-")" } ?? "-", "ran", starts(c), c.lampd(["budget", "list"]).out)
                t.expectEqual(starts(c), 1)
            }
        },
        TestCase("K2 the unit was accepted and comes after it was declared lost: it does not run beside the new start") { t in
            CostCircuitSuite.with(t) { c in
                guard ready(t, c) else { return }
                _ = FileManager.default.createFile(atPath: c.home + "/wait", contents: nil)   // the unit is held by systemd
                // the dispatcher dies right after systemd-run took the unit
                let launcher = c.home + "/bin/systemd-run"
                let whole = try String(contentsOfFile: launcher, encoding: .utf8)
                try (whole + "\nkill -9 $PPID\n").write(toFile: launcher, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher)
                _ = c.lampd(["round"])
                try whole.write(toFile: launcher, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher)
                print("K2 after the death", c.run("t1", 2)?.state.rawValue ?? "-", BudgetCircuitSuite.units(c))
                for _ in 0..<3 {
                    try Store.open(c.paths).write { tx in
                        let then = EngineRowCodec.stamp(Date().addingTimeInterval(-300))
                        try tx.query("UPDATE budgetStops SET claimedAt = ? WHERE claimedAt IS NOT NULL", [.text(then)])
                        try tx.query("UPDATE runs SET updatedAt = ? WHERE state = 'launching'", [.text(then)])
                    }
                    _ = c.lampd(["round"])
                }
                print("K2 two units waiting", (1...c.runs("t1")).map { c.run("t1", $0)?.state.rawValue ?? "-" })
                try FileManager.default.removeItem(atPath: c.home + "/wait")
                _ = c.until(20) { c.task("t1")?.status == .done }
                usleep(2_000_000)
                print("K2", (1...c.runs("t1")).map { c.run("t1", $0)?.state.rawValue ?? "-" }, "claude ran", starts(c))
                t.expectEqual(starts(c), 1)
            }
        },
    ])
}
