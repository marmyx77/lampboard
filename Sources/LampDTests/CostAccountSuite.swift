import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// An account's plan and fee beside what went through it, and its own windows.
enum CostAccountSuite {
    static let utc = TimeZone(identifier: "UTC")!
    static func with(_ t: Assertions, _ body: (BudgetBookSuite.Bench) throws -> Void) { BudgetBookSuite.with(t, body) }

    static func refused(_ body: () throws -> Void) -> String? { do { try body(); return nil } catch { return "\(error)" } }

    /// A `curl` that answers by the token it was given on its standard input, and says what it was asked.
    static func curl(_ p: LampDPaths, _ answers: [String: Int]) -> String {
        let bin = p.home + "/bin"
        try? FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
        var body = "in=$(cat)\necho \"$*\" >> \"\(p.home)/asked\"\n"
        for (token, percent) in answers.sorted(by: { $0.key < $1.key }) {
            body += "case \"$in\" in *\(token)*) case \"$in$*\" in *profile*) printf '%s\\n200' '{\"account\":{\"email\":\"a@example.com\",\"uuid\":\"u-\(token)\"}}';; *) printf '%s\\n200' '{\"limits\":[{\"kind\":\"session\",\"percent\":\(percent),\"resets_at\":\"2027-01-15T12:00:00Z\"},{\"kind\":\"weekly_all\",\"percent\":7,\"resets_at\":null}]}';; esac;; esac\n"
        }
        _ = TaskRunnerSuite.script(in: bin, "curl", body)
        return bin
    }

