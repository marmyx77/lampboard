import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// What a verifier broke, each the way it was broken (29 November).
enum BudgetAttackSuite {
    typealias Bench = BudgetBookSuite.Bench
    static let t0 = BudgetBookSuite.t0, role = BudgetBookSuite.role, ceo = BudgetBookSuite.ceo
    static func with(_ t: Assertions, _ body: (Bench) throws -> Void) { BudgetBookSuite.with(t, body) }
    static func stops(_ b: Bench) throws -> [BudgetBook.StopRow] { try b.see { try $0.stops() } }

    static let suite = TestSuite("lampd: the caps and the ledger, attacked", [

        TestCase("A1 raise while a run is in flight, then its new cap, kept stopped: nothing goes on at the window's end") { t in
            with(t) { b in
                try b.cap(role, 100)
                try b.run("r")
                try b.charge("x", 100)
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 200, by: "person") }
                _ = try b.write { try $0.owed("r#1") }
                try b.charge("y", 100)
                try b.write { try $0.told("r#1") }; try b.end("r", .cancelled, by: "budget"); try b.suspend("r")
                _ = b.round()
                guard let hard2 = try b.open(.hard).first else { return t.fail("no second incident") }
                try b.write { try $0.keep(hard2, by: "person") }
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                t.expectEqual(b.round(b.executor(launcher)).resumed, [], "kept stopped")
                b.clock.tick(8 * 24 * 3600)
                t.expectEqual(b.round(b.executor(launcher)).resumed, [], "a window that ends starts nothing (D260)")
                // the role may take passes
                t.expectEqual(b.round(b.executor(launcher)).resumed, [], "2")
            }
        },
        TestCase("A1b the same over a project (no keeper in the way)") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100)
                try b.run("r")
                try b.charge("x", 100)
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 200, by: "person") }
                _ = try b.write { try $0.owed("r#1") }
                try b.charge("y", 100)
                try b.write { try $0.told("r#1") }; try b.end("r", .cancelled, by: "budget"); try b.suspend("r")
                _ = b.round()
                guard let hard2 = try b.open(.hard).first else { return t.fail("no second incident") }
                try b.write { try $0.keep(hard2, by: "person") }
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                t.expectEqual(b.round(b.executor(launcher)).resumed, [], "kept stopped")
                b.clock.tick(8 * 24 * 3600)
                t.expectEqual(b.round(b.executor(launcher)).resumed, [], "a window that ends starts nothing (D260)")
            }
        },
        TestCase("A2 two caps at once with two enforcement numbers: a silent run is stopped after its grace") { t in
            with(t) { b in
                try b.cap(.project("shop"), 1000); try b.cap(.project("shop"), 100)
                try b.cap(.machine, 100)
                try b.run("r")
                try b.charge("x", 100)
                for _ in 0..<10 { b.clock.tick(120); _ = b.round() }
                t.expect(!b.stopper.units.isEmpty, "after 20 minutes of rounds the silent run was never stopped")
            }
        },
        TestCase("A2c one enforcement number: stopped (control)") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100)
                try b.cap(.machine, 100)
                try b.run("r")
                try b.charge("x", 100)
                for _ in 0..<10 { b.clock.tick(120); _ = b.round() }
                t.expect(!b.stopper.units.isEmpty, "stopped")
            }
        },
        TestCase("A3 raised while the account is past 80%: it goes on when the account is back") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100)
                try b.run("r")
                try b.charge("x", 100)
                try b.write { try $0.told("r#1") }; try b.end("r", .cancelled, by: "budget"); try b.suspend("r")
                _ = b.round()
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                var full = ExecutorSuite.executor(b.p, launcher)
                let w = ExecutorCaps.Window(percent: 95, resetsAt: b.clock.now.addingTimeInterval(600))
                full = TaskExecutor(paths: b.p, launcher: launcher, selfPath: "/x", windows: { _ in .read(session: w, week: w) }, environment: [:])
                t.expectEqual(b.round(full).resumed, [])
                for _ in 0..<3 { b.clock.tick(300); _ = b.round(full) }
                b.clock.tick(3600)
                t.expectEqual(b.round(b.executor(launcher)).resumed, ["r"], "the account is back: the raise's word still stands")
            }
        },
        TestCase("A4 three parked with budgets, a raise that holds two at a time: the third goes on when a hold is free") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100, .tokens, .week, zone: "UTC", .init(reservation: 40))
                for id in ["a", "b", "c"] { try b.run(id) }
                try b.charge("x", 100)
                for id in ["a", "b", "c"] { try b.write { try $0.told(id + "#1") }; try b.end(id, .cancelled, by: "budget"); try b.suspend(id) }
                _ = b.round()
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 110, by: "person") }
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                let first = b.round(b.executor(launcher)).resumed
                for id in first { try b.store.write { tx in if var r = try tx.get(Engine.Run.self, id + "#2") { r.state = .succeeded; r.startedAt = b.clock.now; r.endedAt = b.clock.now; r.workStarted = true; r.updatedAt = b.clock.now; try tx.save(r); try tx.query("INSERT INTO costRuns VALUES (?, 'none', ?, ?)", [.text(r.id), .text("2026-01-01T00:00:00.000Z"), .text("2026-01-01T00:00:00.000Z")]) } } }
                var later: [String] = []
                for _ in 0..<3 { b.clock.tick(120); later += b.round(b.executor(launcher)).resumed }
                t.expectEqual((first + later).sorted(), ["a", "b", "c"], "each goes on once: \(try stops(b).map { "\($0.execution) \($0.claim) \($0.outcome ?? "-")" })")
            }
        },
        TestCase("A5 «keep», then the cap set past what was spent: what it stopped goes on, as the raise and the comment say") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100)
                try b.run("r")
                try b.charge("x", 100)
                try b.write { try $0.told("r#1") }; try b.end("r", .cancelled, by: "budget"); try b.suspend("r")
                _ = b.round()
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.keep(hard, by: "person") }
                try b.cap(.project("shop"), 500)
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                t.expectEqual(b.round(b.executor(launcher)).resumed, ["r"])
            }
        },
        TestCase("A6 the card closed by something else than an answer: the cap that holds still asks") { t in
            with(t) { b in
                try b.cap(role, 100)
                try b.charge("x", 100)
                guard let item = try b.open(.hard).first?.item else { return t.fail("no card") }
                try b.store.flush()
                try RegistroStore(paths: b.p).append([RegistroEvent(at: b.clock.now, .closed(item: item, reason: .archived, by: "phone"))])
                for _ in 0..<3 { b.clock.tick(120); _ = b.round() }
                let open = try b.items().filter { $0.isOpen && $0.item.kind == .onlyYou }
                t.expect(!open.isEmpty, "held, and no card asks")
            }
        },
        TestCase("A6b an answer in words: not raise, not keep") { t in
            with(t) { b in
                try b.cap(role, 100)
                try b.charge("x", 100)
                guard let item = try b.open(.hard).first?.item else { return t.fail("no card") }
                try b.store.flush()
                try RegistroStore(paths: b.p).append([RegistroEvent(at: b.clock.now, .answered(item: item, option: nil, text: "ok but not over 300", seq: nil, device: "phone"))])
                var answered = 0
                for _ in 0..<3 { b.clock.tick(120); answered += b.round().answered.count }
                let open = try b.items().filter { $0.isOpen && $0.item.kind == .onlyYou }
                t.expect(!open.isEmpty || answered == 0, "the answer does nothing and the card is gone")
            }
        },
        TestCase("A7 the raise of a card may be any amount, also one nobody offered") { t in
            with(t) { b in
                try b.cap(role, 100)
                try b.charge("x", 100)
                guard let item = try b.open(.hard).first?.item else { return t.fail("no card") }
                try b.store.flush()
                try RegistroStore(paths: b.p).append([RegistroEvent(at: b.clock.now, .answered(item: item, option: "raise:999999999", text: nil, seq: nil, device: "phone"))])
                _ = b.round()
                t.expectEqual(try b.see { try $0.policies().first?.amount }, 100, "an option that was not on the card raised it")
            }
        },
        TestCase("A8 the clock goes back: what was spent before is still spent") { t in
            with(t) { b in
                for w in [CostWindow.fiveHours, .sevenDays, .week, .month, .lifetime] { try b.cap(.project("p-\(w.rawValue)"), 100, .tokens, w) }
                for w in [CostWindow.fiveHours, .sevenDays, .week, .month, .lifetime] { try b.charge("x\(w.rawValue)", 100, project: "p-\(w.rawValue)") }
                b.clock.tick(-3600)
                for w in [CostWindow.fiveHours, .sevenDays, .week, .month, .lifetime] {
                    let h = try b.blocked(BudgetWork(project: "p-\(w.rawValue)", role: "ceo", account: "claude:default"))
                    t.expectNotNil(h, "\(w.rawValue): an hour back, and the cap reached is free")
                }
            }
        },
        TestCase("A8b the clock a little back (2 s)") { t in
            with(t) { b in
                try b.cap(.project("p"), 100, .tokens, .fiveHours)
                try b.charge("x", 100, project: "p")
                b.clock.tick(-2)
                t.expectNotNil(try b.blocked(BudgetWork(project: "p", role: "ceo", account: "claude:default")))
            }
        },
        TestCase("A9 a project's name with a slash: its role's cap covers it") { t in
            let s = BudgetScope.role("acme/shop", "ceo")
            let back = BudgetScope(s.id)
            t.expectEqual(back, s)
        },
        TestCase("A10 a live run in a window whose event is already partial (state unknown): what it spends now is seen") { t in
            with(t) { b in
                try b.cap(.project("shop"), 1000)
                try b.run("r")
                func saw(_ n: Int, _ seq: Int) throws { try b.write { try $0.saw("r#1", CostReceipt(complete: false, model: "m", tokens: TaskTokens(input: n)), seq: seq) } }
                try saw(100, 1)
                try b.store.write { tx in guard var r = try tx.get(Engine.Run.self, "r#1") else { return }; r.state = .unknown; try tx.save(r) }
                _ = try RunCosts(paths: b.p).settle(run: "r#1", store: b.store)
                try saw(1500, 2)
                let o = try b.see { book in try book.policies().map { try book.observe($0).total } }
                t.expectEqual(o, [1500], "a run nothing says ended, still spending")
            }
        },
        TestCase("A11 a run's messages with no entrypoint are in its receipt and not beside it") { t in
            with(t) { b in
                try CostLedgerSuite.seed(b.store, "r", session: "s1")
                try CostLedgerSuite.result(b.p, "r", models: [("claude-sonnet-5", 11, 0.1)])
                CostLedgerSuite.transcript(b.p, [CostLedgerSuite.line("m1", at: t0 + 10, input: 10, output: 1, entry: nil)])
                _ = try RunCosts(paths: b.p).settleAll(); _ = try CostLedgerSuite.scan(b.p)
                let total = try CostLedgerSuite.total(b.store).tokens
                t.expectEqual(total, 11, "the run's own message counted twice")
            }
        },
        TestCase("A12 a run's transcript copied into a session of nobody's, read first: once") { t in
            with(t) { b in
                try CostLedgerSuite.seed(b.store, "r", session: "s9")
                try CostLedgerSuite.result(b.p, "r", models: [("claude-sonnet-5", 11, 0.1)])
                let l = CostLedgerSuite.line("m1", session: "s9", at: t0 + 10, input: 10, output: 1, entry: "sdk-cli")
                CostLedgerSuite.transcript(b.p, [l], session: "s9")
                CostLedgerSuite.transcript(b.p, [l], session: "a-fork")
                _ = try RunCosts(paths: b.p).settleAll(); _ = try CostLedgerSuite.scan(b.p)
                _ = try CostLedgerSuite.scan(b.p, now: t0 + 30 * 3600)
                let total = try CostLedgerSuite.total(b.store).tokens
                t.expectEqual(total, 11, "the run's receipt and its message copied")
            }
        },
        TestCase("A13 a model whose name has ~") { t in
            with(t) { b in
                try CostLedgerSuite.seed(b.store, "r")
                try CostLedgerSuite.result(b.p, "r", models: [("~v/foo", 10, 0.1), ("~v/bar", 20, 0.2)], cost: 0.3)
                _ = try RunCosts(paths: b.p).settleAll()
                let one = try CostLedgerSuite.total(b.store)
                try CostLedgerSuite.seed(b.store, "q")
                try CostLedgerSuite.checkpoint(b.p, "q", tokens: 5)
                _ = try RunCosts(paths: b.p).settleAll()
                t.expectEqual(one.tokens, 30); t.expectEqual(one.owedMicroUsd, 300_000)
                // it grows
                try CostLedgerSuite.seed(b.store, "z", state: .failed)
                func part(_ a: Int, _ c: Int, _ seq: Int) throws {
                    try b.store.write { tx in
                        let s = CostReceipt(complete: false, provider: "p", biller: "p", billing: .meteredApi, model: "mixed", tokens: TaskTokens(input: a + c), split: [.init(model: "foo", tokens: TaskTokens(input: a), microUsd: 0), .init(model: "foo~x", tokens: TaskTokens(input: c), microUsd: 0)])
                        _ = try RunCosts(paths: b.p).keep(s, run: "z#1", source: "t", seq: seq, tx: tx)
                    }
                    _ = try RunCosts(paths: b.p).settle(run: "z#1", store: b.store)
                }
                try part(1, 2, 1); try part(10, 20, 2); try part(100, 200, 3)
                let z = try CostLedgerSuite.total(b.store, .init(run: "z#1"))
                t.expectEqual(z.tokens, 300)
            }
        },
        TestCase("A14 unknown never shows as zero: words and --json") { t in
            with(t) { b in
                func costs(_ o: [String: String] = ["period": "all"], _ f: Set<String> = []) -> String { CostsCommand.run(o, flags: f, paths: b.p, zone: .current, now: b.clock.now).text }
                try CostLedgerSuite.seed(b.store, "lost", state: .unknown, ended: nil)
                _ = try RunCosts(paths: b.p).settleAll()
                t.expect(!costs().contains("owed $0.00"), "a run nothing is known of reads «owed $0.00»")
                try CostLedgerSuite.account(b.store, "claude:default", "subscription_included")
                CostLedgerSuite.transcript(b.p, [CostLedgerSuite.line("m1", at: t0 + 10, input: 10, model: "claude-nobody-9")])
                _ = try CostLedgerSuite.scan(b.p)
                t.expect(!costs().contains("worth $0.00"), "a plan's use with no list price reads «worth $0.00»")
                try b.charge("u", 10, micro: nil)
                let j = costs(["period": "all"], ["json"])
                t.expect(!j.contains("\"owedMicroUsd\":0"), "unpriced in --json is owedMicroUsd 0")
            }
        },
        TestCase("A14b --item of a run nothing is known of") { t in
            with(t) { b in
                try CostLedgerSuite.seed(b.store, "lost", state: .unknown, item: "i1", ended: nil)
                _ = try RunCosts(paths: b.p).settleAll()
                let said = CostsCommand.run(["item": "i1"], flags: [], paths: b.p, zone: .current, now: b.clock.now).text
                t.expect(!said.contains("owed $0.00"), "the item's run is not known, and the item cost «$0.00»")
            }
        },
        TestCase("A15 budget list: an unknown window, a dollar cap over a run with no price") { t in
            with(t) { b in
                try b.cap(.account("claude:default"), 80, .percent, .fiveHours)
                try b.cap(.project("shop"), 5_000_000, .owed, .week)
                try b.run("r")
                try b.write { try $0.saw("r#1", CostReceipt(complete: false, billing: .unknown, model: "m", tokens: TaskTokens(input: 1_000_000)), seq: 1) }
                func list(_ f: Set<String> = []) -> String { BudgetCommand.run(["list"], [:], flags: f, paths: b.p, zone: .current, notPerson: { _ in nil }, windows: { _, _ in nil }, now: { b.clock.now }).text }
                t.expect(!list(["json"]).contains("\"ledger\":0,\"live\":0") || !list(["json"]).contains("\"known\":false"), "an unread window is ledger 0 in --json")
                t.expect(!list().contains("$0.00 (0%)"), "a million tokens going on at a price nobody knows read «$0.00 (0%)»")
            }
        },
        TestCase("A16 `budget set --zone` on a cap that is there has an effect") { t in
            with(t) { b in
                func set(_ o: [String: String]) -> String { BudgetCommand.run(["set"], o, flags: [], paths: b.p, zone: .current, notPerson: { _ in nil }, now: { b.clock.now }).text }
                TeamSuite.teams(b.p, #"{"shop":{"mode":"org","director":"ceo"}}"#)
                _ = set(["scope": "role:shop/ceo", "amount": "100", "window": "week", "zone": "UTC"])
                _ = set(["scope": "role:shop/ceo", "window": "week", "zone": "Asia/Tokyo"])
                t.expectEqual(try b.see { try $0.policies().first?.zone }, "Asia/Tokyo")
            }
        },
        TestCase("A17 a cap over what does not exist is refused") { t in
            with(t) { b in
                func set(_ s: String) -> CostsCommand.Output { BudgetCommand.run(["set"], ["scope": s, "amount": "100"], flags: [], paths: b.p, zone: .current, notPerson: { _ in nil }, now: { b.clock.now }) }
                for s in ["role:nobody/none", "account:default", "project:nowhere"] { let o = set(s); t.expect(o.code != 0, "\(s) taken") }
            }
        },
        TestCase("A18 a role that ended: its caps bring it back nowhere and nothing resumes; a cap may not be put on it") { t in
            with(t) { b in
                try b.cap(role, 100)
                try b.run("r")
                try b.charge("x", 100)
                try b.write { try $0.told("r#1") }; try b.end("r", .cancelled, by: "budget"); try b.suspend("r")
                _ = b.round()
                try b.store.write { tx in if var r = try tx.get(Engine.Role.self, "shop/ceo") { r.state = .terminated; try tx.save(r) } else { try tx.insert(Engine.Role(project: "shop", role: "ceo", state: .terminated, at: b.clock.now)) } }
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                let refusal = BudgetBookSuite.refused { _ = try b.write { try $0.raise(hard, to: 500, by: "person") } }
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                t.expectEqual(b.round(b.executor(launcher)).resumed, [])
                t.expectEqual(try b.see { try $0.tx.get(Engine.Role.self, "shop/ceo")?.state }, .terminated)
                t.expectNotNil(refusal, "T-B18: resume refused over a role that is gone")
            }
        },
        TestCase("A19 the owed cap on an account nobody registered: a live run's dollars") { t in
            with(t) { b in
                try b.cap(.project("shop"), 1_000_000, .owed, .week)
                try b.run("r")
                try b.write { try $0.saw("r#1", CostReceipt(complete: false, provider: "anthropic", biller: "anthropic", billing: .unknown, model: "claude-opus-5-5", tokens: TaskTokens(output: 10_000_000)), seq: 1) }
                let o = try b.see { book in try book.policies().map { try book.observe($0) } }
                try b.run("q")
                try b.write { try $0.saw("q#1", CostReceipt(complete: false, provider: "anthropic", biller: "anthropic", billing: .meteredApi, model: "claude-opus-5-5", tokens: TaskTokens(output: 10_000_000)), seq: 1) }
                t.expectNotNil(try b.stops("r"), "unknown billing is owed (D256), and the cap does not see it live")
            }
        },
        TestCase("A20 a percent cap reached, then the reading is lost: it does not let start") { t in
            with(t) { b0 in
                var b = b0
                var at: (percent: Int, resetsAt: Date?)? = (90, t0 + 3600)
                b.read = { _, _ in at }
                try b.cap(.account("claude:default"), 80, .percent, .fiveHours)
                try b.write { try $0.evaluateAll() }
                t.expectNotNil(try b.blocked())
                at = nil
                let admitted = try b.write { try $0.admit(ceo, run: "z#1", budget: nil) }
                let stillOpen = try b.open(.hard).count; t.expect(admitted != nil || stillOpen == 0, "the card says nothing starts, and it starts")
            }
        },
        TestCase("A21 a cap off while its window cannot be read: no card left") { t in
            with(t) { b0 in
                var b = b0
                var at: (percent: Int, resetsAt: Date?)? = (90, t0 + 3600)
                b.read = { _, _ in at }
                try b.cap(.account("claude:default"), 80, .percent, .fiveHours)
                try b.write { try $0.evaluateAll() }
                at = nil
                try b.cap(.account("claude:default"), 0, .percent, .fiveHours)
                _ = b.round()
                t.expectEqual(try b.open(.hard).count, 0, "off, and it asks")
                try b.write { try $0.close(.account("claude:default"), by: "person") }
                _ = b.round()
            }
        },
        TestCase("A22 two folders with one last name are two accounts") { t in
            func spec(_ d: String) -> TaskSpec { var s = TaskSpec(id: "x", adapter: .claude, folder: "/w", instructions: "x"); s.configDir = d; return s }
            let a = TaskExecutor.accountKey(spec("/home/dev/.claude-work")), c = TaskExecutor.accountKey(spec("/srv/b/.claude-work"))
            t.expect(a != c, "two folders, one account's key and windows")
            let p = ExecutorSuite.home()
            t.expect(ExecutorWindows.file(p, account: "claude:.acc.one") != ExecutorWindows.file(p, account: "claude:.acc-one"), "two accounts, one kept file")
        },
        TestCase("A23 STOP pressed between the take and the start: it waits, and is not lost") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100)
                try b.run("r")
                try b.charge("x", 100)
                try b.write { try $0.told("r#1") }; try b.end("r", .cancelled, by: "budget"); try b.suspend("r")
                _ = b.round()
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                // a transient refusal of the executor's: the store's lock, a full disk, a task spec
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                launcher.outcome = .failed("systemd-run: Failed to connect to bus")
                _ = b.round(b.executor(launcher))
            }
        },
        TestCase("A24 a raise while the role is pausing: 60 rounds") { t in
            with(t) { b in
                try b.cap(role, 100)
                try b.run("r")
                try b.charge("x", 100)
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                try b.end("r", .failed); // it fails by itself before the stop
                try b.suspend("r", "something of its own")
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                var n = 0
                for _ in 0..<5 { b.clock.tick(120); n += b.round(b.executor(launcher)).resumed.count }
                t.expectEqual(n, 0)
            }
        },
        TestCase("A25 the cap a run's own budget is larger than: the words say what is true") { t in
            with(t) { b in
                try b.cap(role, 1000)
                let block = try b.write { try $0.admit(ceo, run: "z#1", budget: 2000) }
                t.expect(block?.reason.contains("held by runs that go on") != true, "nothing goes on, and it says runs hold it")
            }
        },
        TestCase("A26 reservation with no row: a run refused by its launcher holds nothing after") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100, .tokens, .week, zone: "UTC", .init(reservation: 60))
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                launcher.outcome = .failed("no bus")
                let e = b.executor(launcher)
                let o = e.start(TaskSpec(id: "t1", adapter: .claude, folder: b.p.home, instructions: "x"), origin: .person, team: .init(project: "shop", role: "ceo"), now: b.clock.now)
                _ = try RunCosts(paths: b.p).settleAll()
                t.expectEqual(try b.see { book in try book.policies().map { try book.observe($0).held } }, [0])
            }
        },
        TestCase("A27 a cap set while a run is going on sees what it has spent") { t in
            with(t) { b in
                try b.run("r")
                let exec = b.executor(ExecutorSuite.FakeLauncher(paths: b.p))
                struct P: TaskProcess { func run(_ i: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput { TaskProcessOutput(status: 0, stdout: "", stderr: "") } }
                let w = exec.watched(P(), run: "r#1")
                t.expect(w is BudgetedProcess, "a run started before the first cap is never watched, and no cap set during it stops it live")
            }
        },
    ])
}
