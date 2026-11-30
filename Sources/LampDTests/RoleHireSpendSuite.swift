import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Overspending through a hire: two at once, beside a raise, cut between, over a name that ended.
enum RoleHireSpendSuite {
    typealias H = RoleHireSuite
    typealias Bench = RoleKeeperSuite.Bench
    static let growth = BudgetScope.role("core-exec-team", "growth"), team = BudgetScope.project("core-exec-team")

    static func book<T>(_ b: Bench, _ body: (BudgetBook) throws -> T) throws -> T { try Store.open(b.paths).write { try body(BudgetBook($0)) } }
    static func cap(_ b: Bench) throws -> [Int] { try book(b) { try $0.policies().filter { $0.scope == growth && !$0.closed }.map(\.amount) } }
    static func charge(_ b: Bench, _ n: Int, role: String = "growth") throws {
        try Store.open(b.paths).write { tx in
            let one = CostReceipt(complete: true, billing: .meteredApi, model: "m", tokens: TaskTokens(input: n), microUsd: 0)
            let scope = CostLedger.Scope(project: b.project, role: role, account: "claude:default", source: "import")
            _ = try CostLedger(tx: tx).insert(CostLedger.event(one.shares[0], of: one, scope: scope, key: UUID().uuidString, supersedes: nil, occurredAt: Date(), at: Date()), receipt: one, scope: scope)
            try BudgetBook(tx).evaluate(over: BudgetWork(project: b.project, role: role, account: "claude:default"))
        }
    }
    /// A task of the role, stopped at a cap and put back.
    static func stopped(_ b: Bench, _ id: String) throws {
        try CostLedgerSuite.seed(Store.open(b.paths), id, state: .running, project: b.project, role: "growth", ended: nil)
        try Store.open(b.paths).write { tx in _ = try tx.query("UPDATE runs SET createdAt = ? WHERE id = ?", [.text(EngineRowCodec.stamp(Date())), .text(id + "#1")]) }
    }
    static func settle(_ b: Bench, _ id: String) throws {
        try Store.open(b.paths).write { tx in
            try BudgetBook(tx).told(id + "#1")
            guard var run = try tx.get(Engine.Run.self, id + "#1"), var x = try tx.get(Engine.Execution.self, id) else { return }
            run.state = .cancelled; run.endedAt = Date(); run.stopRequestedAt = Date(); run.stopBy = "budget"
            x.status = "suspended"; x.reason = try BudgetBook(tx).stops("execution = ?", [.text(id)]).last?.reason
            try tx.save(run); try tx.save(x)
        }
    }
    static func round(_ b: Bench) -> BudgetRound.Report {
        BudgetRound(paths: b.paths, executor: ExecutorSuite.executor(b.paths, ExecutorSuite.FakeLauncher(paths: b.paths)), stopper: nil, windows: { _, _ in nil }, clock: Date.init).run()
    }

