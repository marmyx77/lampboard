import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The ledger's edges a verifier's faults lived on.
enum CostEdgeSuite {
    typealias L = CostLedgerSuite
    static let t0 = StoreChild.t0

    static let suite = TestSuite("lampd: the cost ledger's edges", [

        TestCase("a row with a failure and no cost is a lower bound; with neither result nor failure it is whole") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                var failed = try L.seed(store, "failed", state: .failed, tokens: TaskTokens(input: 5))
                failed.failure = TaskFailure(category: .other, detail: "x")
                let row = failed
                try store.write { try $0.save(row) }
                try L.seed(store, "fine", tokens: TaskTokens(input: 5))
                _ = try RunCosts(paths: p).settleAll()
                t.expectEqual([try L.standing(store, "failed#1"), try L.standing(store, "fine#1")], ["partial", "settled"])
            }
        },
        TestCase("a lower bound that turns out to be the whole says so, with the same counters") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try L.seed(store, "r", state: .unknown, ended: nil)
                try L.checkpoint(p, "r", tokens: 40)
                _ = try RunCosts(paths: p).settleAll()
                t.expectEqual(try L.total(store).partial, 1)
                try L.write(p, "task-results/r-1.json", ["id": "r", "tokens": ["input": 40], "run": ["usageComplete": true, "model": "m"]])
                _ = try RunCosts(paths: p).settleAll()
                let sum = try L.total(store)
                t.expectEqual([sum.partial, sum.input, sum.events], [0, 40, 1])
            }
        },
        TestCase("a chain three long has one end: what it says last; its keys are its own whatever its model is called") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try L.seed(store, "r", state: .failed)
                func part(_ n: Int, _ seq: Int) throws {
                    try store.write { tx in
                        let said = CostReceipt(complete: false, provider: "p", biller: "p", billing: .meteredApi, model: "mixed", tokens: TaskTokens(input: n * 3),
                                               split: [.init(model: "a~b", tokens: TaskTokens(input: n), microUsd: n), .init(model: "~", tokens: TaskTokens(input: n * 2), microUsd: n)])
                        _ = try RunCosts(paths: p).keep(said, run: "r#1", source: "s", seq: seq, tx: tx)
                    }
                    _ = try RunCosts(paths: p).settle(run: "r#1", store: store)
                }
                for (i, n) in [1, 10, 100, 1000].enumerated() { try part(n, i + 1) }
                t.expectEqual(try L.report(store, .model).mapValues(\.input), ["a~b": 1000, "~": 2000])
                t.expectEqual(try L.rows(store).map(\.idempotencyKey).filter { $0.hasPrefix("run:r#1:a~b") }, ["run:r#1:a~b", "run:r#1:a~b~2", "run:r#1:a~b~3", "run:r#1:a~b~4"])
                let tip = try store.read { try CostLedger(tx: $0).tip("run:r#1:a~b") }
                t.expectEqual(tip?.event.input, 1000, "the last of four")
                // A message three times grown.
                for n in [1, 2, 3, 4] {
                    let m = TranscriptCosts.Message(id: "m", session: "s", at: t0, model: "x", tokens: TaskTokens(input: n), headless: false)
                    _ = try store.write { try TranscriptCosts.count(m, scope: .init(project: "shop", account: "a", kind: .conversation, source: "transcript"), tx: $0) }
                }
                t.expectEqual(try L.report(store, .kind)["conversation"]?.input, 4)
            }
        },
        TestCase("a run with no project or role of its own has its execution's") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try L.seed(store, "r")
                try store.write { try $0.query("UPDATE runs SET project = NULL, role = NULL") }
                try L.result(p, "r", models: [("a", 10, 1)])
                _ = try RunCosts(paths: p).settleAll()
                t.expectEqual(try L.rows(store).map { [$0.project, $0.role] }, [["shop", "ceo"]])
            }
        },
        TestCase("the provider and who bills it are two groupings") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try L.seed(store, "r")
                try L.write(p, "task-results/r-1.json", ["id": "r", "tokens": ["input": 4], "costUsd": 1, "run": ["usageComplete": true, "model": "m", "billing": ["provider": "anthropic", "biller": "aws_bedrock", "kind": "metered_api"]]])
                _ = try RunCosts(paths: p).settleAll()
                t.expectEqual(try L.report(store, .biller).keys.sorted(), ["aws_bedrock"])
                t.expectEqual(try L.report(store, .provider).keys.sorted(), ["anthropic"])
            }
        },
        TestCase("the gaps: more runs than a page says so; a role sees its own; a role nothing is known of is on its line, not at zero") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                for i in 0...CostQuality.page { try L.seed(store, "r\(i)", state: .failed, role: i == 0 ? "cto" : "ceo") }
                _ = try RunCosts(paths: p).settleAll()
                func gaps(_ f: CostReports.Filter = .init()) throws -> CostQuality { try store.read { try CostReports($0).quality(CostRange(allTime: true), f, now: t0) } }
                t.expectEqual([try gaps().runs.count, try gaps(.init(role: "cto")).runs.count, try gaps(.init(role: "ceo")).runs.count], [25, 1, 25])
                t.expectEqual([try gaps().moreRuns, try gaps(.init(role: "ceo")).moreRuns], [true, false])
                let roles = try L.report(store, .role)
                t.expectEqual([roles["shop/cto"]?.unseen, roles["shop/ceo"]?.unseen], [1, 25])
                t.expectEqual(roles["shop/cto"]?.owedWords, "not known (1 run nothing is known of)")
                for by in [CostGrouping.project, .account, .item, .kind] { t.expectEqual(try L.report(store, by).values.reduce(0) { $0 + $1.unseen }, 26, by.rawValue) }
                t.expectEqual(CostsCommand.lines(try gaps()).filter { $0.contains("more runs") }.count, 1)
            }
        },
        TestCase("a yearly fee's month is rounded, and a card counts its own dates") { t in
            t.expectEqual([CostAccounts.monthly("1.000007", yearly: true), CostAccounts.monthly("0.000006", yearly: true), CostAccounts.monthly("0.000005", yearly: true)], [83_334, 1, 0])
            BudgetBookSuite.with(t) { b in
                try b.store.write { _ = try CostAccounts.set($0, account: "a", billing: .meteredApi, plan: nil, monthlyMicro: 1, currency: nil, closed: nil, by: "person") }
                try b.charge("in", 10, micro: 1, account: "a"); try b.charge("out", 100, micro: 1, at: t0.addingTimeInterval(-100), account: "a")
                let cards = try b.see { try CostAccounts.cards($0.tx, CostRange(from: t0.addingTimeInterval(-1), to: t0)) }
                t.expectEqual(cards.map(\.totals.input), [10])
            }
        },
        TestCase("an API error's record is no call, whatever model it names") { t in
            let good = L.line("m1", at: t0, input: 5)
            let bad = good.replacingOccurrences(of: "\"type\":\"assistant\"", with: "\"isApiErrorMessage\":true,\"type\":\"assistant\"")
            t.expectNotNil(TranscriptCosts.message(Data(good.utf8), session: "s"))
            t.expectNil(TranscriptCosts.message(Data(bad.utf8), session: "s"))
        },
        TestCase("a reading kept by a clock that has since gone back is not fresh") { t in
            let p = ExecutorSuite.home()
            let now = Date()
            try? FileManager.default.createDirectory(atPath: p.stateDirectory, withIntermediateDirectories: true)
            ExecutorWindows.save(.read(session: .init(percent: 41, resetsAt: nil), week: nil), at: now, to: ExecutorWindows.file(p, account: "claude:kept"))
            t.expectEqual(ExecutorWindows.read(paths: p, name: "n", account: "claude:kept", configDir: nil, now: now), .read(session: .init(percent: 41, resetsAt: nil), week: nil), "a fresh one is")
            ExecutorWindows.save(.read(session: .init(percent: 41, resetsAt: nil), week: nil), at: now.addingTimeInterval(3600), to: ExecutorWindows.file(p, account: "claude:default"))
            let bin = CostAccountSuite.curl(p, [:])
            let before = ProcessInfo.processInfo.environment["PATH"] ?? ""
            setenv("PATH", "\(bin):\(before)", 1)
            defer { setenv("PATH", before, 1) }
            t.expectEqual(ExecutorWindows.read(paths: p, name: "n", account: "claude:default", configDir: nil, now: now), .unknown)
        },
        TestCase("what a copied transcript had counted as nobody's is given back when the session turns out to be a run's") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                let own = L.line("h", session: "s9", at: t0, input: 9, entry: "sdk-cli")
                L.transcript(p, [own], session: "a-copy")
                let late = t0 + TranscriptCosts.unclaimedAfter + 10
                t.expectEqual(try L.scan(p, now: late), 1)
                t.expectEqual(try L.total(store).input, 9, "counted as nobody's, two hours on")
                try L.seed(store, "r", session: "s9")
                try L.result(p, "r", models: [("a", 9, 1)])
                _ = try RunCosts(paths: p).settleAll()
                L.transcript(p, [own], session: "s9")
                _ = try L.scan(p, now: late + 10)
                t.expectEqual(try L.total(store).input, 9, "and the run's receipt has it: once")
                _ = try L.scan(p, now: late + 99_999)
                t.expectEqual(try L.total(store).input, 9)
                // Its own session, known late: the same.
                L.transcript(p, [L.line("k", session: "s8", at: t0, input: 70, entry: "sdk-cli")], session: "s8")
                _ = try L.scan(p, now: late + 100_000)
                t.expectEqual(try L.total(store).input, 79)
                try L.seed(store, "q", session: "s8")
                try L.result(p, "q", models: [("a", 70, 1)])
                _ = try RunCosts(paths: p).settleAll()
                _ = try L.scan(p, now: late + 100_010)
                t.expectEqual(try L.total(store).input, 79)
            }
        },
        TestCase("a record that does not say how it was made: a run's while one of its session goes, or may; the person's outside of it") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try L.seed(store, "r", session: "s1", started: t0, ended: t0 + 60)
                try L.result(p, "r", models: [("a", 10, 1)])
                _ = try RunCosts(paths: p).settleAll()
                L.transcript(p, [L.line("in", at: t0 + 10, input: 10, entry: nil), L.line("after", at: t0 + 600, input: 100, entry: nil), L.line("before", at: t0 - 600, input: 1000, entry: nil)])
                _ = try L.scan(p)
                t.expectEqual(try L.report(store, .kind).mapValues(\.input), ["work": 10, "conversation": 1100])
                try L.seed(store, "live", state: .running, started: t0 + 1000, ended: nil)
                L.transcript(p, [L.line("may", session: "s2", at: t0 + 1100, input: 7, entry: nil)], session: "s2")
                _ = try L.scan(p, now: t0 + 1200)
                t.expectEqual(try L.total(store).input, 1110, "it may be the live run's: not counted yet")
                try store.write { try $0.query("UPDATE runs SET state = 'succeeded', session = 'else', endedAt = ? WHERE id = 'live#1'", [.text(L.stamp(t0 + 1300))]) }
                _ = try L.scan(p, now: t0 + 1100 + TranscriptCosts.unclaimedAfter)
                t.expectEqual(try L.total(store).input, 1117, "it was nobody's")
            }
        },
        TestCase("an item's cost with a run nothing is known of says so, in words and in JSON") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try L.seed(store, "lost", state: .unknown, item: "i1", ended: nil)
                _ = try RunCosts(paths: p).settleAll()
                let said = CostsCommand.run(["item": "i1"], flags: [], paths: p, zone: .current, now: t0)
                t.expect(said.text.hasSuffix("tokens not known (1 run nothing is known of); owed not known (1 run nothing is known of)"), said.text)
                let json = CostsCommand.run(["item": "i1"], flags: ["json"], paths: p, zone: .current, now: t0).text
                t.expect(json.contains(#""owedMicroUsd":null"#) && json.contains(#""unseen":1"#), json)
            }
        },
    ])
}