    static let suite = TestSuite("lampd: accounts, their fees and their windows", [

        TestCase("subscriptions :192 :227 :372 a fee is kept through use and no use, its history never rewritten; only the current one is shown") { t in
            // theirs: server/src/__tests__/subscriptions.test.ts › durable subscription reporting › keeps fixed fees through zero-use periods and disconnection; preserves price history and currency
            // theirs: server/src/__tests__/subscriptions.test.ts › durable subscription reporting › records detected plan changes without rewriting earlier prices or treating an unknown tier as zero
            // theirs: server/src/__tests__/subscriptions.test.ts › durable subscription reporting › reports only current prices while preserving accumulated revisions for auditing
            with(t) { b in
                try b.store.write { tx in
                    t.expectEqual(refused { try CostAccounts.set(tx, account: "claude:default", billing: nil, plan: nil, monthlyMicro: nil, currency: nil, closed: nil, by: "person") }, "a new account needs how it is billed")
                    let first = try CostAccounts.set(tx, account: "claude:default", billing: .subscriptionIncluded, plan: "max", monthlyMicro: nil, currency: nil, closed: nil, by: "person")
                    t.expectEqual([first.monthlyMicro == nil, first.fee == "its fee is not known", first.currency == "USD"], [true, true, true])
                    let priced = try CostAccounts.set(tx, account: "claude:default", billing: nil, plan: nil, monthlyMicro: 100_000_000, currency: "EUR", closed: nil, by: "person")
                    t.expectEqual([priced.plan, priced.fee], ["max", "100.00 EUR a month"])
                    t.expectEqual(refused { try CostAccounts.set(tx, account: "claude:default", billing: nil, plan: nil, monthlyMicro: nil, currency: "USD", closed: nil, by: "person") }, "another currency needs its amount")
                    t.expectEqual(refused { try CostAccounts.set(tx, account: "claude:default", billing: nil, plan: "pro", monthlyMicro: 1, currency: nil, closed: nil, expected: 1, by: "person") }, "it was changed since: look again")
                    t.expectEqual(refused { try CostAccounts.set(tx, account: "claude:default", billing: nil, plan: nil, monthlyMicro: 1, currency: "euro", closed: nil, by: "person") }, "a currency is three letters, like USD")
                    try CostAccounts.set(tx, account: "claude:default", billing: nil, plan: "max 20x", monthlyMicro: 200_000_000, currency: nil, closed: true, expected: 2, by: "person")
                }
                let cards = try b.see { try CostAccounts.cards($0.tx, CostRange(allTime: true)) }
                t.expectEqual(cards.map(\.account.fee), ["200.00 EUR a month"])
                t.expectEqual([cards[0].revisions, cards[0].account.revision], [3, 3])
                t.expectEqual([cards[0].account.closed, cards[0].totals == CostTotals()], [true, true], "with no use it is still paid")
                let history = try b.see { try $0.tx.query("SELECT monthlyMicro, plan FROM costAccountRevisions ORDER BY revision") }
                t.expectEqual(history.map { $0["monthlyMicro"]?.int }, [nil, 100_000_000, 200_000_000])
                t.expectNotNil(StoreSuite.error { try b.store.write { try $0.query("UPDATE costAccountRevisions SET monthlyMicro = 0") } }, "what it was is not rewritten")
                t.expectNotNil(StoreSuite.error { try b.store.write { try $0.query("DELETE FROM costAccountRevisions") } }, "nor deleted")
            }
        },
        TestCase("subscriptions :420 what went through an account beside its fee: plan, overage, api and the rest apart, the four counters apart") { t in
            // theirs: server/src/__tests__/subscriptions.test.ts › durable subscription reporting › separates API, subscriptions, overages and other billing with exclusive cache counters
            with(t) { b in
                try b.store.write { _ = try CostAccounts.set($0, account: "a", billing: .subscriptionIncluded, plan: nil, monthlyMicro: 5, currency: nil, closed: nil, by: "person") }
                for (i, (billing, micro)) in [(Engine.BillingType.subscriptionIncluded, 100), (.subscriptionOverage, 20), (.meteredApi, 3), (.credits, 1), (.fixed, 5000), (.unknown, 40)].enumerated() {
                    try b.charge("e\(i)", 10, micro: micro, account: "a", billing: billing)
                }
                try b.charge("other", 10, micro: 9, account: "b")
                guard let card = try b.see({ try CostAccounts.cards($0.tx, CostRange(allTime: true)) }).first else { return t.fail("no card") }
                t.expectEqual([card.totals.owedMicroUsd, card.totals.includedMicroUsd, card.totals.events, card.totals.unknownBilling], [64, 100, 6, 1])
            }
        },
        TestCase("subscriptions :78 a yearly price is its exact month; the verb is the person's") { t in
            // theirs: server/src/__tests__/subscriptions.test.ts › subscription identity and price rules › keeps ambiguous tiers unknown and uses exact monthly equivalents
            t.expectEqual([CostAccounts.monthly("1200", yearly: true), CostAccounts.monthly("100", yearly: false), CostAccounts.monthly("100", yearly: true), CostAccounts.monthly("0", yearly: false)], [100_000_000, 100_000_000, 8_333_333, 0])
            t.expectNil(CostAccounts.monthly("a lot", yearly: false))
            with(t) { b in
                func run(_ o: [String: String], agent: Bool = false, flags: Set<String> = []) -> CostsCommand.Output {
                    CostAccounts.run(o, flags: flags, paths: b.p, zone: utc, notPerson: { agent ? "only the person may \($0)" : nil })
                }
                t.expectEqual(run(["set": "a", "billing": "metered_api"], agent: true).code, 1)
                t.expectEqual(try b.see { try CostAccounts.all($0.tx).count }, 0)
                t.expectEqual(run(["set": "a", "billing": "subscription_included", "price": "1200"], flags: ["yearly"]).text, "a: subscription_included, 100.00 USD a month")
                t.expectEqual([run(["set": "a", "billing": "free"]).code, run(["set": "a", "price": "x"]).code, run(["set": "a", "closed": "maybe"]).code], [2, 2, 2])
                t.expect(run([:]).text.hasPrefix("a: subscription_included, 100.00 USD a month; 0 tokens"), run([:]).text)
            }
        },
        TestCase("a second account's windows are read with its own sign-in, kept apart; nobody else's are taken for its (E-L6, company-quota-windows :73 :100)") { t in
            // theirs: server/src/__tests__/company-quota-windows.test.ts › connected account quotas › uses the selected account without invoking a local CLI or fallback login
            // theirs: server/src/__tests__/company-quota-windows.test.ts › connected account quotas › keeps two accounts for the same provider separate
            with(t) { b in
                let p = b.p
                let bin = curl(p, ["TOKEN-DEFAULT": 11, "TOKEN-WORK": 88])
                let work = p.home + "/.claude-work"
                for (folder, token) in [(p.home + "/.claude", "TOKEN-DEFAULT"), (work, "TOKEN-WORK")] {
                    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                    try Data(#"{"claudeAiOauth":{"accessToken":"\#(token)"}}"#.utf8).write(to: URL(fileURLWithPath: folder + "/.credentials.json"))
                }
                let before = ProcessInfo.processInfo.environment["PATH"] ?? ""
                setenv("PATH", "\(bin):\(before)", 1)
                defer { setenv("PATH", before, 1) }
                let now = Date()
                func read(_ account: String, _ dir: String?) -> Int? {
                    if case .read(let session, _) = ExecutorWindows.read(paths: p, name: "node", account: account, configDir: dir, now: now) { return session?.percent }
                    return nil
                }
                t.expectEqual(read("claude:default", nil), 11)
                t.expectEqual(read("claude:.claude-work", work), 88)
                t.expectEqual(read("claude:default", nil), 11, "neither takes the other's place")
                let cached = BudgetWindows.cached(p, now: { now })
                t.expectEqual([cached("claude:default", .fiveHours)?.percent, cached("claude:.claude-work", .fiveHours)?.percent], [11, 88])
                let spec = TaskSpec(id: "t", adapter: .claude, folder: "/srv/shop", instructions: "x", configDir: work)
                t.expectEqual(ExecutorWindows.reader(paths: p, name: "node")(spec), .read(session: .init(percent: 88, resetsAt: ISO8601DateFormatter().date(from: "2027-01-15T12:00:00Z")), week: .init(percent: 7, resetsAt: nil)))
                t.expectNil(read("claude:gone", p.home + "/.claude-gone"), "a folder with no sign-in is unknown, and no other's")
                try FileManager.default.removeItem(atPath: p.home + "/.claude/.credentials.json")
                try FileManager.default.removeItem(atPath: ExecutorWindows.file(p, account: "claude:default"))
                t.expectNil(read("claude:default", nil))
                let asked = (try? String(contentsOfFile: p.home + "/asked", encoding: .utf8)) ?? ""
                t.expect(!asked.contains("TOKEN"), "no token on a command line: \(asked)")
                for file in (try? FileManager.default.contentsOfDirectory(atPath: p.stateDirectory)) ?? [] where file.hasPrefix("executor-windows") {
                    let text = (try? String(contentsOfFile: p.stateDirectory + "/" + file, encoding: .utf8)) ?? ""
                    t.expect(!text.contains("TOKEN") && !text.contains("@"), "\(file): the percentages alone")
                }
            }
        },
        TestCase("hosted accounts' figures are never the machine's own: signed out is unknown") { t in
            let only = RemoteAllowanceScript.reports(in: ["hosted": [["limits": ["limits": [["kind": "session", "percent": 3]]]]]], host: "n")
            t.expectEqual(only.count, 1, "it is told, as another account's")
            with(t) { b in
                let p = b.p
                let bin = curl(p, ["sk-ant-hosted-1": 3])
                let before = ProcessInfo.processInfo.environment["PATH"] ?? ""
                setenv("PATH", "\(bin):\(before)", 1)
                defer { setenv("PATH", before, 1) }
                // A process of the Claude application's, with its token in its environment.
                let hosted = Process()
                hosted.executableURL = URL(fileURLWithPath: "/bin/sleep")
                hosted.arguments = ["30"]
                hosted.environment = [HostedCredentials.entrypointVariable: "claude-desktop", HostedCredentials.tokenVariable: "sk-ant-hosted-1"]
                try hosted.run()
                defer { hosted.terminate() }
                let reading = LampDUsage.read(paths: p, name: "n")
                t.expect(reading.own == nil, "nothing of its own")
                t.expectEqual(reading.reports.map { $0.limits.limits.first?.percent }, [3], "the hosted one was seen")
                t.expectEqual(ExecutorWindows.read(paths: p, name: "n", account: "claude:default", configDir: nil), .unknown)
                t.expectEqual(LampDUsage.read(paths: p, name: "n", configDir: p.home + "/.claude-work").reports.count, 0, "of another account's folder nothing hosted is told")
            }
        },
    ])
}
