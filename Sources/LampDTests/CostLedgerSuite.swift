import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// The ledger on a real store: a run charged once whatever says it and however
/// often, the conversations of a team counted from their transcripts, the sums.
enum CostLedgerSuite {

    static let t0 = StoreChild.t0

    static func stamp(_ date: Date) -> String { EngineRowCodec.stamp(date) }

    /// A run that ended, of a role of a team.
    @discardableResult
    static func seed(_ store: Store, _ id: String, state: RunState = .succeeded, project: String? = "shop", role: String? = "ceo", item: String? = nil,
                     account: String = "claude:default", session: String? = nil, started: Date? = t0, ended: Date? = t0 + 60, n: Int = 1,
                     tokens: TaskTokens? = nil, workStarted: Bool? = nil) throws -> Engine.Run {
        var run = Engine.Run(execution: id, n: n, project: project, role: role, state: state, unit: "u", account: account, at: started ?? t0)
        run.startedAt = started; run.endedAt = ended; run.session = session; run.tokens = tokens; run.workStarted = workStarted
        run.updatedAt = ended ?? t0
        let row = run
        try store.write { tx in
            if try tx.get(Engine.Execution.self, id) == nil {
                var spec = StoreChild.spec(id)
                // One that is there: a task whose folder is gone does not start again.
                spec.folder = NSTemporaryDirectory()
                var execution = Engine.Execution(id: id, origin: "auto", status: "done", spec: spec, createdAt: t0, updatedAt: t0)
                execution.item = item; execution.project = project; execution.role = role
                try tx.insert(execution)
            }
            try tx.insert(row)
        }
        return row
    }

    /// The kept result of a run, as lane 1 writes it.
    static func result(_ p: LampDPaths, _ id: String, n: Int = 1, models: [(String, Int, Double)] = [], tokens: Int? = nil, cost: Double? = nil,
                       kind: String? = "api", complete: Bool = true, failed: Bool = false) throws {
        let total = tokens ?? models.reduce(0) { $0 + $1.1 }
        var run: [String: Any] = ["usageComplete": complete, "model": models.count == 1 ? models[0].0 : "mixed"]
        if let kind { run["billing"] = ["provider": "anthropic", "biller": "anthropic", "kind": kind] }
        if !models.isEmpty { run["receipts"] = models.map { ["model": $0.0, "tokens": ["input": $0.1], "costUsd": $0.2] as [String: Any] } }
        var object: [String: Any] = ["id": id, "tokens": ["input": total, "calls": 1], "run": run]
        if let cost = cost ?? (models.isEmpty ? nil : models.reduce(0) { $0 + $1.2 }) { object["costUsd"] = cost }
        if failed { object["failure"] = ["category": "other", "detail": "x"] }
        try write(p, "task-results/\(id)-\(n).json", object)
    }

    static func checkpoint(_ p: LampDPaths, _ id: String, n: Int = 1, tokens: Int, at: Date = t0 + 30, session: String? = nil) throws {
        var object: [String: Any] = ["tokens": ["input": tokens], "model": "m", "complete": false, "at": ISO8601DateFormatter().string(from: at), "costUsd": 9]
        if let session { object["session"] = session }
        try write(p, "task-usage/\(id)-\(n).json", object)
    }

