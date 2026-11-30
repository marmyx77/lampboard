import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The edges a verifier's faults lived on: each case is the one its fault makes red.
enum BudgetEdgeSuite {
    typealias Bench = BudgetBookSuite.Bench
    typealias L = CostLedgerSuite
    static let t0 = BudgetBookSuite.t0, role = BudgetBookSuite.role, ceo = BudgetBookSuite.ceo, utc = BudgetBookSuite.utc
    static func with(_ t: Assertions, _ body: (Bench) throws -> Void) { BudgetBookSuite.with(t, body) }
    static func refused(_ body: () throws -> Void) -> String? { BudgetBookSuite.refused(body) }

    static func receipt(_ input: Int, complete: Bool = false, output: Int = 0) -> CostReceipt {
        CostReceipt(complete: complete, model: "m", tokens: TaskTokens(input: input, output: output))
    }

    static let suite = TestSuite("lampd: the caps' edges", [

        TestCase("a run nothing says ended still counts what it spends, and is charged of it once") { t in
            with(t) { b in
                let policy = try b.cap(.project("shop"), 1000, .tokens, .lifetime)
                try b.run("r")
                try b.store.write { try $0.query("UPDATE runs SET state = 'unknown'") }
                try b.write { try $0.saw("r#1", receipt(100), seq: 1) }
                func sees() throws -> [Int] {
                    let o = try b.see { try $0.observe(policy) }
                    return [o.ledger, o.live]
                }
                t.expectEqual(try sees(), [0, 100])
                _ = try RunCosts(paths: b.p).settle(run: "r#1", store: b.store)
                t.expectEqual(try sees(), [100, 0])
                try b.write { try $0.saw("r#1", receipt(400), seq: 2) }
                t.expectEqual(try sees(), [100, 300])
                _ = try RunCosts(paths: b.p).settle(run: "r#1", store: b.store)
                t.expectEqual(try sees(), [400, 0])
            }
        },
        TestCase("a start looked at before anything else says the cap it finds reached: one incident, one card") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100)
                try b.store.write { tx in
                    let one = CostReceipt(complete: true, billing: .meteredApi, model: "m", tokens: TaskTokens(input: 100), microUsd: 0)
                    let scope = CostLedger.Scope(project: "shop", role: "ceo", account: "a", source: "import")
                    _ = try CostLedger(tx: tx).insert(CostLedger.event(one.shares[0], of: one, scope: scope, key: "x", supersedes: nil, occurredAt: t0, at: t0), receipt: one, scope: scope)
                }
                t.expectEqual(try b.open(.hard).count, 0)
                let block = try b.write { try $0.admit(ceo, run: "n#1") }
                t.expectEqual(try b.open(.hard).map(\.id), [block?.incident ?? "none"])
                t.expectEqual(try b.items().filter { $0.isOpen && $0.item.kind == .onlyYou }.count, 1)
            }
        },
        TestCase("the same number said again with more is not heard; a word that says less does not take the counters back") { t in
            with(t) { b in
                let policy = try b.cap(.project("shop"), 10_000)
                try b.run("r")
                try b.write { try $0.saw("r#1", receipt(100, output: 7), seq: 1) }
                try b.write { try $0.saw("r#1", receipt(900), seq: 1) }
                t.expectEqual(try b.see { try $0.observe(policy).live }, 107)
                try b.write { try $0.saw("r#1", receipt(60), seq: 2) }
                t.expectEqual(try b.see { try BudgetBook.seen($0.tx, "r#1") }?.tokens, TaskTokens(input: 100, output: 7))
            }
        },
        TestCase("a message said in several records is one, at its largest counters; another model makes it mixed") { t in
            var meter = LiveMeter()
            t.expect(meter.feed(CostCircuitLine.said("m1", input: 10, output: 1)), "more")
            t.expect(!meter.feed(CostCircuitLine.said("m1", input: 10, output: 1)), "the same again")
            t.expect(meter.feed(CostCircuitLine.said("m1", input: 4, output: 9)), "its output grew")
            t.expectEqual(meter.tokens, TaskTokens(input: 10, output: 9, calls: 1))
            t.expect(meter.feed(CostCircuitLine.said(nil, input: 1)) && meter.feed(CostCircuitLine.said(nil, input: 1)), "with no id each is its own")
            t.expectEqual(meter.tokens, TaskTokens(input: 12, output: 9, calls: 3))
            t.expectEqual(meter.receipt.model, "claude-sonnet-5")
            _ = meter.feed(CostCircuitLine.said("m2", input: 1, model: "other"))
            t.expectEqual(meter.receipt.model, CostReceipt.mixed)
            t.expect(!meter.feed(CostCircuitLine.said("m3", input: 5, model: "<synthetic>")), "an error's record is no call")
        },
        TestCase("a raise past what a cap can be is refused; a raise on a window that cannot be read too") { t in
            with(t) { bench in
                var b = bench
                nonisolated(unsafe) var said: (percent: Int, resetsAt: Date?)? = (95, t0 + 3600)
                b.read = { _, _ in said }
                try b.cap(.account("claude:default"), 90, .percent, .fiveHours)
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                t.expectEqual(refused { _ = try b.write { try $0.raise(hard, to: 101, by: "person") } }, "a percent is at most 100")
                said = nil
                b.clock.tick(3601)
                t.expectEqual(refused { _ = try b.write { try $0.raise(hard, to: 100, by: "person") } }, "the account's window cannot be read now: nothing says the new cap is past it")
                t.expectEqual(try b.see { try $0.policies().first?.amount }, 90)
            }
        },
        TestCase("what was read and reached stands until its own reset; a cap put off while nothing can be read leaves no card") { t in
            with(t) { bench in
                var b = bench
                nonisolated(unsafe) var said: (percent: Int, resetsAt: Date?)? = (90, t0 + 3600)
                b.read = { _, _ in said }
                try b.cap(.account("claude:default"), 80, .percent, .fiveHours)
                said = nil
                b.clock.tick(3599)
                t.expectEqual(try b.write { try $0.admit(ceo, run: "n#1") }?.reason, "the account claude:default reached its cap: 90% of 80% over the last five hours")
                b.clock.tick(1)
                t.expectNil(try b.write { try $0.admit(ceo, run: "n#1") }, "its reset: what it is now nobody knows")
                try b.cap(.account("claude:default"), 0, .percent, .fiveHours)
                t.expectEqual(try b.open(.hard).count, 0)
            }
        },
        TestCase("kept stopped, then raised on that incident: what it stopped goes on; so does what a window's end left, by the person's raise") { t in
            for late in [false, true] {
                with(t) { b in
                    try b.cap(.project("shop"), 100)
                    try b.run("r")
                    try b.charge("x", 100)
                    try b.write { try $0.told("r#1") }; try b.end("r", .cancelled, by: "budget"); try b.suspend("r")
                    _ = b.round()
                    guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                    if !late { try b.write { try $0.keep(hard, by: "person") } }
                    if late { b.clock.tick(8 * 24 * 3600) }
                    let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                    t.expectEqual(b.round(b.executor(launcher)).resumed, [], "late \(late)")
                    let now = try b.see { try $0.incident(hard.id) } ?? hard
                    try b.write { try $0.raise(now, to: 500, by: "person") }
                    t.expectEqual(b.round(b.executor(launcher)).resumed, ["r"], "late \(late)")
                    t.expectEqual(b.round(b.executor(launcher)).resumed, [], "once")
                }
            }
        },
        TestCase("raised, not gone on yet, kept stopped: the raise's word is taken back, and a window's end gives it to nobody (T-B10)") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100)
                try b.run("r")
                try b.charge("x", 100)
                try b.write { try $0.told("r#1") }; try b.end("r", .cancelled, by: "budget"); try b.suspend("r")
                _ = b.round()
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 200, by: "person") }
                try b.charge("y", 100)
                guard let again = try b.open(.hard).first else { return t.fail("no second incident") }
                try b.write { try $0.keep(again, by: "person") }
                t.expectEqual(try b.stops("r")?.claim, BudgetStop.Claim.none)
                t.expectEqual(try b.stops("r")?.incident, again.id, "it is this one's now")
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                b.clock.tick(8 * 24 * 3600)
                for _ in 0..<2 { t.expectEqual(b.round(b.executor(launcher)).resumed, []) }
                try b.cap(.project("shop"), 200, .tokens, .week, zone: "UTC", .init(warnPercent: 70))
                t.expectEqual(b.round(b.executor(launcher)).resumed, [], "its warning changed is no raise")
                try b.cap(.project("shop"), 900)
                t.expectEqual(b.round(b.executor(launcher)).resumed, ["r"], "put past it by the person, it is")
                t.expectEqual(b.round(b.executor(launcher)).resumed, [])
            }
        },
        TestCase("a cap in the way takes what waits: it is that cap's to let go, and its window's end starts nothing") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100, .tokens, .lifetime)
                try b.run("r")
                try b.charge("x", 100)
                try b.write { try $0.told("r#1") }; try b.end("r", .cancelled, by: "budget"); try b.suspend("r")
                _ = b.round()
                try b.cap(.machine, 100)
                guard let hard = try b.open(.hard).first(where: { $0.policy.hasPrefix("project") }), let other = try b.open(.hard).first(where: { $0.policy.hasPrefix("machine") }) else { return t.fail("no incidents") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                t.expectEqual(b.round(b.executor(launcher)).resumed, [])
                t.expectEqual([try b.stops("r")?.incident, try b.stops("r")?.outcome], [other.id, "another cap holds it"])
                b.clock.tick(8 * 24 * 3600)
                t.expectEqual(b.round(b.executor(launcher)).resumed, [], "the machine's week ended")
                try b.write { try $0.raise(try $0.incident(other.id) ?? other, to: 500, by: "person") }
                t.expectEqual(b.round(b.executor(launcher)).resumed, ["r"])
            }
        },
        TestCase("a start that never answered is not tried again; one that failed is, put back each time, a minute apart, three times in all (:234)") { t in
            // theirs: server/src/services/budget-resume-continuation.test.ts › releases the claim on a retryable Retry refusal, and settles it on a permanent one
            with(t) { b in
                try b.cap(.project("shop"), 100)
                // A role each: one that never answered is in the way of its own role's next.
                for (id, role) in [("fails", "ceo"), ("silent", "qa")] { try b.run(id, role: role) }
                try b.charge("x", 100)
                for id in ["fails", "silent"] { try b.write { try $0.told(id + "#1") }; try b.end(id, .cancelled, by: "budget"); try b.suspend(id) }
                _ = b.round()
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                final class Two: UnitLauncher {
                    var asked: [String] = []
                    func launch(_ unit: TransientUnit) -> LaunchOutcome {
                        asked.append(unit.name)
                        return unit.name.hasSuffix("silent") ? .timedOut : .failed("no bus")
                    }
                }
                let launcher = Two()
                _ = b.round(b.executor(launcher))
                t.expectEqual(try b.stops("silent")?.claim, .abandoned)
                t.expectEqual(ExecutorSuite.task(b.p, "fails")?.status, .suspended, "put back")
                _ = b.round(b.executor(launcher))
                t.expectEqual(launcher.asked.count, 2, "not at once")
                for _ in 0..<4 { b.clock.tick(BudgetStop.claimStale); _ = b.round(b.executor(launcher)) }
                t.expectEqual(launcher.asked.filter { $0.hasSuffix("fails") }.count, BudgetBook.starts)
                t.expectEqual(launcher.asked.filter { $0.hasSuffix("silent") }.count, 1)
                t.expectEqual(try b.stops("fails")?.claim, .abandoned)
                t.expectEqual(ExecutorSuite.task(b.p, "fails")?.status, .failed, "said, not hidden")
            }
        },
        TestCase("killed between its row and its unit: the claim is still owed, and it goes on once (cost2, cost3)") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100)
                try b.run("r")
                try b.charge("x", 100)
                try b.write { try $0.told("r#1") }; try b.end("r", .cancelled, by: "budget"); try b.suspend("r")
                _ = b.round()
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                // The dispatcher took the claim, wrote the row, and died before systemd-run.
                try b.write { book in
                    guard let row = try book.pendingClaims().first else { return t.fail("no claim") }
                    t.expectEqual(try book.take(row) { _, _ in [] }, .resume)
                }
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                var ex = b.executor(launcher)
                let control = WorkF.Control()
                control.other = .inactive
                ex.control = control
                try ex.ledger.transact(now: b.clock.now) { tx in
                    guard let record = try tx.record("r") else { return t.fail("no task") }
                    let run = try TaskExecutor.queue(tx, record, by: "admission")
                    _ = try tx.move(Engine.Run.self, run.id, seen: .queued, event: .dispatch, by: "dispatcher")
                }
                b.clock.tick(BudgetStop.claimStale + TaskExecutor.launchLost)
                t.expectEqual(ex.reap(now: b.clock.now), ["r"])
                t.expectEqual(b.round(ex).resumed, ["r"])
                b.clock.tick(BudgetStop.claimStale * 2)
                t.expectEqual(b.round(ex).resumed, [])
                t.expectEqual(launcher.units.count, 1, "once")
            }
        },
        TestCase("one that fails once and then starts goes on once") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100)
                try b.run("r")
                try b.charge("x", 100)
                try b.write { try $0.told("r#1") }; try b.end("r", .cancelled, by: "budget"); try b.suspend("r")
                _ = b.round()
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                launcher.outcome = .failed("no bus")
                _ = b.round(b.executor(launcher))
                launcher.outcome = .launched
                b.clock.tick(BudgetStop.claimStale)
                t.expectEqual(b.round(b.executor(launcher)).resumed, ["r"])
                t.expectEqual(launcher.units.count, 2)
            }
        },
        TestCase("a claim read by two rounds is taken by one (budget-resume-continuation, setClaim)") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100)
                try b.run("r")
                try b.charge("x", 100)
                try b.write { try $0.told("r#1") }; try b.end("r", .cancelled, by: "budget"); try b.suspend("r")
                _ = b.round()
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                guard let row = try b.see({ try $0.pendingClaims().first }) else { return t.fail("no claim") }
                t.expectEqual(try b.write { try $0.take(row) { _, _ in [] } }, .resume)
                t.expectNil(try b.write { try $0.take(row) { _, _ in [] } })
            }
        },
        TestCase(":267 work admission had stopped, and that was then ended for another reason, is never let go on") { t in
            // theirs: server/src/services/budget-resume-continuation.test.ts › never claims an admission-stamped run that another reason cancelled
            with(t) { b in
                try b.cap(.project("shop"), 100, .tokens, .lifetime)
                try b.charge("x", 100)
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                let ex = b.executor(launcher)
                for id in ["ended", "waits"] { _ = ex.start(ExecutorSuite.spec(b.p, id: id), origin: .person, team: .init(project: "shop", role: "ceo"), now: b.clock.now) }
                try b.store.write { tx in
                    guard var x = try tx.get(Engine.Execution.self, "ended") else { return t.fail("no task") }
                    x.status = "failed"; x.reason = "its role is gone"
                    try tx.save(x)
                }
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                t.expectEqual(b.round(ex).resumed, ["waits"])
                t.expectEqual(try b.stops("ended")?.outcome, "work_continued_or_task_changed")
            }
        },
        TestCase("budget-live-attempts :56 :94 :107 attempts priced each by itself; the session's dollars are none of them; the final word takes the place of all") { t in
            // theirs: server/src/__tests__/budget-live-attempts.test.ts › enforces a token-priced retry while preserving final receipt uncertainty and one ledger charge
            // theirs: server/src/__tests__/budget-live-attempts.test.ts › uses normalized per-run exposure instead of cumulative USD retained in aggregate compatibility fields
            // theirs: server/src/__tests__/budget-live-attempts.test.ts › does not resurrect cumulative USD when the normalized per-run attempt remains unpriced
            with(t) { b in
                let policy = try b.cap(role, 1_000_000, .owed)
                try b.run("r")
                func part(_ usd: Double?, _ tokens: Int, complete: Bool = false, basis: CostReceipt.Basis = .perRun, model: String = "claude-sonnet-5") -> CostReceipt {
                    CostReceipt(complete: complete, basis: basis, provider: "anthropic", biller: "anthropic", billing: .meteredApi, model: model, tokens: TaskTokens(output: tokens), microUsd: CostReceipt.micro(usd))
                }
                try b.write { try $0.saw("r#1", part(100, 100, complete: true, basis: .sessionCumulative), attempt: "session", seq: 1) }
                try b.write { try $0.saw("r#1", part(nil, 20, model: "unsupported"), attempt: "a", seq: 2) }
                t.expectEqual(try b.see { try $0.observe(policy).live }, 0)
                t.expectEqual(try b.see { try $0.observe(policy).liveUnpriced }, 1, "its price is not known, and it is said")
                try b.write { try $0.saw("r#1", part(0.2, 20), attempt: "b", seq: 3) }
                t.expectEqual(try b.see { try $0.observe(policy).live }, 200_000)
                try b.write { try $0.saw("r#1", part(nil, 100_000), attempt: "c", seq: 4) }
                t.expectEqual(try b.see { try $0.observe(policy).live }, 1_200_000, "a dollar of output at its card, with what was said")
                t.expectEqual(try b.store.read { try $0.get(Engine.Role.self, "shop/ceo")?.holds }, [.budget])
                t.expectEqual(try L.rows(b.store).count, 0)
                try L.result(b.p, "r", models: [("claude-sonnet-5", 100_000, 0.8)])
                try b.end("r", .succeeded)
                _ = try RunCosts(paths: b.p).settle(run: "r#1", store: b.store)
                t.expectEqual(try b.see { [try $0.observe(policy).live, try $0.observe(policy).ledger] }, [0, 800_000])
                t.expectEqual(try b.store.read { try $0.get(Engine.Role.self, "shop/ceo")?.holds }, [], "the whole said less: its hold goes")
            }
        },
        TestCase("budget-enforcement-scoping :71 :182 :213 a live overrun holds its role and charges nothing; the final word of two models keeps the hold as it is") { t in
            // theirs: server/src/__tests__/budget-enforcement-scoping.test.ts › blocks a known streaming overrun without charging checkpoints or touching unrelated agents
            // theirs: server/src/__tests__/budget-enforcement-scoping.test.ts › keeps an over-budget hold stable while replacing live usage with a multipart final receipt
            // theirs: server/src/__tests__/budget-enforcement-scoping.test.ts › retains established per-run exposure when a later receipt has an unreconciled session basis
            with(t) { b in
                let policy = try b.cap(role, 1_000_000, .owed)
                try b.run("r"); try b.run("other", role: "cto")
                func said(_ usd: Double, _ basis: CostReceipt.Basis = .perRun) -> CostReceipt {
                    CostReceipt(complete: false, basis: basis, provider: "x", biller: "x", billing: .meteredApi, model: "m", tokens: TaskTokens(input: 1), microUsd: CostReceipt.micro(usd))
                }
                try b.write { try $0.saw("r#1", said(0.7), seq: 1) }
                try b.write { try $0.saw("r#1", said(99, .sessionCumulative), seq: 2) }
                t.expectEqual(try b.see { try $0.observe(policy).live }, 700_000, "the session's dollars are not the run's")
                t.expectNil(try b.blocked())
                try b.write { try $0.saw("r#1", said(1.1), seq: 3) }
                let before = try b.store.read { try $0.get(Engine.Role.self, "shop/ceo") }
                t.expectEqual(before?.holds, [.budget])
                t.expectNil(try b.store.read { try $0.get(Engine.Role.self, "shop/cto") }, "another role is not touched")
                t.expectEqual(try L.rows(b.store).count, 0)
                try L.result(b.p, "r", models: [("first", 1, 0.3), ("second", 1, 0.9)])
                try b.end("r", .succeeded)
                _ = try RunCosts(paths: b.p).settle(run: "r#1", store: b.store)
                let after = try b.store.read { try $0.get(Engine.Role.self, "shop/ceo") }
                t.expectEqual([after?.version, after?.holds.count], [before?.version, 1], "the hold stands as it was")
                t.expectEqual(after?.operation, before?.operation)
                t.expectEqual(try b.see { [try $0.observe(policy).live, try $0.observe(policy).ledger] }, [0, 1_200_000])
                t.expectEqual(try L.rows(b.store).count, 2)
            }
        },
        TestCase("a Registro that cannot be written: no card is asked twice for it, and the stops are delivered all the same") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100)
                try b.run("r")
                try b.charge("x", 100)
                let card = try b.open(.hard).first?.item
                let file = RegistroStore(paths: b.p).path
                try FileManager.default.createDirectory(atPath: file, withIntermediateDirectories: true)
                b.clock.tick(BudgetRound.grace)
                let report = b.round()
                t.expect(report.problems.contains { $0.hasPrefix("the cards could not be told") }, "\(report.problems)")
                t.expectEqual(try b.open(.hard).first?.item, card)
                t.expectEqual(b.stopper.units, ["u"], "what is owed is owed")
                try FileManager.default.removeItem(atPath: file)
                _ = b.round()
                t.expectEqual(try b.items().filter { $0.item.kind == .onlyYou }.map(\.item.id), [card ?? "-"])
            }
        },
        TestCase("a card that says something else than what was written is not answered: it asks anew, by another; what is joined to a card, or a card to another, is not") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100)
                try b.charge("x", 100)
                guard let hard = try b.open(.hard).first, let card = hard.item, let option = try b.items().first(where: { $0.item.id == card })?.item.options.first?.id else { return t.fail("no card") }
                let mine = RegistroItem(id: "q1", kind: .question, title: "Which?", owner: ItemOwner(project: "shop"), account: "a", author: "ceo", source: ItemSource(text: "", via: "x"), createdAt: t0)
                try RegistroStore(paths: b.p).append([RegistroEvent(at: t0, .created(mine)), RegistroEvent(at: t0, .joined(item: "q1", into: card, by: "x")), RegistroEvent(at: t0, .joined(item: card, into: "q1", by: "x"))])
                t.expectEqual(try b.items().filter(\.isOpen).map(\.item.id).sorted(), [card, "q1"].sorted(), "neither")
                // Kept with the incident, the card is another than the one before the person.
                try b.store.write { try $0.query("UPDATE budgetIncidents SET card = replace(card, 'reached', 'nearly reached')") }
                try RegistroStore(paths: b.p).append([RegistroEvent(at: t0, .answered(item: card, option: option, text: nil, seq: nil, device: "phone"))])
                t.expectEqual(b.round().answered, [])
                t.expectEqual(try b.see { try $0.policies().first?.amount }, 100)
                let next = try b.open(.hard).first?.item
                t.expect(next != nil && next != card, "by another card")
                t.expectEqual(try b.items().filter { $0.isOpen && $0.item.kind == .onlyYou }.map(\.item.id), [next ?? "-"])
            }
        },
        TestCase("raised and reached again before its stop was looked at: it is a new stop, and nothing of the old raise is on it") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100)
                try b.run("r")
                try b.charge("x", 100)
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 200, by: "person") }
                t.expectEqual(try b.stops("r")?.claim, .pending)
                try b.charge("y", 100)
                t.expectEqual([try b.stops("r")?.claim.rawValue, try b.stops("r")?.state.rawValue], ["none", "asked"])
            }
        },
        TestCase("budget-resume-continuation :154 every task of a large scope goes on, once") { t in
            // theirs: server/src/services/budget-resume-continuation.test.ts › continues every task of a large scope
            with(t) { b in
                try b.cap(.project("shop"), 100)
                let ids = (0..<30).map { "t\($0)" }
                for id in ids { try b.run(id) }
                try b.charge("x", 100)
                for id in ids { try b.write { try $0.told(id + "#1") }; try b.end(id, .cancelled, by: "budget"); try b.suspend(id) }
                _ = b.round()
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 5000, by: "person") }
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                // Each start holds its slice (D258): what the room does not let start now goes on
                // when those before it are over, each once.
                var went: [String] = []
                for _ in 0..<8 {
                    let now = b.round(b.executor(launcher)).resumed
                    went += now
                    for id in now { try b.end(id, .succeeded, run: 2) }
                    _ = try RunCosts(paths: b.p).settleAll()
                    b.clock.tick(120)
                }
                t.expectEqual(went.sorted(), ids.sorted())
                t.expectEqual(Set(went).count, went.count, "once each")
            }
        },
        TestCase("budget-evaluation-work :43 many charges at once, from many processes: every one recorded, one incident, one card (real processes)") { t in
            // theirs: server/src/__tests__/budget-evaluation-work.test.ts › records every concurrent charge, then coalesces one recoverable hard-stop transition
            with(t) { b in
                try b.cap(.project("shop"), 100, .tokens, .lifetime)
                for i in 0..<9 { try b.run("r\(i)"); try L.result(b.p, "r\(i)", models: [("m", 30, 0)]); try b.end("r\(i)", .succeeded) }
                let group = DispatchGroup()
                for _ in 0..<4 {
                    group.enter()
                    DispatchQueue.global().async { _ = StoreChild.finish(StoreChild.spawn(["budget-round", b.p.home])); group.leave() }
                }
                group.wait()
                t.expectEqual(try L.rows(b.store).count, 9)
                t.expectEqual(try b.see { try $0.incidents() }.map(\.threshold).filter { $0 == .hard }.count, 1)
                t.expectEqual(try b.items().filter { $0.item.kind == .onlyYou }.count, 1)
            }
        },
        TestCase("work held at its start, and gone on by hand after it: the raise does not start it too; held and not touched, it does") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100)
                for id in ["hand", "held"] { try b.run(id, .succeeded) }
                b.clock.tick(60)
                try b.charge("x", 100)
                guard let hard = try b.open(.hard).first, let block = try b.see({ try $0.recheck(BudgetBookSuite.ceo) }) else { return t.fail("no incident") }
                try b.write { for id in ["hand", "held"] { try $0.park(id, block) } }
                for id in ["hand", "held"] { try b.suspend(id) }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                b.clock.tick(60)
                try b.run("hand", .succeeded, n: 2)
                try b.store.write { tx in
                    guard var run = try tx.get(Engine.Run.self, "hand#2") else { return }
                    run.createdAt = b.clock.now
                    try tx.save(run)
                }
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                t.expectEqual(b.round(b.executor(launcher)).resumed, ["held"])
                t.expectEqual(try b.stops("hand")?.outcome, "work_continued_or_task_changed")
            }
        },
        TestCase("a start lost before its unit ran nothing, and is put back; one that had started, or a task the person ended, is not") { t in
            with(t) { b in
                try b.cap(.project("shop"), 100)
                let ids = ["never", "started", "ended", "thrice"]
                for id in ids { try b.run(id) }
                try b.charge("x", 100)
                for id in ids { try b.write { try $0.told(id + "#1") }; try b.end(id, .cancelled, by: "budget"); try b.suspend(id) }
                _ = b.round()
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                for id in ids {
                    try b.run(id, .unknown, n: 2)
                    try b.store.write { tx in
                        guard var run = try tx.get(Engine.Run.self, id + "#2"), var x = try tx.get(Engine.Execution.self, id) else { return }
                        run.launchedAt = nil
                        run.startedAt = id == "started" ? b.clock.now : nil
                        x.status = id == "ended" ? TaskRecord.Status.done.rawValue : TaskRecord.Status.unknown.rawValue
                        try tx.save(run); try tx.save(x)
                        if id == "thrice" { try tx.query("UPDATE budgetStops SET attempts = 2 WHERE execution = 'thrice'") }
                    }
                }
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                t.expectEqual(b.round(b.executor(launcher)).resumed, [], "not at once")
                b.clock.tick(120)
                t.expectEqual(b.round(b.executor(launcher)).resumed, ["never"])
                t.expectEqual(try ids.map { try b.stops($0)?.outcome }, ["went on", "work_continued_or_task_changed", "work_continued_or_task_changed", "its start failed: its dispatcher ended before the unit started"])
                t.expectEqual(try b.store.read { tx in try ["ended", "started"].map { try tx.get(Engine.Execution.self, $0)?.status ?? "-" } }, ["done", "unknown"], "not put back")
            }
        },
        TestCase("a role that ended: its incident and its card go with its cap, and what was stopped of it, raised or not, never goes on under the name") { t in
            with(t) { b in
                try b.cap(role, 100)
                try b.cap(.project("shop"), 1000)
                for id in ["raised", "kept"] { try b.run(id) }
                try b.run("other", role: "cto")
                try b.charge("x", 100)
                for id in ["raised", "kept"] { try b.write { try $0.told(id + "#1") }; try b.end(id, .cancelled, by: "budget"); try b.suspend(id) }
                guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(hard, to: 500, by: "person") }
                try b.charge("y", 900)
                try b.write { try $0.close(role, by: "lampd") }
                t.expectEqual(try b.see { try $0.incidents() }.filter { $0.policy.hasPrefix("role:") && $0.state != .resolved }.count, 0)
                t.expectEqual(try b.items().filter { $0.isOpen && $0.item.kind == .onlyYou }.count, 1, "the project's only")
                t.expectEqual(try ["raised", "kept"].map { id -> String? in try b.stops(id)?.outcome }, ["shop/ceo is gone", "shop/ceo is gone"])
                t.expectEqual(try b.stops("other")?.claim, BudgetStop.Claim.none, "another role's waits for the project's raise")
                // Its name hired again: the cap over the project raised takes nothing of the one before.
                guard let project = try b.open(.hard).first else { return t.fail("no incident") }
                try b.write { try $0.raise(project, to: 5000, by: "person") }
                let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
                t.expectEqual(b.round(b.executor(launcher)).resumed, [])
            }
        },
        TestCase("a role's caps opened again, and only that role's: another of the project closed stays closed") { t in
            with(t) { b in
                for r in ["ceo", "cto"] { try b.cap(.role("shop", r), 100) }
                try b.write { try $0.close(.project("shop"), by: "lampd") }
                try b.write { try $0.reopen(.role("shop", "ceo"), by: "lampd") }
                let closed = try b.see { try $0.policies() }.map { "\($0.scope.id) \($0.closed)" }.sorted()
                t.expectEqual(closed, ["role:shop/ceo false", "role:shop/cto true"])
            }
        },
        TestCase("work admitted with nothing of its own holds a twentieth of the cap at least: fifty asked of 100 tokens, twenty at most let in") { t in
            with(t) { b in
                try b.cap(role, 100, .tokens, .lifetime)
                var held: [Int] = []
                for k in 0..<50 {
                    try b.run("c\(k)", .launching)
                    guard try b.write({ try $0.admit(ceo, run: "c\(k)#1", budget: nil) }) == nil else { continue }
                    held.append(try b.see { try $0.kept("c\(k)#1", "role:shop/ceo|tokens|lifetime") })
                }
                t.expect(held.count <= 20 && held.allSatisfy { $0 >= 5 }, "\(held)")
                t.expectEqual(held.reduce(0, +), 100, "and all of it is held")
            }
        },
        TestCase("a run killed before its last word under a cap in dollars: what was seen of it is in the cap and the report, at the card's price") { t in
            with(t) { b in
                let policy = try b.cap(.project("shop"), 2400, .worth, .lifetime)
                try b.run("r")
                let tokens = TaskTokens(input: 1550)
                try b.write { try $0.saw("r#1", CostReceipt(complete: false, billing: .meteredApi, model: "claude-sonnet-5", tokens: tokens), seq: 1) }
                try b.end("r", .cancelled, by: "budget")
                _ = try RunCosts(paths: b.p).settle(run: "r#1", store: b.store)
                let price = RateCard.listValue(model: "claude-sonnet-5", tokens: tokens)?.microUsd ?? -1
                t.expect(price > 2400, "\(price)")
                let seen = try b.see { try $0.observe(policy) }
                t.expectEqual([seen.ledger, seen.live], [price, 0], "charged, at the list price")
                t.expect(policy.reached(seen), "and it is past the cap")
                let report = try b.see { try CostReports($0.tx).total(CostRange(allTime: true)) }
                t.expectEqual(report.includedMicroUsd + report.owedMicroUsd, price, "the report says the same")
            }
        },
        TestCase("a live run billed nobody knows how, and by whom, is owed at its card's price: never nothing") { t in
            with(t) { b in
                let policy = try b.cap(.project("shop"), 1_000_000, .owed)
                try b.run("r")
                let tokens = TaskTokens(output: 200_000)
                try b.write { try $0.saw("r#1", CostReceipt(complete: false, billing: .unknown, model: "claude-sonnet-5", tokens: tokens), seq: 1) }
                let price = RateCard.listValue(model: "claude-sonnet-5", tokens: tokens)?.microUsd
                t.expect((price ?? 0) > 1_000_000, "\(price ?? -1)")
                t.expectEqual(try b.see { try $0.observe(policy).live }, price)
                t.expectNotNil(try b.blocked())
            }
        },
        TestCase("a run that ended and was charged is not live any more, whatever it was last seen at") { t in
            with(t) { b in
                let policy = try b.cap(.project("shop"), 1000)
                try b.run("r")
                try b.write { try $0.saw("r#1", CostReceipt(complete: false, billing: .meteredApi, model: "m", tokens: TaskTokens(input: 900), microUsd: 0), seq: 1) }
                try b.end("r", .succeeded)
                try b.store.write { tx in
                    let receipt = CostReceipt(complete: true, billing: .meteredApi, model: "m", tokens: TaskTokens(input: 300), microUsd: 0)
                    let scope = CostLedger.Scope(run: "r#1", project: "shop", role: "ceo", account: "claude:default", source: "import")
                    _ = try CostLedger(tx: tx).insert(CostLedger.event(receipt.shares[0], of: receipt, scope: scope, key: "k", supersedes: nil, occurredAt: b.clock.now, at: b.clock.now), receipt: receipt, scope: scope)
                }
                let seen = try b.see { try $0.observe(policy) }
                t.expectEqual([seen.ledger, seen.live], [300, 0])
            }
        },
        TestCase("a month straddled is thrown away as a week is") { t in
            with(t) { b in
                try b.cap(role, 100, .tokens, .month)
                let end = CostWindow.month.span(at: t0, zone: utc).end
                b.clock.now = end - 1
                var thrown = false
                do { try BudgetRound.evaluate(b.store, windows: { _, _ in nil }, clock: { end }, tries: 1) } catch is BudgetRound.Straddled { thrown = true }
                t.expect(thrown, "not published")
            }
        },
        TestCase("the page's figures: only what asks waits, what it stopped is counted; a project that ends closes its roles' caps") { t in
            with(t) { b in
                try b.cap(role, 100); try b.cap(.project("shop"), 1000)
                try b.run("r")
                try b.charge("x", 100)
                try b.charge("y", 750)
                let seen = try b.see { try BudgetCommand.overview($0) }
                t.expectEqual([seen.incidents.count, seen.waiting], [2, 1], "a warning does not wait for the person")
                t.expectEqual(seen.cards.map(\.stopped).sorted(), [0, 1])
                t.expect(BudgetCommand.lines(seen).contains { $0.contains("1 stopped and waiting for you") }, BudgetCommand.lines(seen).joined())
                try b.write { try $0.close(.project("shop"), by: "person") }
                t.expectEqual(try b.see { try $0.policies().map(\.closed) }, [true, true])
            }
        },
        TestCase("budgets-service :56 a role that ended: no raise, as of one whose caps were closed") { t in
            // theirs: server/src/__tests__/budgets-history.test.ts › rejects missing-scope budget grants but can dismiss their historical incidents
            for state in [RoleState.terminated, .terminating, .cleaningUp, .rejected] {
                with(t) { b in
                    try b.cap(role, 100)
                    try b.charge("x", 100)
                    try b.store.write { tx in
                        guard var r = try tx.get(Engine.Role.self, "shop/ceo") else { return t.fail("no role") }
                        r.state = state
                        try tx.save(r)
                    }
                    guard let hard = try b.open(.hard).first else { return t.fail("no incident") }
                    t.expectEqual(refused { _ = try b.write { try $0.raise(hard, to: 500, by: "person") } }, "shop/ceo is gone: there is nothing to go on with", state.rawValue)
                }
            }
        },
        TestCase("a cap is over what is here: each kind, with what there is said; a project's name may have a slash") { t in
            with(t) { b in
                TeamSuite.teams(b.p, #"{"acme/shop":{"mode":"org","director":"ceo","roles":["cto"]}}"#)
                func set(_ s: String) -> String { BudgetCommand.run(["set"], ["scope": s, "amount": "100", "window": "week"], flags: [], paths: b.p, zone: utc, notPerson: { _ in nil }).text }
                t.expectEqual(set("project:acme"), "no project acme here: there is acme/shop")
                t.expectEqual(set("role:acme/shop/cfo"), "no role cfo of acme/shop here: there is acme/shop/ceo, acme/shop/cto")
                t.expectEqual(set("account:default"), "no account default here: there is claude:default")
                for good in ["project:acme/shop", "role:acme/shop/ceo", "role:acme/shop/cto", "account:claude:default", "machine"] { t.expect(set(good).hasPrefix("100 tokens"), "\(good): \(set(good))") }
                t.expectEqual(try b.see { try $0.policies().count }, 5)
                try b.charge("x", 1, project: "lone", role: "only", account: "claude:else")
                for good in ["project:lone", "role:lone/only", "account:claude:else"] { t.expect(set(good).hasPrefix("100 tokens"), good) }
            }
        },
    ])
}

/// A line of a stream, as Claude Code says one.
enum CostCircuitLine {
    static func said(_ id: String?, input: Int, output: Int = 0, model: String = "claude-sonnet-5") -> String {
        var message: [String: Any] = ["model": model, "usage": ["input_tokens": input, "output_tokens": output]]
        if let id { message["id"] = id }
        return String(decoding: (try? JSONSerialization.data(withJSONObject: ["type": "assistant", "message": message] as [String: Any], options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }
}
