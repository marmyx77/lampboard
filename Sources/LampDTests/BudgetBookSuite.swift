import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The caps on a real store: what they see, what they open and close, what they
/// stop and let go on. With real processes in `BudgetCircuitSuite`.
enum BudgetBookSuite {

    static let t0 = StoreChild.t0
    static let utc = TimeZone(identifier: "UTC")!
    static let role = BudgetScope.role("shop", "ceo")
    static let ceo = BudgetWork(project: "shop", role: "ceo", account: "claude:default")

    final class Clock: @unchecked Sendable {
        var now = t0
        func tick(_ s: TimeInterval) { now = now.addingTimeInterval(s) }
    }

    final class Stopper: UnitStopper {
        var units: [String] = []
        var fails: Set<String> = []
        func stop(unit: String) throws {
            units.append(unit)
            if fails.contains(unit) { throw LampDError.io("no") }
        }
    }

    struct Bench {
        let p: LampDPaths
        let store: Store
        let clock: Clock
        let stopper = Stopper()
        var read: (String, CostWindow) -> (percent: Int, resetsAt: Date?)? = { _, _ in nil }

        @discardableResult
        func write<T>(_ body: (BudgetBook) throws -> T) throws -> T { try store.write { try body(BudgetBook($0, windows: read)) } }
        func see<T>(_ body: (BudgetBook) throws -> T) throws -> T { try store.read { try body(BudgetBook($0, windows: read)) } }

        @discardableResult
        func cap(_ scope: BudgetScope = role, _ amount: Int, _ metric: BudgetPolicy.Metric = .tokens, _ window: CostWindow = .week, zone: String = "UTC",
                 _ change: BudgetBook.Change = .init()) throws -> BudgetPolicy {
            var change = change
            change.amount = amount
            return try write { try $0.set(scope, metric, window, zone: zone, change, by: "person") }
        }

        /// A charge of so many tokens (or millionths), as a run's end makes one.
        func charge(_ id: String, _ tokens: Int, micro: Int? = 0, at: Date? = nil, project: String = "shop", role: String = "ceo", account: String = "claude:default",
                    billing: Engine.BillingType = .meteredApi, reads: Int = 0) throws {
            try store.write { tx in
                let receipt = CostReceipt(complete: true, billing: billing, model: "m", tokens: TaskTokens(input: tokens, cacheRead: reads), microUsd: micro)
                let scope = CostLedger.Scope(project: project, role: role, account: account, source: "import")
                _ = try CostLedger(tx: tx).insert(CostLedger.event(receipt.shares[0], of: receipt, scope: scope, key: id, supersedes: nil, occurredAt: at ?? clock.now, at: clock.now),
                                                  receipt: receipt, scope: scope)
                try BudgetBook(tx, windows: read).evaluate(over: BudgetWork(project: project, role: role, account: account))
            }
        }

        /// A run of the role, and its task as the executor has it.
        func run(_ id: String, _ state: RunState = .running, role: String? = "ceo", project: String? = "shop", n: Int = 1) throws {
            try CostLedgerSuite.seed(store, id, state: state, project: project, role: role, ended: nil, n: n)
        }

        func end(_ id: String, _ state: RunState = .failed, by: String? = nil, run n: Int = 1) throws {
            try store.write { tx in
                guard var run = try tx.get(Engine.Run.self, id + "#\(n)") else { return }
                run.state = state; run.endedAt = clock.now; run.updatedAt = clock.now
                if let by { run.stopRequestedAt = clock.now; run.stopBy = by }
                try tx.save(run)
            }
        }

        func suspend(_ id: String, _ reason: String? = nil) throws {
            try store.write { tx in
                guard var x = try tx.get(Engine.Execution.self, id) else { return }
                let stopped = try BudgetBook(tx).stops("execution = ?", [.text(id)]).first?.reason
                x.status = "suspended"; x.reason = reason ?? stopped
                try tx.save(x)
            }
        }

        func round(_ executor: TaskExecutor? = nil) -> BudgetRound.Report {
            BudgetRound(paths: p, executor: executor, stopper: stopper, windows: read, clock: { clock.now }).run()
        }

        func executor(_ launcher: UnitLauncher) -> TaskExecutor { ExecutorSuite.executor(p, launcher) }

        func open(_ threshold: BudgetIncident.Threshold) throws -> [BudgetIncident] { try see { try $0.incidents(open: true) }.filter { $0.threshold == threshold } }
        func blocked(_ work: BudgetWork = ceo) throws -> String? { try see { try $0.hold(work)?.reason } }
        func stops(_ id: String) throws -> BudgetBook.StopRow? { try see { try $0.stops("execution = ?", [.text(id)]).last } }
        func items() throws -> [RegistroState.Entry] { try store.flush(); return RegistroStore(paths: p).state().all }
    }