    static let suite = TestSuite("lampd: overspending through a hire", [
        H.bench("H1 two yeses to the same role at once, in other words: one life, one cap, the first's") { t, b in
            let one = H.propose(b)
            b.later(1)
            let two = H.propose(b, H.payload.replacingOccurrences(of: "300000", with: "9000000").replacingOccurrences(of: "Follow up.", with: "Other."))
            let group = DispatchGroup()
            for item in [one, two] { group.enter(); DispatchQueue.global().async { H.press(b, item); group.leave() } }
            group.wait()
            let caps = try cap(b)
            let made = H.team(b)?.role("growth")?.settings.tokens
            t.expect(caps.count == 1 && caps[0] == made, "\(caps) \(made ?? -1)")
        },
        H.bench("H2 a hire while its team is at its cap: nothing paid is run, and its item says why; the cap raised, it is tested, charged and ready") { t, b in
            b.probe.fake(stdout: [RoleProbeSuite.initLine, HelloSpendSuite.said(7)])
            let policy = try book(b) { try $0.set(team, .tokens, .week, zone: "UTC", .init(amount: 100), by: "person") }
            try charge(b, 100, role: "cto")
            let item = H.propose(b)
            H.press(b, item)
            t.expectEqual(b.probe.calls, [], "a hello is paid for")
            t.expectEqual(b.role("growth")?.state, .verifying)
            t.expect(b.role("growth")?.error == nil && b.role("growth")?.operation?.verificationFailures == 0, "not its failure")
            t.expectEqual(H.entry(b, item)?.settledAt, nil)
            t.expect(H.words(b, item).last?.contains("reached its cap") == true, H.words(b, item).last ?? "-")
            b.later(600); H.desk(b).round(); H.desk(b).round()
            t.expectEqual(b.probe.calls, [])
            t.expectEqual(H.entry(b, item)?.thread.filter { $0.message.text.contains("not tested yet") }.count, 1, "said once")
            try book(b) { book in
                guard let hard = try book.incidents(open: true).first(where: { $0.threshold == .hard }) else { return t.fail("no incident") }
                try book.raise(hard, to: 900, by: "person")
            }
            b.later(600); H.desk(b).round()
            t.expectEqual(b.probe.calls, ["hello"])
            t.expectEqual(b.role("growth")?.state, .ready)
            t.expectEqual(try book(b) { try $0.observe(policy).ledger }, 107, "and in the cap")
            t.expectEqual(try book(b) { try $0.tx.all(Engine.CostEvent.self, where: "role = 'growth'") }.map { "\($0.project ?? "-")/\($0.role ?? "-") \($0.input)" }, ["core-exec-team/growth 7"])
        },
        H.bench("H9 the cap reached between the look and the hello: not asked, not failed") { t, b in
            let item = H.propose(b)
            var keeper = b.keeper
            keeper.probe?.spend = HelloCosts(paths: b.paths)
            _ = try book(b) { try $0.set(team, .tokens, .week, zone: "UTC", .init(amount: 100), by: "person") }
            var spend = HelloCosts(paths: b.paths)
            var looks = 0
            spend.open = { paths in
                looks += 1
                // The first look is the driver's, the second the hello's own.
                if looks == 2 { try charge(b, 100, role: "cto") }
                return try Store.open(paths)
            }
            keeper.probe?.spend = spend
            RoleHireDesk(paths: b.paths, keeper: keeper, now: { b.now }).run(item)
            var items = ItemDesk(paths: b.paths)
            items.hire = { _ = RoleHireDesk(paths: b.paths, keeper: keeper, now: { b.now }).run($0) }
            let action = RegistroAction(item: item, verb: .answer, option: RoleProposal.add)
            _ = try? items.write(action, device: "phone", now: b.now)
            items.follow(action, device: "phone", now: b.now)
            t.expectEqual(looks, 2)
            t.expectEqual(b.probe.calls, [])
            t.expectEqual(b.role("growth")?.state, .verifying)
            t.expectNil(b.role("growth")?.error)
        },
        H.bench("H3 a name that ended at its cap, hired again with more: what the one before was stopped at does not go on by the yes") { t, b in
            let item = H.propose(b)
            H.press(b, item)
            _ = try book(b) { try $0.set(growth, .tokens, .week, zone: "UTC", .init(amount: 100), by: "person") }
            try stopped(b, "old")
            try charge(b, 100)
            try settle(b, "old")
            let role = b.role("growth")
            t.expectEqual(role?.holds, [.budget])
            _ = try b.keeper.end(project: b.project, role: "growth")
            for _ in 0..<4 { try? b.keeper.pass() }
            t.expectEqual(b.role("growth")?.state, .terminated)
            try? FileManager.default.removeItem(atPath: b.folder + "/agents/growth")
            let sidecar = try String(contentsOfFile: b.folder + "/.lampboard.yaml", encoding: .utf8)
            try sidecar.replacingOccurrences(of: "  growth:\n    tokens: 300000\n", with: "").write(toFile: b.folder + "/.lampboard.yaml", atomically: true, encoding: .utf8)
            b.later(60)
            let again = H.propose(b, H.payload.replacingOccurrences(of: "Follow up.", with: "Anew."))
            H.press(b, again)
            t.expectEqual(b.role("growth")?.state, .ready, H.words(b, again).last ?? "-")
            let caps = try cap(b)
            t.expectEqual(caps, [300000])
            b.later(120)
            t.expectEqual(round(b).resumed, [], "the task of the role that ended")
        },
        H.bench("H4 a raise in flight, the role ended and hired again before it went: the raise's word is not the new role's") { t, b in
            let item = H.propose(b)
            H.press(b, item)
            _ = try book(b) { try $0.set(growth, .tokens, .week, zone: "UTC", .init(amount: 100), by: "person") }
            try stopped(b, "old")
            try charge(b, 100)
            try settle(b, "old")
            try book(b) { book in
                guard let hard = try book.incidents(open: true).first(where: { $0.threshold == .hard }) else { return t.fail("no incident") }
                try book.raise(hard, to: 500, by: "person")
            }
            _ = try b.keeper.end(project: b.project, role: "growth")
            for _ in 0..<4 { try? b.keeper.pass() }
            t.expectEqual(b.role("growth")?.state, .terminated)
            try? FileManager.default.removeItem(atPath: b.folder + "/agents/growth")
            let sidecar = try String(contentsOfFile: b.folder + "/.lampboard.yaml", encoding: .utf8)
            try sidecar.replacingOccurrences(of: "  growth:\n    tokens: 300000\n", with: "").write(toFile: b.folder + "/.lampboard.yaml", atomically: true, encoding: .utf8)
            b.later(60)
            let again = H.propose(b, H.payload.replacingOccurrences(of: "Follow up.", with: "Anew."))
            H.press(b, again)
            t.expectEqual(b.role("growth")?.state, .ready, H.words(b, again).last ?? "-")
            t.expectEqual(round(b).resumed, [], "the old role's task, on the new role's account")
        },
        H.bench("H5 cut after its life began; the person lowers the cap meanwhile: carried on, it stays lowered") { t, b in
            let item = H.propose(b)
            var d = H.desk(b)
            d.planned = {}
            _ = try b.keeper.hire(project: b.project, role: "growth", cap: 300000)
            _ = try book(b) { try $0.set(growth, .tokens, .week, zone: "UTC", .init(amount: 10), by: "person") }
            H.press(b, item)
            t.expectEqual(try cap(b), [10])
            _ = try b.keeper.hire(project: b.project, role: "growth", cap: 900000)
            t.expectEqual(try cap(b), [10])
        },
        H.bench("H6 a cap put off by the person over a role that stands: a second yes does not put one on, nor lifts one on another window") { t, b in
            _ = try book(b) { try $0.set(growth, .tokens, .lifetime, zone: "UTC", .init(amount: 50), by: "person") }
            let item = H.propose(b)
            H.press(b, item)
            let all = try book(b) { try $0.policies().filter { $0.scope == growth } }
            t.expect(all.contains { $0.window == .lifetime && $0.amount == 50 && $0.isActive }, "\(all.map { "\($0.window) \($0.amount)" })")
            try charge(b, 60)
            t.expectEqual(b.gate("growth") == .go, false, "its lifetime cap holds it")
        },
        H.bench("H7 the yes of an agent: refused on every verb, with the cap it asks") { t, b in
            let item = H.propose(b)
            let out = RoleHireDesk(paths: b.paths, keeper: b.keeper, now: { b.now }).answer(project: b.project, role: "growth", yes: true, caller: .agent("x"))
            t.expectEqual(out.code, 2)
            t.expectEqual(try cap(b), [])
            t.expectNotNil(RoleHireDesk.refusal(["item", "answer", "--item", item, "--option", RoleProposal.add], paths: b.paths, caller: .agent("x")))
        },
        H.bench("H8 a hire over a name whose cap is at it, reopened: what was spent in the window still counts") { t, b in
            let item = H.propose(b)
            H.press(b, item)
            try charge(b, 300000)
            t.expectEqual(b.role("growth")?.holds, [.budget])
            _ = try b.keeper.end(project: b.project, role: "growth")
            for _ in 0..<4 { try? b.keeper.pass() }
            let hired = try b.keeper.hire(project: b.project, role: "growth", cap: 300000)
            let seen = try book(b) { book in "\(try book.recheck(BudgetWork(project: b.project, role: "growth", account: "x"))?.reason ?? "free")" }
            t.expectEqual(hired.holds, [.budget], "as its life begins: \(hired.state) \(seen)")
            for _ in 0..<3 { try? b.keeper.pass(trying: true) }
            t.expect(b.gate("growth") != .go, "held: \(b.role("growth")?.state.rawValue ?? "-") \(b.role("growth")?.holds ?? [])")
        },
    ])
}