    static func write(_ p: LampDPaths, _ name: String, _ object: [String: Any]) throws {
        let path = p.stateDirectory + "/" + name
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: object).write(to: URL(fileURLWithPath: path))
    }

    static func total(_ store: Store, _ filter: CostReports.Filter = .init(), _ range: CostRange = CostRange(allTime: true)) throws -> CostTotals {
        try store.read { try CostReports($0).total(range, filter) }
    }

    static func report(_ store: Store, _ by: CostGrouping, _ filter: CostReports.Filter = .init()) throws -> [String: CostTotals] {
        let rows = try store.read { try CostReports($0).report(CostRange(allTime: true), by: by, filter, zone: .current) }.rows
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.key + ($0.model.map { "|\($0)" } ?? ""), $0.totals) })
    }

    static func standing(_ store: Store, _ run: String) throws -> String? {
        try store.read { try $0.query("SELECT state FROM costRuns WHERE run = ?", [.text(run)]).first?["state"]?.text }
    }

    static func rows(_ store: Store) throws -> [Engine.CostEvent] { try store.read { try $0.all(Engine.CostEvent.self, order: "rowid") } }

    static func account(_ store: Store, _ account: String, _ billing: String) throws {
        try store.write {
            try $0.query("""
            INSERT INTO costAccounts (account, provider, billing, currency, revision, updatedBy, createdAt, updatedAt) VALUES (?, 'anthropic', ?, 'USD', 1, 'person', ?, ?)
            ON CONFLICT (account) DO UPDATE SET billing = excluded.billing
            """, [.text(account), .text(billing), .text(stamp(t0)), .text(stamp(t0))])
        }
    }

    // MARK: transcripts

    static func line(_ id: String?, session: String = "s1", at: Date, input: Int = 10, write: Int = 0, read: Int = 0, output: Int = 1, model: String = "claude-sonnet-5",
                     entry: String? = "cli", cwd: String = "/srv/shop", side: Bool = false, uuid: String = UUID().uuidString) -> String {
        var message: [String: Any] = ["model": model, "usage": ["input_tokens": input, "cache_creation_input_tokens": write, "cache_read_input_tokens": read, "output_tokens": output]]
        if let id { message["id"] = id }
        var record: [String: Any] = ["type": "assistant", "sessionId": session, "timestamp": stamp(at), "cwd": cwd, "isSidechain": side, "uuid": uuid, "message": message]
        if let entry { record["entrypoint"] = entry }
        return String(decoding: (try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }

    static func transcript(_ p: LampDPaths, _ lines: [String], session: String = "s1", folder: String = "/srv/shop", claude: String? = nil, append: Bool = false, newline: Bool = true) {
        let path = "\(claude ?? p.claudeDirectory)/projects/\(TranscriptCosts.folderName(folder))/\(session).jsonl"
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let text = lines.joined(separator: "\n") + (newline ? "\n" : "")
        let before = append ? (FileManager.default.contents(atPath: path) ?? Data()) : Data()
        try? (before + Data(text.utf8)).write(to: URL(fileURLWithPath: path))
    }

    static func teams(director: String? = nil, session: String? = nil, folder: String? = "/srv/shop", configDir: String? = nil) -> TeamsConfig {
        TeamsConfig(projects: ["shop": .init(mode: .org, director: director, directorSession: session, folder: folder, configDir: configDir)])
    }

    static func scan(_ p: LampDPaths, _ teams: TeamsConfig = teams(), now: Date = t0 + 3600) throws -> Int { try TranscriptCosts(paths: p).scan(teams: teams, now: now) }

    static let suite = TestSuite("lampd: the cost ledger", [

        // MARK: a run

        TestCase("a run of two models is two events that sum to it; settled again, with the same receipt, nothing more (T-K01, E-B4)") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                // Its row says the sum too: its kept result says more, and is what counts.
                try seed(store, "r", item: "i1", tokens: TaskTokens(input: 30))
                try result(p, "r", models: [("a", 10, 0.2), ("b", 20, 0.3)])
                t.expectEqual(try RunCosts(paths: p).settleAll(), ["r#1"])
                for _ in 0..<3 { t.expectEqual(try RunCosts(paths: p).settle(run: "r#1"), false) }
                t.expectEqual(try RunCosts(paths: p).settleAll(), [], "settled: not looked at again")
                let events = try rows(store)
                t.expectEqual(events.map(\.model), ["a", "b"])
                t.expectEqual(events.map(\.microUsd), [200_000, 300_000])
                t.expectEqual(events.map(\.idempotencyKey), ["run:r#1:a", "run:r#1:b"])
                guard let first = events.first else { return }
                t.expectEqual([first.run, first.execution, first.item, first.project, first.role, first.account, first.provider, first.biller, first.source],
                              ["r#1", "r", "i1", "shop", "ceo", "claude:default", "anthropic", "anthropic", "run"])
                t.expectEqual([first.billing == .meteredApi, first.state == .reported], [true, true])
                t.expectEqual(first.occurredAt, t0 + 60, "when it ended")
                t.expectEqual(try standing(store, "r#1"), "settled")
                t.expectEqual(try store.read { try RunCosts.receipts("r#1", tx: $0) }.count, 1)
                t.expectEqual(try total(store).owedMicroUsd, 500_000)
                t.expectEqual(try report(store, .roleModel).keys.sorted(), ["shop/ceo|a", "shop/ceo|b"])
            }
        },
        TestCase("the same key with another receipt is refused and said; nothing is written over (costs.ts, 409)") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                let run = try seed(store, "r")
                func event(_ input: Int) -> Engine.CostEvent {
                    RunCosts.forEnd(run: run, execution: nil, receipt: CostReceipt(complete: true, billing: .meteredApi, model: "a", tokens: TaskTokens(input: input), microUsd: 5),
                                    endedAt: t0 + 60, now: t0)[0]
                }
                try store.write { tx in
                    t.expectEqual(try tx.insertOnce(event(1), unique: ["idempotencyKey"], same: ["receiptHash"]), .inserted)
                    if case .same = try tx.insertOnce(event(1), unique: ["idempotencyKey"], same: ["receiptHash"]) {} else { t.fail("the same again is no harm") }
                    if case .conflict = try tx.insertOnce(event(2), unique: ["idempotencyKey"], same: ["receiptHash"]) {} else { t.fail("another under the key is a conflict") }
                }
                t.expectEqual(try rows(store).map(\.input), [1])
                var later = event(1)
                later.createdAt = t0 + 500; later.occurredAt = t0 + 500
                t.expectEqual(CostLedger.hash(later), event(1).receiptHash, "the times are not what it says")
                let changes: [(String, (inout Engine.CostEvent) -> Void)] = [
                    ("run", { $0.run = "x" }), ("item", { $0.item = "x" }), ("project", { $0.project = "x" }), ("role", { $0.role = "x" }), ("goal", { $0.goal = "x" }),
                    ("account", { $0.account = "x" }), ("provider", { $0.provider = "x" }), ("biller", { $0.biller = "x" }), ("billing", { $0.billing = .credits }),
                    ("state", { $0.state = .estimated }), ("model", { $0.model = "x" }), ("write", { $0.cacheWrite = 1 }), ("read", { $0.cacheRead = 1 }),
                    ("output", { $0.output = 1 }), ("money", { $0.microUsd = nil }), ("execution", { $0.execution = nil }), ("request", { $0.providerRequest = "x" }),
                ]
                for (name, change) in changes {
                    var other = event(1)
                    change(&other)
                    t.expect(CostLedger.hash(other) != event(1).receiptHash, name)
                }
            }
        },
        TestCase("the events a run's end writes with it are the ones settling would write (the seam with lane 2)") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try seed(store, "r", state: .settling, ended: nil)
                try result(p, "r", models: [("a", 10, 0.2), ("b", 20, 0.3)])
                guard let data = FileManager.default.contents(atPath: p.stateDirectory + "/task-results/r-1.json"), let receipt = RunReceiptReading.result(data, account: nil),
                      let run = try store.read({ try $0.get(Engine.Run.self, "r#1") }) else { return t.fail("no run") }
                var end = RunEnd(run: "r#1", event: .succeed, by: "exec")
                end.costs = RunCosts.forEnd(run: run, execution: try store.read { try $0.get(Engine.Execution.self, "r") }, receipt: receipt, endedAt: t0 + 60, now: t0 + 60)
                t.expect(try store.end(end).won != nil, "ended")
                let before = try rows(store)
                t.expectEqual(before.count, 2)
                _ = try RunCosts(paths: p).settleAll()
                t.expectEqual(try rows(store), before, "settling adds nothing")
                t.expectEqual(try standing(store, "r#1"), "settled")
            }
        },
        TestCase("a killed run is a lower bound from its checkpoint; the whole, read later, corrects it once (E-B4's broken run)") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try seed(store, "r", state: .unknown, ended: nil)
                try checkpoint(p, "r", tokens: 40)
                t.expectEqual(try RunCosts(paths: p).settleAll(), ["r#1"])
                t.expectEqual(try standing(store, "r#1"), "partial")
                var sum = try total(store)
                t.expectEqual([sum.input, sum.partial, sum.owedMicroUsd, sum.unpriced, sum.unknownBilling], [40, 1, 0, 1, 1], "a checkpoint's dollars are not the run's")
                try checkpoint(p, "r", tokens: 55, at: t0 + 20)
                _ = try RunCosts(paths: p).settleAll()
                t.expectEqual(try total(store).input, 55, "its clock went back, its count did not")
                try checkpoint(p, "r", tokens: 50, at: t0 + 90)
                _ = try RunCosts(paths: p).settleAll()
                t.expectEqual(try total(store).input, 55, "less is no correction")
                // It is proven ended much later: what it took is still when it took it.
                try store.write { _ = try $0.move(Engine.Run.self, "r#1", seen: .unknown, event: .fail, by: "test") { $0.endedAt = t0 + 5000 } }
                try result(p, "r", models: [("a", 60, 0.2), ("b", 20, 0.3)])
                _ = try RunCosts(paths: p).settleAll()
                for _ in 0..<2 { t.expectEqual(try RunCosts(paths: p).settle(run: "r#1"), false) }
                sum = try total(store)
                t.expectEqual([sum.input, sum.events, sum.owedMicroUsd, sum.partial, sum.unpriced], [80, 2, 500_000, 0, 0])
                t.expectEqual(try standing(store, "r#1"), "settled")
                t.expectEqual(Set(try report(store, .model).keys), ["a", "b"], "«m» gave way to the models it was")
                t.expectEqual(Set(try rows(store).map(\.occurredAt)).count, 1, "what it took is when it took it")
            }
        },
        TestCase("run-cost-accounting :295 a run on a plan that left no receipt stays in the plan, and stays a lower bound") { t in
            // theirs: server/src/services/run-cost-accounting.test.ts › preserves included subscription cost policy while legacy usage remains explicitly incomplete
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try account(store, "claude:default", "subscription_included")
                try seed(store, "r", state: .unknown, ended: nil)
                try checkpoint(p, "r", tokens: 40)
                _ = try RunCosts(paths: p).settleAll()
                let sum = try total(store)
                t.expectEqual([sum.owedMicroUsd, sum.unpriced, sum.unknownBilling, sum.partial, sum.unvalued], [0, 0, 0, 1, 1])
                t.expectEqual(try rows(store).map(\.billing), [.subscriptionIncluded])
                t.expectEqual(try rows(store).map(\.microUsd), [nil], "not known is not zero")
            }
        },
        TestCase("a correction adds its difference once: more tokens, then another price, then the same again (run-cost-accounting :526, cost-data-quality :192)") { t in
            // theirs: server/src/services/run-cost-accounting.test.ts › never counts money twice when late growth and a price correction combine
            // theirs: server/src/__tests__/cost-data-quality.test.ts › actionable cost data quality › exposes acknowledged late receipt debt through existing run and retry metadata
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try seed(store, "r")
                func say(_ seq: Int, _ usd: Double, _ input: Int, biller: String = "x", source: String = "late") throws -> Int {
                    try store.write {
                        _ = try RunCosts(paths: p).keep(CostReceipt(complete: true, provider: "x", biller: biller, billing: .meteredApi, model: "a", tokens: TaskTokens(input: input),
                                                                    microUsd: CostReceipt.micro(usd)), run: "r#1", source: source, seq: seq, tx: $0)
                    }
                    _ = try RunCosts(paths: p).settle(run: "r#1")
                    return try total(store).owedMicroUsd
                }
                t.expectEqual(try say(1, 1, 100), 1_000_000)
                t.expectEqual(try say(2, 1.2, 120), 1_200_000)
                t.expectEqual(try say(3, 1.3, 120), 1_300_000)
                t.expectEqual(try say(4, 1.5, 140), 1_500_000)
                t.expectEqual(try say(4, 1.5, 140), 1_500_000)
                t.expectEqual(try say(2, 1.2, 120), 1_500_000)
                let events = try rows(store)
                t.expectEqual(events.map(\.idempotencyKey), ["run:r#1:a", "run:r#1:a~2", "run:r#1:a~3", "run:r#1:a~4"])
                t.expectEqual(events.map(\.supersedes), [nil, "run:r#1:a", "run:r#1:a~2", "run:r#1:a~3"])
                t.expectEqual(try total(store).events, 1)
                t.expectEqual(try say(5, 9, 150, biller: "y"), 1_500_000, "another biller is a debt")
                t.expectEqual(try standing(store, "r#1"), "debt")
                t.expectEqual(try store.read { try $0.query("SELECT id FROM costReceipts WHERE debt = 1").count }, 1)
                let gaps = try store.read { try CostReports($0).quality(CostRange(allTime: true), now: t0) }.runs
                t.expectEqual(gaps.map(\.reason), [.retryable], "said, with «count again»")
                t.expectEqual(try say(4, 99, 999), 1_500_000, "the same number saying something else is kept, and charged by nobody")
                t.expectEqual(try store.read { try $0.query("SELECT id FROM costReceipts WHERE debt = 1").count }, 2)
                t.expectEqual(try say(6, 1.6, 160), 1_600_000, "and the next true one still counts")
                t.expectEqual(try standing(store, "r#1"), "debt", "what is owed an explanation stays said")
                t.expectNotNil(StoreSuite.error { try store.write { try $0.query("DELETE FROM costReceipts") } }, "a receipt is never deleted")
                t.expectNotNil(StoreSuite.error { try store.write { try $0.query("UPDATE costReceipts SET receipt = '{}'") } }, "nor changed")
            }
        },
        TestCase("a run that reached no provider owes nothing; one that says nothing waits, and is never a zero (cost-data-quality :138 :230)") { t in
            // theirs: server/src/__tests__/cost-data-quality.test.ts › actionable cost data quality › changes waiting copy at fifteen minutes without settling or mutating the run
            // theirs: server/src/__tests__/cost-data-quality.test.ts › actionable cost data quality › retry cannot invent a missing receipt; a late receipt is recorded exactly once
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try seed(store, "refused", state: .failed, started: nil)
                try seed(store, "proof", state: .failed, workStarted: false)
                try seed(store, "silent", state: .failed)
                try result(p, "silent", complete: false, failed: true)
                try seed(store, "lost", state: .unknown, ended: nil)
                try seed(store, "unsure", state: .unknown, started: nil, ended: nil)
                try seed(store, "live", state: .running, ended: nil)
                try checkpoint(p, "live", tokens: 5)
                _ = try RunCosts(paths: p).settleAll()
                t.expectEqual(try ["refused", "proof", "silent", "lost", "unsure", "live"].map { try standing(store, $0 + "#1") ?? "-" }, ["none", "none", "waiting", "waiting", "none", "-"], "unsure: lost before its unit started, it ran nothing")
                t.expectEqual(try rows(store).count, 0)
                let now = t0 + 60 + CostQuality.receiptWait - 1
                func gaps(_ now: Date) throws -> [CostQuality.Gap] {
                    let quality = try store.read { try CostReports($0).quality(CostRange(allTime: true), now: now) }
                    return quality.runs
                }
                t.expectEqual(try gaps(now).first { $0.id == "silent#1" }?.reason, .waitingForReceipt)
                t.expectEqual(try gaps(now + 1).first { $0.id == "silent#1" }?.reason, .receiptUnavailable, "fifteen minutes, and it is only a word (cost-data-quality :138)")
                t.expectEqual(try standing(store, "silent#1"), "waiting")
                let r = try store.read { try CostReports($0).report(CostRange(allTime: true), by: nil, zone: .current) }
                t.expectEqual([r.waitingRuns, r.debts], [2, 0])
                t.expect(!r.isComplete, "said not to be the whole")
                // cost-data-quality :230: looking again invents nothing; the late receipt is recorded once.
                t.expectEqual(try RunCosts(paths: p).settleAll(), [])
                try result(p, "silent", models: [("a", 12, 0.21)])
                t.expectEqual(try RunCosts(paths: p).settleAll(), ["silent#1"])
                t.expectEqual(try RunCosts(paths: p).settleAll(), [])
                t.expectEqual(try rows(store).map(\.microUsd), [210_000])
            }
        },
        TestCase("a plan's dollars are what it is worth and nobody is owed them; an unpriced one is never free (T-K06, costs-service :442 :486)") { t in
            // theirs: server/src/__tests__/costs-service.test.ts › cost routes › persists unpriced token usage without inflating monthly spend
            // theirs: server/src/__tests__/costs-service.test.ts › cost routes › marks metered usage with no known price as unpriced in the agent, model and project reports
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try seed(store, "plan"); try result(p, "plan", models: [("a", 10, 4)], kind: "subscription")
                try seed(store, "worth"); try result(p, "worth", models: [], tokens: 1_000_000, kind: "subscription")
                try seed(store, "api"); try result(p, "api", models: [("a", 10, 1.37)])
                try seed(store, "noprice", role: "cto"); try result(p, "noprice", tokens: 7)
                try seed(store, "nobody"); try result(p, "nobody", models: [("a", 10, 0.5)], kind: nil)
                _ = try RunCosts(paths: p).settleAll()
                let sum = try total(store)
                t.expectEqual([sum.owedMicroUsd, sum.includedMicroUsd, sum.unpriced, sum.unvalued, sum.unknownBilling, sum.events], [1_870_000, 4_000_000, 1, 1, 1, 5])
                t.expectEqual(sum.owedWords, "at least $1.87 (1 with no price)")
                let roles = try report(store, .role)
                t.expectEqual(roles["shop/cto"]?.unpriced, 1)
                t.expectEqual(roles["shop/cto"]?.owedWords, "not known (1 with no price)")
                t.expectEqual(roles["shop/ceo"]?.unpriced, 0)
                t.expectEqual(try report(store, .project)["shop"], sum)
                t.expectEqual(try report(store, .biller).mapValues(\.events), ["anthropic": 4, "unknown": 1])
            }
        },
        TestCase("what the person registered of an account is how its silent runs are billed; unregistered is unknown") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try account(store, "claude:work", "subscription_included")
                try seed(store, "a", account: "claude:work"); try result(p, "a", models: [("claude-sonnet-5", 10, 4)], kind: nil)
                try seed(store, "b", account: "claude:other"); try result(p, "b", models: [("claude-sonnet-5", 10, 4)], kind: nil)
                _ = try RunCosts(paths: p).settleAll()
                t.expectEqual(try rows(store).sorted { $0.id < $1.id }.map(\.billing), [.subscriptionIncluded, .unknown])
                t.expectEqual(try report(store, .account).mapValues(\.owedMicroUsd), ["claude:work": 0, "claude:other": 4_000_000])
            }
        },
        TestCase("an older run with no kept result is charged from its row, once; the project comes from its execution") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try seed(store, "old", tokens: TaskTokens(input: 5, cacheWrite: 6, cacheRead: 7, output: 8))
                _ = try RunCosts(paths: p).settleAll()
                let sum = try total(store, .init(project: "shop", role: "ceo"))
                t.expectEqual([sum.input, sum.cacheWrite, sum.cacheRead, sum.output, sum.tokens], [5, 6, 7, 8, 19], "the four counters apart; the headline without the cache read (row 37)")
                t.expectEqual(try standing(store, "old#1"), "settled")
            }
        },
        TestCase("two runs that end in the same millisecond are two") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                for id in ["x", "y"] { try seed(store, id); try result(p, id, models: [("a", 10, 1)]) }
                _ = try RunCosts(paths: p).settleAll()
                t.expectEqual(try total(store).owedMicroUsd, 2_000_000)
                t.expectEqual(Set(try rows(store).map(\.occurredAt)).count, 1)
                let edge = CostRange(from: t0 + 60, to: t0 + 60)
                t.expectEqual(try total(store, .init(), edge).events, 2, "both ends are in it")
                t.expectEqual(try total(store, .init(), CostRange(from: t0 + 60.001, to: t0 + 61)).events, 0)
                t.expectEqual(try total(store, .init(), CostRange(from: t0, to: t0 + 59.999)).events, 0)
            }
        },

        // MARK: transcripts

        TestCase("a conversation the person had is counted from its transcript, a message once, whose it is and how it is billed") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try account(store, "claude:default", "subscription_included")
                transcript(p, [line("m1", at: t0, input: 10, write: 2, read: 3, output: 1), line("m1", at: t0, input: 10, write: 2, read: 3, output: 5),
                               line("m2", at: t0 + 1, input: 1_000_000, output: 0)])
                transcript(p, [line("s1-own", session: "agent", at: t0, input: 1)], session: "agent", folder: "/srv/shop")
                try FileManager.default.createDirectory(atPath: p.claudeDirectory + "/projects/-srv-shop/s1/subagents/workflows/w", withIntermediateDirectories: true)
                try Data((line("deep", at: t0, input: 100, side: true) + "\n").utf8).write(to: URL(fileURLWithPath: p.claudeDirectory + "/projects/-srv-shop/s1/subagents/workflows/w/a.jsonl"))
                t.expectEqual(try scan(p, teams(director: "ceo", session: "s1")), 4)
                let sum = try total(store)
                t.expectEqual([sum.input, sum.cacheWrite, sum.cacheRead, sum.output], [1_000_111, 2, 3, 7], "the sub-agents of sub-agents too")
                t.expectEqual(sum.owedMicroUsd, 0)
                let mine = try report(store, .role)
                t.expectEqual(mine["shop/ceo"]?.input, 1_000_110, "the director's own conversation is its role's")
                t.expectEqual(mine["shop"]?.input, 1, "another of the folder's is the project's, of no role")
                t.expectEqual(try rows(store).first { $0.id == "message:m2" }?.microUsd, 2_000_000, "what it is worth at the list")
                t.expectEqual(try report(store, .kind).keys.sorted(), ["conversation"])
                t.expectEqual(try scan(p, teams(director: "ceo", session: "s1")), 0, "read once")
            }
        },
        TestCase("only what is new is read; a half line waits; a message that grew is corrected by its difference") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                transcript(p, [line("m1", at: t0, input: 10, output: 1)])
                let late = line("m2", at: t0 + 1, input: 5)
                transcript(p, [String(late.prefix(40))], append: true, newline: false)
                t.expectEqual(try scan(p), 1)
                transcript(p, [String(late.dropFirst(40)), line("m1", at: t0, input: 10, output: 9), line("m1", at: t0, input: 4, output: 3)], append: true)
                t.expectEqual(try scan(p), 2)
                var sum = try total(store)
                t.expectEqual([sum.input, sum.output, sum.events], [15, 10, 2])
                t.expectEqual(try rows(store).map(\.idempotencyKey).sorted(), ["message:m1", "message:m1~2", "message:m2"])
                transcript(p, [line("m1", at: t0, input: 2, output: 2)], append: true)
                _ = try scan(p)
                sum = try total(store)
                t.expectEqual([sum.input, sum.output], [15, 10], "never lowered")
                let grown = TranscriptCosts.Message(id: "m2", session: "s1", at: t0 + 900, model: "claude-sonnet-5", tokens: TaskTokens(input: 50), headless: false)
                let other = CostLedger.Scope(project: "other", role: "cto", account: "claude:work", kind: .conversation, session: "s1", source: "transcript")
                try store.write { t.expectEqual(try TranscriptCosts.count(grown, scope: other, tx: $0), true) }
                let last = try rows(store).last
                t.expectEqual([last?.project, last?.role, last?.account], ["shop", nil, "claude:default"], "it keeps whose it was")
                t.expectEqual(last?.occurredAt, t0 + 1, "and when")
            }
        },
        TestCase("a transcript compacted, rewritten, copied to another session, cut short: nothing twice, nothing taken back") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                let all = (0..<30).map { line("m\($0)", at: t0 + Double($0), input: 1, uuid: "u\($0)") }
                transcript(p, all)
                t.expectEqual(try scan(p), 30)
                transcript(p, [#"{"type":"summary","summary":"compacted"}"#] + all.suffix(3) + [line("n1", at: t0 + 40, input: 1)])
                t.expectEqual(try scan(p), 1, "rewritten shorter")
                transcript(p, all.map { $0.replacingOccurrences(of: "cli", with: "vsc") } + [line("n2", at: t0 + 41, input: 1), line("n1", at: t0 + 40, input: 1)])
                t.expectEqual(try scan(p), 1, "rewritten longer, with another beginning")
                transcript(p, all + [line("n3", session: "copy", at: t0 + 42, input: 1)], session: "copy")
                t.expectEqual(try scan(p), 1, "a copy of it, gone on")
                t.expectEqual(try total(store).input, 33)
                transcript(p, [line(nil, at: t0 + 50, input: 7, uuid: "u-x"), line(nil, at: t0 + 50, input: 7, uuid: "u-y")], append: true)
                t.expectEqual(try scan(p), 2, "with no id each record is its own")
                transcript(p, [line(nil, at: t0 + 50, input: 7, uuid: "u-x")], session: "copy", append: true)
                t.expectEqual(try scan(p), 0, "and the same record elsewhere is the same")
            }
        },
        TestCase("a long transcript is read in pieces, a piece a round when there is no time, and whole in the end") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                transcript(p, (0..<9000).map { line("m\($0)", at: t0 + Double($0), input: 1) })
                var rounds = 0
                while try TranscriptCosts(paths: p).scan(teams: teams(), now: t0, within: 0.0001) > 0 { rounds += 1 }
                t.expect(rounds > 1, "in \(rounds) rounds")
                t.expectEqual(try total(store).input, 9000)
                transcript(p, [line("m1", at: t0, input: 1)] + (0..<9000).map { line("n\($0)", at: t0 + Double($0), input: 1) })
                t.expectEqual(try scan(p), 9000, "a line that straddles two pieces is read")
            }
        },
        TestCase("a run's own messages are in its receipt and are not counted beside it; the person's in the same session are") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try seed(store, "r", session: "s1")
                try result(p, "r", models: [("a", 100, 1)])
                transcript(p, [line("h1", at: t0 + 10, input: 60, entry: "sdk-cli"), line("h2", at: t0 + 20, input: 40, entry: "sdk-cli"),
                               line("p1", at: t0 + 30, input: 5, entry: "claude-vscode"), line("p2", at: t0 + 500, input: 6)])
                CostsCommand.round(paths: p, teams: teams(), now: t0 + 9000)
                let sum = try total(store)
                t.expectEqual([sum.input, sum.events], [111, 3])
                t.expectEqual(try report(store, .kind).mapValues(\.input), ["work": 100, "conversation": 11])
                t.expectEqual(try report(store, .role)["shop/ceo"]?.input, 111, "the person in the role's session is the role's")
                CostsCommand.round(paths: p, teams: teams(), now: t0 + 99_000)
                t.expectEqual(try total(store).input, 111)
            }
        },
        TestCase("a run that left nothing is charged what its transcript shows, once; two runs of one session divide it, the clock back or not") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try seed(store, "one", state: .unknown, session: "s1", started: t0, ended: nil)
                try seed(store, "two", state: .unknown, session: "s1", started: t0 + 100, ended: nil)
                transcript(p, [line("b", at: t0 - 50, input: 1, entry: "sdk-cli"), line("c", at: t0 + 10, input: 10, entry: "sdk-cli"),
                               line("d", at: t0 + 110, input: 100, model: "claude-opus-5-5", entry: "sdk-cli"), line("e", at: t0 + 120, input: 1000, entry: "sdk-cli")])
                CostsCommand.round(paths: p, teams: teams(), now: t0 + 9000)
                func of(_ run: String) throws -> Int {
                    let sum = try total(store, .init(run: run))
                    return sum.input
                }
                t.expectEqual([try of("one#1"), try of("two#1")], [11, 1100])
                t.expectEqual(try report(store, .model).mapValues(\.input), ["claude-sonnet-5": 1011, "claude-opus-5-5": 100])
                t.expectEqual(try standing(store, "two#1"), "partial")
                t.expectEqual(try total(store).partial, 3)
                transcript(p, [line("f", at: t0 + 130, input: 10_000, entry: "sdk-cli")], append: true)
                CostsCommand.round(paths: p, teams: teams(), now: t0 + 9100)
                CostsCommand.round(paths: p, teams: teams(), now: t0 + 9200)
                t.expectEqual([try of("one#1"), try of("two#1")], [11, 11_100], "what the transcript showed later, once")
                try result(p, "two", models: [("claude-sonnet-5", 11_150, 0.1)])
                CostsCommand.round(paths: p, teams: teams(), now: t0 + 9300)
                t.expectEqual(try of("two#1"), 11_150, "its result, found late, takes the place of all of it")
                t.expectEqual(try standing(store, "two#1"), "settled")
            }
        },
        TestCase("a headless conversation of nobody's is counted once no run can claim it; while one may, it waits") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try seed(store, "live", state: .running, ended: nil)
                transcript(p, [line("h", at: t0, input: 9, entry: "sdk-cli")])
                let late = t0 + TranscriptCosts.unclaimedAfter
                t.expectEqual(try scan(p, now: late + 10), 0, "a run is going: it may be its own")
                try store.write { _ = try $0.move(Engine.Run.self, "live#1", seen: .running, event: .interrupt, by: "test") }
                t.expectEqual(try scan(p, now: late - 1), 0)
                t.expectEqual(try scan(p, now: late), 1)
                t.expectEqual(try scan(p, now: late + 1), 0)
                t.expectEqual(try report(store, .kind).mapValues(\.input), ["headless": 9])
                transcript(p, [line("h", at: t0, input: 12, entry: "sdk-cli")], append: true)
                _ = try scan(p, now: late + 2)
                t.expectEqual(try total(store).input, 12)
            }
        },
        TestCase("another folder with the same name in Claude's, another account's folder, a record that is no message") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                transcript(p, [line("x", at: t0, input: 1, cwd: "/srv-shop")], session: "x", folder: "/srv/shop")
                transcript(p, [line("y", at: t0, input: 10, cwd: "/srv/shop/sub")], session: "y", folder: "/srv/shop/sub")
                transcript(p, [line("z", at: t0, input: 100, cwd: "/srv/shopping")], session: "z", folder: "/srv/shopping")
                transcript(p, [line("w", at: t0, input: 100, cwd: "/srv/shop-two")], session: "w", folder: "/srv/shop-two")
                t.expectEqual(try scan(p), 1)
                t.expectEqual(try total(store).input, 10, "the folder and what is under it, by the record's own folder")
                let other = p.home + "/.claude-work"
                transcript(p, [line("o", at: t0, input: 1000), #"{"type":"assistant","message":{"model":"<synthetic>","id":"q","usage":{"input_tokens":5}},"timestamp":"2027-01-15T08:00:00Z"}"#,
                                                   #"not json "usage""#, #"{"type":"user","message":{"usage":{}}}"#,
                                                   line("o2", at: t0, input: 1).replacingOccurrences(of: "\"timestamp\"", with: "\"when\"")], session: "o", claude: other)
                t.expectEqual(try scan(p, teams(configDir: other)), 1)
                t.expectEqual(try rows(store).last?.account, CostAccounts.claude(other))
            }
        },

        // MARK: sums

        TestCase("cost-data-quality :36 :108 :216 the gaps, bounded; the dates' ends are in; the system's own cost apart") { t in
            // theirs: server/src/__tests__/cost-data-quality.test.ts › actionable cost data quality › distinguishes billing, model and price gaps, excluding normal subscription/credit/fixed usage
            // theirs: server/src/__tests__/cost-data-quality.test.ts › actionable cost data quality › enforces company and period boundaries, including month-to-date and inclusive endpoints
            // theirs: server/src/__tests__/cost-data-quality.test.ts › actionable cost data quality › bounds each category independently and reports truncation
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try store.write { tx in
                    let ledger = CostLedger(tx: tx)
                    func put(_ id: String, _ billing: Engine.BillingType, _ micro: Int?, model: String = "m", at: Date = t0, kind: CostKind = .work, project: String = "shop", estimated: Bool = false) throws {
                        let receipt = CostReceipt(complete: true, provider: "x", biller: "x", billing: billing, model: model, tokens: TaskTokens(input: 1), microUsd: micro, estimated: estimated)
                        let scope = CostLedger.Scope(project: project, account: "a", kind: kind, source: "import")
                        _ = try ledger.insert(CostLedger.event(receipt.shares[0], of: receipt, scope: scope, key: id, supersedes: nil, occurredAt: at, at: t0), receipt: receipt, scope: scope)
                    }
                    try put("unknown", .unknown, 210_000); try put("nomodel", .meteredApi, nil, model: "unknown"); try put("noprice", .meteredApi, nil)
                    try put("plan", .subscriptionIncluded, nil); try put("credits", .credits, 0); try put("fixed", .fixed, nil); try put("est", .meteredApi, 30_000, estimated: true)
                    try put("hello", .meteredApi, 5, at: t0 + 1, kind: .hello, project: "other")
                    for i in 0..<30 { try put("old\(i)", .meteredApi, nil, at: t0 - 10_000 - Double(i), project: "past") }
                }
                func quality(_ f: CostReports.Filter = .init(), _ r: CostRange = CostRange(allTime: true)) throws -> CostQuality { try store.read { try CostReports($0).quality(r, f, now: t0) } }
                t.expectEqual(Dictionary(uniqueKeysWithValues: try quality(.init(project: "shop")).events.map { ($0.id, $0.reason) }),
                              ["unknown": .unknownBilling, "nomodel": .missingModel, "noprice": .missingPrice])
                let sum = try total(store, .init(project: "shop"))
                t.expectEqual([sum.owedMicroUsd, sum.unpriced, sum.estimated, sum.unknownBilling, sum.events, sum.unvalued], [240_000, 2, 1, 1, 7, 2])
                let past = try quality(.init(project: "past"))
                t.expectEqual(past.events.count, 25)
                t.expectEqual([past.moreEvents, past.moreRuns], [true, false])
                t.expectEqual(past.events.first?.at, t0 - 10_000)
                t.expectEqual(try quality(.init(), CostRange(from: t0, to: t0)).events.count, 3)
                t.expectEqual(try quality(.init(), CostRange(from: t0 - 10_029, to: t0 - 10_029)).events.map(\.id), ["old29"])
                t.expectEqual(try total(store, .init(system: true)).events, 1)
                t.expectEqual(try total(store, .init(system: false)).events, 37)
                t.expectEqual(try total(store, .init(account: "b")).events, 0)
            }
        },
        TestCase("costs-service :598 :751 an item and what came of it: tokens, money, runs and seconds, each run once") { t in
            // theirs: server/src/__tests__/costs-service.test.ts › cost routes › aggregates issue costs across recursive descendants only
            // theirs: server/src/__tests__/costs-service.test.ts › cost routes › aggregates run wall-clock duration across the recursive issue tree
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                try seed(store, "a", item: "root", started: t0, ended: t0 + 100); try seed(store, "b", item: "child", started: t0 + 50, ended: t0 + 80)
                try seed(store, "c", item: "grand", started: t0 + 500, ended: t0 + 400); try seed(store, "d", item: "sister", started: t0, ended: t0 + 1000)
                try seed(store, "e", state: .running, item: "grand", started: t0 + 1000, ended: nil)
                for (id, tokens) in [("a", 1), ("b", 10), ("c", 100), ("d", 1000)] { try result(p, id, models: [("m", tokens, Double(tokens))]) }
                _ = try RunCosts(paths: p).settleAll()
                let parents = ["child": "root", "grand": "child", "sister": "elsewhere"]
                let cost = try store.read { try CostReports($0).item("root", parents: parents, now: t0 + 1007) }
                t.expectEqual([cost.items, cost.runs, cost.seconds, cost.totals.input, cost.totals.owedMicroUsd], [3, 4, 137, 111, 111_000_000])
                let leaf = try store.read { try CostReports($0).item("sister", parents: parents, now: t0) }
                t.expectEqual([leaf.items, leaf.runs, leaf.seconds, leaf.totals.input], [1, 1, 1000, 1000])
            }
        },
        TestCase("monthly-spend-service :27 :55 what is shown is summed from the events of the month, whatever the past was; a big sum is whole") { t in
            // theirs: server/src/__tests__/monthly-spend-service.test.ts › monthly spend hydration › recomputes company spentMonthlyCents from the current utc month instead of returning stale stored values
            // theirs: server/src/__tests__/monthly-spend-service.test.ts › monthly spend hydration › recomputes agent spentMonthlyCents from the current utc month instead of returning stale stored values
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                let zone = TimeZone(identifier: "Europe/Rome") ?? .current
                let month = CostWindow.month.span(at: t0, zone: zone)
                try seed(store, "past", ended: month.start - 0.001); try result(p, "past", models: [("m", 1, 99)])
                try seed(store, "first", ended: month.start); try result(p, "first", models: [("m", 1, 3_000_000_000)])
                try seed(store, "role", role: "cto", ended: month.start + 5); try result(p, "role", models: [("m", 2, 4)])
                _ = try RunCosts(paths: p).settleAll()
                let range = CostRange.resolved(nil, zone: zone, now: t0)
                t.expectEqual(try total(store, .init(), range).owedMicroUsd, 3_000_000_004_000_000)
                t.expectEqual(try total(store, .init(role: "cto"), range).owedMicroUsd, 4_000_000)
            }
        },

        // MARK: killed

        TestCase("kill -9 between the event and its mark, and between two runs: read again, the same sum (real processes)") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                for i in 0..<6 { try seed(store, "r\(i)"); try result(p, "r\(i)", models: [("a", 10, 1), ("b", 1, 1)]) }
                transcript(p, (0..<40).map { line("m\($0)", at: t0, input: 1) })
                var killed = 0
                for fault in [StoreFault.firstStatement, .beforeCommit, .committed] {
                    for nth in 1...4 { 
                        let out = StoreChild.finish(StoreChild.spawn(["cost-round", p.home, fault.rawValue, "\(nth)"]))
                        if out.signalled, out.status == SIGKILL { killed += 1 }
                     }
                }
                t.expect(killed >= 6, "killed \(killed) times: the points were reached")
                CostsCommand.round(paths: p, teams: teams(), now: t0 + 3600)
                let sum = try total(store)
                t.expectEqual([sum.owedMicroUsd, sum.input, sum.events], [12_000_000, 106, 52])
                try store.check()
            }
        },
        TestCase("two processes counting at once count once (real processes)") { t in
            StoreSuite.with(t) { p in
                let store = try Store.open(p)
                for i in 0..<20 { try seed(store, "r\(i)"); try result(p, "r\(i)", models: [("a", 10, 1)]) }
                transcript(p, (0..<400).map { line("m\($0)", at: t0, input: 1) })
                let group = DispatchGroup()
                for _ in 0..<3 {
                    group.enter()
                    DispatchQueue.global().async { _ = StoreChild.finish(StoreChild.spawn(["cost-round", p.home])); group.leave() }
                }
                group.wait()
                let sum = try total(store)
                t.expectEqual([sum.input, sum.owedMicroUsd, sum.events], [600, 20_000_000, 420])
            }
        },
    ])
}