    static func with(_ t: Assertions, _ body: (Bench) throws -> Void) {
        let p = ExecutorSuite.home()
        defer { try? FileManager.default.removeItem(atPath: p.home) }
        do {
            let clock = Clock()
            try body(Bench(p: p, store: try Store.open(p, now: { clock.now }), clock: clock))
        } catch { t.fail("threw: \(error)") }
    }

    static func refused(_ body: () throws -> Void) -> String? {
        do { try body(); return nil } catch let refusal as BudgetBook.Refusal { return refusal.description } catch { return "another: \(error)" }
    }

    static let suite = TestSuite("lampd: the caps", [

        // MARK: what a cap sees

        TestCase("budget-enforcement-scoping :242 a cap sees its own scope, its own window, its own unit, and nothing else") { t in
            // theirs: server/src/__tests__/budget-enforcement-scoping.test.ts › limits project enforcement to that project while the same agent can serve another
            with(t) { b in
                try b.charge("a", 10, micro: 1_000_000); try b.charge("b", 20, micro: 2_000_000, role: "cto"); try b.charge("c", 40, micro: 4_000_000, project: "other")
                try b.charge("d", 80, micro: 8_000_000, account: "claude:work"); try b.charge("e", 160, micro: 16_000_000, billing: .subscriptionIncluded)
                try b.charge("old", 10_000, at: t0.addingTimeInterval(-40 * 24 * 3600))
                let week = CostWindow.week.span(at: t0, zone: utc)
                try b.charge("edge", 1, micro: nil, at: week.start); try b.charge("before", 2000, at: week.start - 0.001); try b.charge("next", 4000, at: week.end)
                func sees(_ scope: BudgetScope, _ metric: BudgetPolicy.Metric = .tokens, _ window: CostWindow = .week) throws -> Int {
                    let policy = BudgetPolicy(id: "x", scope: scope, metric: metric, window: window, zone: "UTC", amount: 1)
                    return try b.see { try $0.observe(policy).total }
                }
                // What is dated up to one window after now is in it: a clock went back (D256).
                t.expectEqual(try sees(role), 10 + 80 + 160 + 1 + 4000)
                t.expectEqual(try sees(.role("shop", "cto")), 20)
                t.expectEqual(try sees(.project("shop")), 4271)
                t.expectEqual(try sees(.account("claude:work")), 80)
                t.expectEqual(try sees(.machine), 4311)
                t.expectEqual(try sees(.machine, .owed), 15_000_000, "what a plan includes is not owed")
                t.expectEqual(try sees(.machine, .worth), 31_000_000, "and is worth what it is")
                t.expectEqual(try sees(.machine, .tokens, .lifetime), 311 + 10_000 + 2000 + 4000)
                t.expectEqual(try sees(role, .tokens, .fiveHours), 250, "a week ahead is past five hours ahead: a clock that was far ahead holds nothing for long")
                // Read again from the cache: kept, and held against no cap in tokens (row 37, D423).
                try b.charge("reread", 5, micro: 1, project: "reads", reads: 900_000)
                t.expectEqual(try sees(.project("reads")), 5)
            }
        },
        TestCase("a run that goes on counts as it spends, once by the larger of its hold and its spending, and its event takes the place of both (:89 :103 :166)") { t in
            // theirs: server/src/__tests__/budget-enforcement-scoping.test.ts › replaces cumulative observations and preserves known exposure across missing, stale, and lower partial costs
            // theirs: server/src/__tests__/budget-enforcement-scoping.test.ts › counts the maximum of a reservation and live spend once at final dispatch
            // theirs: server/src/__tests__/budget-enforcement-scoping.test.ts › atomically replaces live exposure and its hold with one final ledger charge
            with(t) { b in
                let policy = try b.cap(role, 1000)
                try b.run("r")
                try b.write { t.expectNil(try $0.admit(ceo, run: "r#1", budget: 50)) }
                func now() throws -> [Int] { let o = try b.see { try $0.observe(policy) }; return [o.ledger, o.live, o.held] }
                t.expectEqual(try now(), [0, 0, 50])
                func receipt(_ tokens: Int, complete: Bool = false) -> CostReceipt { CostReceipt(complete: complete, model: "m", tokens: TaskTokens(input: tokens)) }
                try b.write { try $0.saw("r#1", receipt(60), seq: 1) }
                t.expectEqual(try now(), [0, 60, 60])
                try b.write { try $0.saw("r#1", receipt(70), seq: 3) }
                try b.write { try $0.saw("r#1", receipt(500), seq: 2) }
                try b.write { try $0.saw("r#1", receipt(65), seq: 4) }
                t.expectEqual(try now(), [0, 70, 70], ":89 an older word and a smaller one take nothing back")
                try b.write { try $0.saw("r#1", receipt(5), attempt: "2", seq: 5) }
                t.expectEqual(try now(), [0, 75, 75], "a second attempt of the run is beside the first")
                t.expectEqual(try CostLedgerSuite.rows(b.store).count, 0, "nothing is charged while it goes")
                try CostLedgerSuite.result(b.p, "r", models: [("m", 80, 0)])
                try b.end("r", .succeeded)
                t.expectEqual(try now(), [0, 75, 75], "ended and not settled: still seen")
                _ = try RunCosts(paths: b.p).settle(run: "r#1")
                t.expectEqual(try now(), [80, 0, 0])
                t.expectEqual(try RunCosts(paths: b.p).settle(run: "r#1"), false)
                t.expectEqual(try now(), [80, 0, 0])
            }
        },
        TestCase("a run killed with nothing left is charged what was seen of it: known spending is never lowered") { t in
            with(t) { b in
                let policy = try b.cap(role, 1000)
                try b.run("r")
                try b.write { try $0.saw("r#1", CostReceipt(complete: false, model: "m", tokens: TaskTokens(input: 60, output: 10)), seq: 1) }
                try CostLedgerSuite.checkpoint(b.p, "r", tokens: 40)
                try b.end("r", .unknown)
                _ = try RunCosts(paths: b.p).settleAll()
                t.expectEqual(try b.see { try $0.observe(policy).total }, 70)
                t.expectEqual(try CostLedgerSuite.total(b.store).partial, 1)
            }
        },
        TestCase("a hold of a run that never started, or ended, holds nothing; one that waits does") { t in
            with(t) { b in
                let policy = try b.cap(role, 100, .tokens, .week, zone: "UTC", .init(reservation: 60))
                try b.run("gone", .failed); try b.write { _ = try $0.admit(ceo, run: "gone#1") }
                try b.store.write { try $0.query("INSERT INTO costRuns (run, state, endedAt, updatedAt) VALUES ('gone#1', 'none', ?, ?)", [.text(CostLedgerSuite.stamp(t0)), .text(CostLedgerSuite.stamp(t0))]) }
                t.expectEqual(try b.see { try $0.observe(policy).held }, 0)
                try b.run("a", .queued); try b.write { _ = try $0.admit(ceo, run: "a#1") }
                t.expectEqual(try b.see { try $0.observe(policy).held }, 60)
                t.expectNotNil(try b.write { try $0.admit(ceo, run: "c#1") }, "the second does not fit beside it")
                t.expectEqual(try b.see { try $0.tx.query("SELECT count(*) AS n FROM budgetReservations").first?["n"]?.int }, 2, "and it holds nothing")
                t.expectEqual(try b.write { try $0.admit(ceo, run: "c#1", budget: 30) }?.reason, nil, "a smaller one fits")
                t.expectEqual(try b.open(.hard).count, 0, "held is not reached: nobody is asked")
            }
        },
        TestCase("two starts at once: the second sees the first's hold (run-accounting-contention :154, budget-enforcement-scoping :116, real processes)") { t in
            // theirs: server/src/services/run-accounting-contention.test.ts › reserveRunBudget › counts every committed hold, so successive admissions never exceed the budget
            // theirs: server/src/__tests__/budget-enforcement-scoping.test.ts › retains each best-effort competing dispatch reservation
            with(t) { b in
                try b.cap(role, 100, .tokens, .lifetime)
                for i in 0..<8 { try b.run("r\(i)", .queued) }
                let group = DispatchGroup()
                let lock = NSLock()
                nonisolated(unsafe) var admitted = 0
                for i in 0..<8 {
                    group.enter()
                    DispatchQueue.global().async {
                        let out = StoreChild.finish(StoreChild.spawn(["budget-admit", b.p.home, "r\(i)#1", "30"]))
                        lock.withLock { if out.said.contains("admitted") { admitted += 1 } }
                        group.leave()
                    }
                }
                group.wait()
                t.expectEqual(admitted, 3, "three of thirty in a hundred, whoever came first")
            }
        },

        // MARK: warning and stop

        TestCase("budgets-service :260 at 80% one item that tells, once; at the cap it goes and one that asks comes, once") { t in
            // theirs: server/src/__tests__/budgets-service.test.ts › raises one soft incident per window before hard-stopping and preserving safe local audit details
            with(t) { b in
                let policy = try b.cap(role, 100)
                try b.charge("a", 79)
                t.expectEqual(try b.see { try $0.incidents() }, [])
                try b.charge("b", 1)
                for _ in 0..<3 { try b.write { try $0.evaluateAll() } }
                var all = try b.see { try $0.incidents() }
                t.expectEqual(all.map(\.threshold), [.soft])
                t.expectEqual([all.first?.amountLimit, all.first?.observed], [100, 80])
                t.expectEqual(all.first?.windowStart, CostWindow.week.span(at: t0, zone: utc).start)
                t.expectNil(try b.blocked(), "a warning stops nothing")
                t.expectEqual(try b.items().map(\.item.kind), [.decided])
                t.expectEqual(try b.items().first?.item.title, "shop/ceo: 80 tokens of 100 tokens, past 80%")
                try b.charge("c", 45)
                for _ in 0..<3 { try b.write { try $0.evaluateAll() } }
                all = try b.see { try $0.incidents() }
                t.expectEqual(all.map(\.threshold), [.soft, .hard])
                t.expectEqual(all.map(\.state), [.resolved, .open])
                t.expectEqual(all.last?.observed, 125)
                let asked = try b.items().first { $0.item.id == all.last?.item }
                t.expectEqual(asked?.item.kind, .onlyYou)
                t.expectEqual(asked?.item.options.map(\.id), ["raise:160", "keep"])
                t.expectEqual(asked?.item.owner.key, "shop/ceo")
                t.expectEqual([asked?.isOpen, asked?.item.gesture], [true, true])
                t.expectEqual(try b.items().first { $0.item.kind == .decided }?.isOpen, false, "the warning's card went with it")
                t.expectEqual(try b.items().filter { $0.item.kind == .onlyYou }.count, 1)
                t.expectEqual(try b.blocked(), "shop/ceo reached its cap: 125 tokens of 100 tokens over this week")
                t.expectEqual(try b.see { try $0.tx.query("SELECT action FROM budgetLog ORDER BY id") }.compactMap { $0["action"]?.text },
                              ["set", "soft_threshold_crossed", "soft_resolved", "hard_threshold_crossed"])
                t.expectEqual(try b.see { try $0.policy(policy.id)?.amount }, 100)
            }
        },
        TestCase("the same receipt heard again opens nothing and charges nothing (budget-evaluation-work :79)") { t in
            // theirs: server/src/__tests__/budget-evaluation-work.test.ts › does not create more work or audit charges on identical receipt replay
            with(t) { b in
                try b.cap(role, 100)
                try b.run("r")
                try CostLedgerSuite.result(b.p, "r", models: [("m", 100, 0)])
                try b.end("r", .succeeded)
                for _ in 0..<3 { _ = try RunCosts(paths: b.p).settle(run: "r#1", store: b.store) }
                t.expectEqual(try b.open(.hard).count, 1, "the charge itself woke the cap")
                t.expectEqual(try b.see { try $0.incidents() }.count, 1)
                t.expectEqual(try CostLedgerSuite.rows(b.store).count, 1)
            }
        },
        TestCase("a conversation of the person's in the team wakes the cap too") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100, .tokens, .lifetime)
                CostLedgerSuite.transcript(b.p, [CostLedgerSuite.line("m1", at: t0, input: 100)])
                _ = try CostLedgerSuite.scan(b.p)
                t.expectEqual(try b.open(.hard).count, 1)
            }
        },
        TestCase("a cap stops its scope and no other: the same role elsewhere, another role, another account (:242, budget-evaluation-work :116)") { t in
            // theirs: server/src/__tests__/budget-enforcement-scoping.test.ts › limits project enforcement to that project while the same agent can serve another
            // theirs: server/src/__tests__/budget-evaluation-work.test.ts › does not apply another agent's unevaluated hard stop to a separately limited agent
            with(t) { b in
                try b.cap(.project("shop"), 100, .tokens, .lifetime)
                for (id, project, role) in [("a", "shop", "ceo"), ("b", "shop", "cto"), ("c", "other", "ceo")] { try b.run(id, role: role, project: project) }
                try b.run("queued", .queued); try b.run("over", .succeeded)
                try b.charge("x", 100)
                t.expectEqual(try ["a", "b", "c", "queued", "over"].map { id in try b.stops(id) != nil }, [true, true, false, false, false])
                t.expectNotNil(try b.blocked(BudgetWork(project: "shop", role: "cto", account: "x")))
                t.expectNil(try b.blocked(BudgetWork(project: "other", role: "ceo", account: "x")))
                t.expectNotNil(try b.write { try $0.admit(ceo, run: "n#1") })
                t.expectNil(try b.write { try $0.admit(BudgetWork(project: "other", role: "ceo", account: "x"), run: "n#1") })
            }
        },
        TestCase("the widest cap answers first, and each names itself (E-B1)") { t in
            with(t) { b in
                for scope in [role, BudgetScope.project("shop"), .account("claude:default"), .machine] { try b.cap(scope, 10) }
                try b.charge("x", 10)
                func code() throws -> String? {
                    let block = try b.write { try $0.admit(ceo, run: "n#1") }
                    return block?.code
                }
                t.expectEqual(try code(), "budget.blocked machine")
                try b.cap(.machine, 0)
                t.expectEqual(try code(), "budget.blocked account:claude:default")
                try b.cap(.account("claude:default"), 100)
                t.expectEqual(try code(), "budget.blocked project:shop")
                try b.cap(.project("shop"), 11)
                t.expectEqual(try code(), "budget.blocked role:shop/ceo")
                try b.cap(role, 11, .tokens, .week, zone: "UTC", .init(hardStop: false))
                t.expectNil(try code())
            }
        },
        TestCase("a run past its warning holds back nobody; past its cap, alive, it holds the next role's (E-B2, budget-cancellation :115)") { t in
            // theirs: server/src/services/heartbeat/budget-cancellation.test.ts › wakes scoped Stop delivery from a partial usage overrun without waiting for adapter termination
            with(t) { b in
                try b.cap(.project("shop"), 100)
                try b.run("big")
                try b.write { try $0.saw("big#1", CostReceipt(complete: false, model: "m", tokens: TaskTokens(input: 85)), seq: 1) }
                let cto = BudgetWork(project: "shop", role: "cto", account: "claude:default")
                t.expectNil(try b.write { try $0.admit(cto, run: "n#1") })
                t.expectEqual(try b.open(.soft).count, 1)
                try b.write { try $0.saw("big#1", CostReceipt(complete: false, model: "m", tokens: TaskTokens(input: 110)), seq: 2) }
                t.expectNotNil(try b.write { try $0.admit(cto, run: "n#1") })
                t.expectEqual(try b.stops("big")?.state, .asked)
                t.expectEqual(try CostLedgerSuite.rows(b.store).count, 0)
            }
        },
        TestCase("an unfinished run's missing receipt, a lower bound, nothing said: shown, and they hold nothing (:257 :268)") { t in
            // theirs: server/src/__tests__/budget-enforcement-scoping.test.ts › keeps missing-price terminal accounting pending without holding new work
            // theirs: server/src/__tests__/budget-enforcement-scoping.test.ts › settles pending accounting after %s without a hold
            with(t) { b in
                let policy = try b.cap(role, 1_000_000, .owed)
                try b.run("r"); try b.end("r", .failed)
                _ = try RunCosts(paths: b.p).settleAll()
                t.expectNil(try b.blocked())
                t.expectEqual(try b.see { try $0.observe(policy).uncounted }, 1)
                try b.run("s"); try CostLedgerSuite.checkpoint(b.p, "s", tokens: 9); try b.end("s", .unknown)
                _ = try RunCosts(paths: b.p).settleAll()
                t.expectNil(try b.blocked(), "a lower bound with no price")
                try b.charge("zero", 0, micro: nil)
                t.expectNil(try b.blocked(), "no tokens, no price")
                try b.charge("plan", 10, micro: nil, billing: .subscriptionIncluded)
                t.expectNil(try b.blocked(), "in the plan")
                try b.charge("noprice", 10, micro: nil)
                t.expect(try b.blocked()?.contains("no price") == true, "whole, owed and with no price")
                try b.cap(role, 1_000_000, .owed, .week, zone: "UTC", .init(unpriced: .allow))
                t.expectNil(try b.blocked())
                t.expectEqual(try b.open(.hard).count, 0)
            }
        },

        // MARK: an account's window

        TestCase("a cap in percent counts what was read of the account, never a guess; reached, it stands until its reset") { t in
            with(t) { bench in
                var b = bench
                nonisolated(unsafe) var said: (percent: Int, resetsAt: Date?)? = (79, t0 + 3600)
                b.read = { account, window in account == "claude:work" && window == .fiveHours ? said : nil }
                try b.cap(.account("claude:work"), 80, .percent, .fiveHours)
                let work = BudgetWork(project: "shop", role: "ceo", account: "claude:work")
                t.expectNil(try b.blocked(work))
                t.expectEqual(try b.open(.soft).count, 1)
                said = (80, t0 + 3600)
                try b.write { try $0.evaluateAll() }
                t.expect(try b.blocked(work) != nil, "at it")
                t.expectNil(try b.blocked(), "another account is another")
                t.expectEqual(try b.open(.hard).first?.windowEnd, t0 + 3600)
                said = nil
                try b.write { try $0.evaluateAll() }
                t.expectNotNil(try b.blocked(work), "unread: what was read and reached stands until its reset")
                t.expectEqual(try b.open(.hard).count, 1, "and closes nothing")
                said = (80, t0)
                t.expectNotNil(try b.blocked(work), "a reading of another window says nothing of this one")
                said = (3, t0 + 18_000)
                try b.write { try $0.evaluateAll() }
                t.expectEqual(try b.open(.hard).count, 0)
                try b.cap(.account("claude:other"), 1, .percent, .sevenDays)
                t.expectNil(try b.blocked(BudgetWork(project: nil, role: nil, account: "claude:other")))
            }
        },
        TestCase("the reading kept for an account is used while fresh, and by that account alone") { t in
            with(t) { b in
                let at = Date()
                ExecutorWindows.save(.read(session: .init(percent: 41, resetsAt: at + 600), week: .init(percent: 7, resetsAt: nil)), at: at, to: ExecutorWindows.file(b.p, account: "claude:work"))
                let now = BudgetWindows.cached(b.p)
                t.expectEqual(now("claude:work", .fiveHours)?.percent, 41)
                t.expectEqual(now("claude:work", .sevenDays)?.percent, 7)
                t.expectNil(now("claude:work", .week)?.percent)
                t.expectNil(now("claude:default", .fiveHours)?.percent)
                t.expectNil(BudgetWindows.cached(b.p, now: { at + BudgetWindows.stale + 1 })("claude:work", .fiveHours)?.percent)
                t.expectNil(BudgetWindows.cached(b.p, now: { at - BudgetWindows.stale - 1 })("claude:work", .fiveHours)?.percent, "a clock that went back makes nothing fresh")
                t.expectEqual(ExecutorWindows.file(b.p, account: "claude:default"), b.p.stateDirectory + "/executor-windows.json")
            }
        },

        // MARK: create, change, disable

        TestCase("a new cap needs an amount; zero is off; an amount on a saved zero turns it on; one put off by hand stays off (T-B16)") { t in
            with(t) { b in
                func set(_ change: BudgetBook.Change) throws -> BudgetPolicy { try b.write { try $0.set(role, .tokens, .week, zone: "UTC", change, by: "person") } }
                t.expectEqual(refused { _ = try set(.init(warnPercent: 50)) }, "a new cap needs its amount")
                t.expectEqual(try set(.init(amount: 0)).isActive, false)
                t.expectEqual(try set(.init(amount: 0, isActive: true)).isActive, false, "zero is never on")
                t.expectEqual(try set(.init(amount: 10)).isActive, true)
                t.expectEqual(try set(.init(isActive: false)).isActive, false)
                t.expectEqual(try set(.init(amount: 20)).isActive, false, "put off by hand stays off")
                t.expectEqual(try set(.init(warnPercent: 50)).amount, 20)
                let on = try set(.init(isActive: true))
                t.expectEqual([on.isActive, on.warnPercent == 50, on.amount == 20], [true, true, true])
                t.expectEqual(on.enforcement, 7, "each change is a newer cap")
                t.expectEqual(refused { _ = try set(.init(warnPercent: 0)) }, "the warning is at 1 to 100 percent")
                t.expectEqual(try b.see { try $0.policies().count }, 1)
                t.expectEqual(try b.see { try $0.policies().first?.warnPercent }, 50, "refused, nothing written")
            }
        },
        TestCase("budgets-service :217 a cap that is healthy, or off, holds nobody and leaves no card, whoever put it there") { t in
            // theirs: server/src/__tests__/budgets-service.test.ts › releases an agent budget hold when its policy is healthy (active: %s)
            with(t) { b in
                for off in [false, true] {
                    try b.cap(role, 100)
                    try b.charge("x\(off)", off ? 1 : 100)
                    try b.write { try $0.evaluateAll() }
                    t.expectEqual(try b.open(.hard).count, 1, "\(off)")
                    if off { try b.cap(role, 0) } else { try b.cap(role, 1000) }
                    t.expectNil(try b.blocked(), "\(off)")
                    t.expectEqual(try b.open(.hard).count, 0)
                    t.expect(try b.items().allSatisfy { !$0.isOpen }, "no card is left")
                }
            }
        },

        // MARK: raise, keep

        TestCase("budgets-service :436 a raise must pass what was spent; then the hold, the incident and the card go, and the figures agree") { t in
            // theirs: server/src/__tests__/budgets-service.test.ts › hard-stops project work until a valid budget raise resumes it and overview reconciles ledger spend
            with(t) { b in
                let policy = try b.cap(.project("shop"), 100, .tokens, .lifetime, zone: "UTC", .init(warnPercent: 75))
                try b.charge("x", 125)
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                var seen = try b.see { try BudgetCommand.overview($0) }
                t.expectEqual([seen.heldProjects, seen.heldRoles, seen.waiting], [1, 0, 1])
                t.expectEqual([seen.cards[0].observed.total, seen.cards[0].left, seen.cards[0].percent], [125, 0, 125])
                t.expectEqual(seen.cards[0].state, "reached")
                for amount in [125, 124, 0] {
                    t.expectEqual(refused { _ = try b.write { try $0.raise(hard, to: amount, by: "person") } }, "the new cap must be more than what was spent: 125 tokens")
                }
                t.expectNotNil(try b.blocked())
                t.expectEqual(try b.see { try $0.policy(policy.id)?.amount }, 100, "refused, nothing changed")
                let raised = try b.write { try $0.raise(hard, to: 175, by: "person") }
                t.expectEqual([raised.amount, raised.enforcement], [175, policy.enforcement + 1])
                t.expectNil(try b.blocked())
                t.expectNil(try b.write { try $0.admit(ceo, run: "n#1") })
                seen = try b.see { try BudgetCommand.overview($0) }
                t.expectEqual([seen.heldProjects, seen.waiting, seen.cards[0].left, seen.cards[0].percent], [0, 0, 50, 71])
                t.expectEqual(seen.cards[0].state, "ok")
                t.expect(try b.items().allSatisfy { !$0.isOpen }, "the card went")
                t.expectEqual(try b.see { try $0.tx.query("SELECT by FROM budgetLog WHERE action = 'raised'").first?["by"]?.text }, "person")
            }
        },
        TestCase("a raise with usage nobody priced is refused until it is priced or let be; a warning is not raised; a cap that is gone neither") { t in
            with(t) { b in
                try b.cap(role, 1_000_000, .owed)
                try b.charge("x", 10, micro: nil)
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                t.expectEqual(refused { _ = try b.write { try $0.raise(hard, to: 5_000_000, by: "person") } }, "price the usage that has none, or let the cap allow it, before it goes on")
                try b.cap(.project("shop"), 100)
                try b.charge("y", 80)
                guard let soft = try b.open(.soft).first(where: { $0.policy.hasPrefix("project") }) else { return t.fail("no warning") }
                t.expectEqual(refused { _ = try b.write { try $0.raise(soft, to: 500, by: "person") } }, "a warning holds nothing: there is nothing to raise")
                try b.write { try $0.close(role, by: "person") }
                t.expect(refused { _ = try b.write { try $0.raise(hard, to: 5_000_000, by: "person") } }?.contains("is gone") == true, "gone")
            }
        },
        TestCase("budgets-history :34 :56 a role that is gone: its caps and incidents are read, over nothing; raising is refused, keeping is not (T-B18)") { t in
            // theirs: server/src/__tests__/budgets-history.test.ts › keeps current budgets and deleted %s policy/incident history readable without changing stored rows
            // theirs: server/src/__tests__/budgets-history.test.ts › rejects missing-scope budget grants but can dismiss their historical incidents
            with(t) { b in
                try b.cap(role, 100); try b.cap(.project("shop"), 1000, .tokens, .lifetime); try b.cap(.machine, 5000)
                try b.charge("x", 100)
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.close(role, by: "person") }
                t.expectNil(try b.blocked())
                t.expectEqual(try b.see { try BudgetCommand.overview($0) }.cards.map(\.state), ["ok", "ok", "closed"])
                t.expectEqual(try b.see { try $0.incident(hard.id)?.observed }, 100, "its history stays")
                try b.write { try $0.evaluateAll() }
                t.expectEqual(refused { try b.cap(role, 500) }, "shop/ceo is gone: its cap is kept only to be read")
                for _ in 0..<2 { try b.write { try $0.close(.project("shop"), by: "person") } }
                t.expectEqual(try b.see { try $0.tx.query("SELECT count(*) AS n FROM budgetLog WHERE action = 'closed'").first?["n"]?.int }, 2, "each once")
                t.expectEqual(try b.see { try $0.policies().filter(\.closed).count }, 2, "a project takes its own caps")
                t.expectEqual(try b.see { try $0.policies().first { $0.scope == .machine }?.closed }, false)
            }
        },
        TestCase("kept stopped: no second card in this window, still stopped; next week it asks, and once (T-B10, T-B12)") { t in
            with(t) { b in
                try b.cap(role, 100)
                try b.charge("x", 100)
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.keep(hard, by: "person") }
                t.expectEqual(refused { try b.write { try $0.keep(try $0.incident(hard.id)!, by: "person") } }, "it was decided already")
                for _ in 0..<2 { _ = b.round() }
                t.expectEqual(try b.open(.hard).count, 0)
                t.expectNotNil(try b.blocked(), "still stopped")
                t.expectEqual(try b.items().filter(\.isOpen).count, 0)
                let week = CostWindow.week.span(at: t0, zone: utc)
                b.clock.now = week.end - 0.001
                t.expectNotNil(try b.blocked())
                b.clock.now = week.end
                t.expectNil(try b.blocked(), "a new week")
                _ = b.round()
                t.expectEqual(try b.open(.hard).count, 0)
                try b.charge("y", 100)
                t.expectEqual(try b.open(.hard).count, 1)
            }
        },
        TestCase("the window ends: the hold and the cards go by themselves; what it stopped waits for the person, and starts nothing (T-B12)") { t in
            with(t) { b in
                try b.cap(role, 100)
                try b.run("r")
                try b.charge("x", 100)
                try b.end("r"); try b.suspend("r")
                _ = b.round()
                b.clock.now = CostWindow.week.span(at: t0, zone: utc).end
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                _ = b.round(b.executor(launcher))
                t.expectNil(try b.blocked())
                t.expectEqual(try b.open(.hard).count, 0)
                t.expect(try b.items().allSatisfy { !$0.isOpen }, "no card")
                t.expectEqual(launcher.units.count, 0, "nothing started by itself")
            }
        },
        TestCase("budget-control-publication :73 :111 a look that straddles the window's end is thrown away and done again") { t in
            // theirs: server/src/__tests__/budget-control-publication.test.ts › rolls back old-window publication and retains its inputs when UTC rollover interrupts every attempt
            // theirs: server/src/__tests__/budget-control-publication.test.ts › reads the new UTC month through a budget service retained across rollover
            with(t) { b in
                try b.cap(role, 100)
                try b.charge("x", 85)
                let end = CostWindow.week.span(at: t0, zone: utc).end
                let logged = { try b.see { try $0.tx.query("SELECT count(*) AS n FROM budgetLog").first?["n"]?.int } }
                let before = try logged()
                var looks = 0
                let clock: () -> Date = { looks += 1; return looks < 2 ? end : end + 1 }
                b.clock.now = end - 1
                let store = try Store.open(b.p, now: { b.clock.now })
                do {
                    try BudgetRound.evaluate(store, windows: { _, _ in nil }, clock: { end }, tries: 3)
                    t.fail("it must not be published")
                } catch is BudgetRound.Straddled {}
                t.expectEqual(try b.open(.soft).count, 1, "nothing of the old window's look was written")
                t.expectEqual(try logged(), before)
                _ = clock
                b.clock.now = end
                try BudgetRound.evaluate(store, windows: { _, _ in nil }, clock: { end + 1 })
                t.expectEqual(try b.open(.soft).count, 0, "done again in the new one")
            }
        },

        // MARK: killed

        TestCase("kill -9 anywhere between a charge, the incident, its card and its stop: found whole, one of each (real processes)") { t in
            for fault in [StoreFault.firstStatement, .beforeCommit, .committed, .outboxBeforeAppend, .outboxHalfLine, .outboxAppended] {
                with(t) { b in
                    try b.cap(role, 100)
                    try b.run("r"); try b.run("s")
                    try CostLedgerSuite.result(b.p, "s", models: [("m", 100, 0)])
                    try b.end("s", .succeeded)
                    for nth in 1...3 { _ = StoreChild.finish(StoreChild.spawn(["budget-round", b.p.home, fault.rawValue, "\(nth)"])) }
                    _ = StoreChild.finish(StoreChild.spawn(["budget-round", b.p.home]))
                    t.expectEqual(try CostLedgerSuite.rows(b.store).count, 1, "\(fault)")
                    t.expectEqual(try b.see { try $0.incidents() }.count, 1, "\(fault)")
                    t.expectEqual(try b.items().filter { $0.item.kind == .onlyYou }.count, 1, "\(fault)")
                    t.expectEqual(try b.see { try $0.stops() }.count, 1, "\(fault)")
                    try b.store.check()
                }
            }
        },
    ])
}
