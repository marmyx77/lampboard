import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// One reading of what was spent: the team's page, the report and the cap say one figure.
enum SpendOneSuite {
    typealias Bench = BudgetBookSuite.Bench
    typealias L = CostLedgerSuite
    static func with(_ t: Assertions, _ body: (Bench) throws -> Void) { BudgetBookSuite.with(t, body) }

    static let suite = TestSuite("lampd: one figure of what was spent", [

        TestCase("the team's page and `lampd costs` cannot differ: 40 worlds of runs, conversations, late receipts, hellos and clocks") { t in
            for seed in 1...40 {
                with(t) { b in
                    var r = SplitMix(seed: UInt64(seed))
                    let roles = ["ceo", "cto", "qa"], now = b.clock.now
                    for i in 0..<30 {
                        let role = roles[Int(r.next() % 3)], at = now.addingTimeInterval(-Double(r.next() % (10 * 86_400)) + 3600)
                        let tokens = TaskTokens(input: Int(r.next() % 900), cacheWrite: Int(r.next() % 90), cacheRead: Int(r.next() % 9000), output: Int(r.next() % 500), calls: 1 + Int(r.next() % 4))
                        switch r.next() % 4 {
                        case 0, 1:
                            let said: TaskTokens? = r.next() % 4 == 0 ? nil : tokens
                            _ = try L.seed(b.store, "r\(i)", state: r.next() % 3 == 0 ? .failed : .succeeded, role: role, started: at - 60, ended: at, tokens: said)
                            if r.next() % 2 == 0 { try L.result(b.p, "r\(i)", models: [("a", 10 + i, 0.1), ("b", 20, 0.2)]) }
                        case 2: try b.charge("c\(i)", tokens.total, at: at, role: role)
                        default:
                            var hello = HelloCosts(paths: b.p, windows: { _, _ in nil })
                            hello.open = { _ in b.store }
                            var config = ProbeConfig(agent: .claude, folder: "/w/shop"); config.project = "shop"; config.role = role
                            guard case .begun(let id) = hello.begin(config) else { return t.fail("refused") }
                            if r.next() % 3 > 0 { try hello.end(id, config, ProbeOutput(exitCode: 0, stdout: HelloSpendSuite.said(Int(r.next() % 300)))) }
                        }
                    }
                    if seed % 5 != 0 { _ = try RunCosts(paths: b.p).settleAll() }
                    let page = TeamSpend.measures(paths: b.p, project: "shop", now: now)
                    let out = CostsCommand.run(["period": "7d", "by": "role", "project": "shop"], flags: ["json"], paths: b.p, zone: .current, now: now)
                    let report = try? JSONSerialization.jsonObject(with: Data(out.text.utf8)) as? [String: Any]
                    var said: [String: Int] = [:]
                    for row in report?["rows"] as? [[String: Any]] ?? [] {
                        guard let key = row["key"] as? String, let sums = row["totals"] as? [String: Any] else { continue }
                        func n(_ k: String) -> Int { (sums[k] as? NSNumber)?.intValue ?? 0 }
                        let total = n("input") + n("cacheWrite") + n("output")  // the headline, the cache read apart (row 37)
                        if n("events") > 0 { said[String(key.dropFirst("shop/".count))] = total }
                    }
                    t.expect(!said.isEmpty, "a report: \(out.text.prefix(120))")
                    t.expectEqual(page.filter { $0.value.tokens > 0 }.mapValues(\.tokens), said.filter { $0.value > 0 }, "world \(seed)")
                    for (role, measure) in page {
                        // And the cap over the role, over the same days, says the same figure, explained: what it
                        // counts, and beside it the role's test runs it does not count (J6), together the page's.
                        let policy = BudgetPolicy(id: "x", scope: .role("shop", role), metric: .tokens, window: .sevenDays, zone: "UTC", amount: 1)
                        let seen = try b.see { try $0.observe(policy) }
                        t.expectEqual(seen.ledger + seen.apart, measure.tokens, "world \(seed), the cap over \(role): \(seen.ledger) counted and \(seen.apart) apart")
                        let card = BudgetItems.item(id: "x", threshold: .soft, policy: policy, observed: seen, at: now)?.detail ?? ""
                        t.expect(card.contains("test runs") && card.contains("are not counted against this cap"), card)
                        if seen.apart > 0 { t.expect(card.contains(policy.said(seen.apart)), card) }
                        t.expect(measure.uncounted <= measure.runs, "\(measure)")
                    }
                }
            }
        },
    ])

    struct SplitMix {
        var seed: UInt64
        mutating func next() -> UInt64 {
            seed &+= 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}

extension BudgetBook {
    /// What a rolling cap counts and a report to now does not: dated after now (D256).
    func after(_ now: Date, _ role: String) throws -> Int {
        try tx.query("SELECT coalesce(sum(input + cacheWrite + cacheRead + output), 0) AS n FROM costEvents WHERE \(CostLedger.current) AND role = ? AND occurredAt > ?",
                     [.text(role), .text(EngineRowCodec.stamp(now))]).first?["n"]?.int ?? 0
    }
}
