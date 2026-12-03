import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The hello of a role's test is paid: capped as a run is, and in the ledger (T-K16).
enum HelloSpendSuite {
    typealias Bench = RoleKeeperSuite.Bench
    static let session = "22222222-2222-4222-8222-222222222222"

    /// A hello's last line, with what it took.
    static func said(_ input: Int) -> String {
        #"{"type":"result","subtype":"success","is_error":false,"result":"hello","session_id":"\#(session)","total_cost_usd":0.001,"modelUsage":{"claude-sonnet-5":{"inputTokens":\#(input),"costUSD":0.001}}}"#
    }
    static func config(_ role: String? = "cto", agent: AgentChoice = .claude) -> ProbeConfig {
        var c = ProbeConfig(agent: agent, folder: "/w/core-exec-team")
        c.project = "core-exec-team"; c.role = role
        return c
    }
    static func report(_ b: Bench, _ flags: Set<String> = []) -> String {
        CostsCommand.run(["period": "all", "by": "role"], flags: flags, paths: b.paths, zone: .current, now: Date().addingTimeInterval(5)).text
    }
    static func test(_ b: Bench) -> TeamCommand.Output {
        RoleCommand.test(paths: b.paths, project: b.project, role: "cto", hello: true, json: false, probe: b.keeper.probe!)
    }
    static func events(_ b: Bench) throws -> [Engine.CostEvent] { try Store.open(b.paths).read { try $0.all(Engine.CostEvent.self) } }

    static let suite = TestSuite("lampd: what a hello costs", [
        RoleHireSuite.bench("`lampd role test` charges its hello to the role, once, as the system's; at the project's cap it is not asked, and says so") { t, b in
            b.probe.fake(stdout: [RoleProbeSuite.initLine, said(40)])
            t.expectEqual(test(b).code == 1, false)
            t.expectEqual(try events(b).map { "\($0.role ?? "-") \($0.input) \($0.microUsd ?? -1) \($0.source)" }, ["cto 40 1000 hello"])
            t.expectEqual(try Store.open(b.paths).read { try CostReports($0).total(CostRange(allTime: true), .init(system: true)).input }, 40)
            _ = try RoleHireSpendSuite.book(b) { try $0.set(.project(b.project), .tokens, .lifetime, zone: "UTC", .init(amount: 40), by: "person") }
            let calls = b.probe.calls.count
            let held = test(b)
            t.expectEqual(b.probe.calls.count, calls, "not asked")
            t.expect(held.code == 3 && held.text.contains("reached its cap"), held.text)
            t.expectEqual(try events(b).count, 1)
        },
        // J6: a new role's test («Respond with hello», 2.4k tokens) stopped it at once on its own cap.
        // theirs: packages/adapters/claude-local/src/server/test.ts#testEnvironment at dadbc495: the probe records no cost against the agent.
        RoleHireSuite.bench("J6: a role's own cap neither refuses its test nor is reached by it: the hello is the system's, in the ledger, apart from the role's work") { t, b in
            b.probe.fake(stdout: [RoleProbeSuite.initLine, said(40)])
            _ = try RoleHireSpendSuite.book(b) { try $0.set(.role(b.project, "cto"), .tokens, .lifetime, zone: "UTC", .init(amount: 30), by: "person") }
            let first = test(b)
            t.expect(!first.text.contains("reached its cap"), first.text)
            t.expectEqual(b.role("cto")?.holds ?? [], [], "not held by its own test")
            t.expectEqual(try events(b).map { "\($0.role ?? "-") \($0.input)" }, ["cto 40"], "charged, and said as the role's")
            let calls = b.probe.calls.count
            _ = test(b)
            t.expectEqual(b.probe.calls.count, calls + 1, "its cap, past by its tests, still lets it be tested")
            t.expectEqual(b.role("cto")?.holds ?? [], [])
        },
        RoleHireSuite.bench("a hello that says no usage, one killed before its end and one of another agent: not known, in words, in JSON and in the gaps; one that could not start is nothing") { t, b in
            let costs = HelloCosts(paths: b.paths)
            guard case .begun(let quiet) = costs.begin(config()), case .begun(let killed) = costs.begin(config("ceo")), case .begun(let other) = costs.begin(config("qa", agent: .codex)),
                  case .begun(let never) = costs.begin(config("none")) else { return t.fail("refused") }
            try costs.end(quiet, config(), ProbeOutput(exitCode: 0, stdout: RoleProbeSuite.initLine + "\n" + RoleProbeSuite.hello))
            try costs.end(other, config("qa", agent: .codex), ProbeOutput(exitCode: 0, stdout: "hello"))
            try costs.end(never, config("none"), nil)
            t.expectEqual(try events(b).count, 0)
            let words = report(b)
            for role in ["cto", "ceo", "qa"] { t.expect(words.contains("core-exec-team/\(role)"), "\(role): \(words)") }
            t.expect(words.contains("tokens not known"), words)
            t.expect(!words.contains("/none"), words)
            let json = (try? JSONSerialization.jsonObject(with: Data(report(b, ["json"]).utf8))) as? [String: Any]
            t.expectEqual(((json?["total"] as? [String: Any])?["unseen"] as? NSNumber)?.intValue, 3, "in the whole too")
            let gaps = report(b, ["gaps"])
            for id in [quiet, killed, other] { t.expect(gaps.contains(id), gaps) }
            // Known of none of them: no cap is reached by it, and none is blocked.
            _ = try RoleHireSpendSuite.book(b) { try $0.set(.project(b.project), .owed, .lifetime, zone: "UTC", .init(amount: 10), by: "person") }
            t.expectNil(costs.refusal(config()))
        },
        RoleHireSuite.bench("its conversation is in its event: the transcript counts nothing of it a second time") { t, b in
            let costs = HelloCosts(paths: b.paths)
            guard case .begun(let id) = costs.begin(config()) else { return t.fail("refused") }
            try costs.end(id, config(), ProbeOutput(exitCode: 0, stdout: RoleProbeSuite.initLine.replacingOccurrences(of: "abc", with: session) + "\n" + said(40)))
            let teams = TeamsConfig.load(b.paths.teamsFile)
            let folder = b.paths.claudeDirectory + "/projects/" + TranscriptCosts.folderName(b.folder)
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let line = #"{"type":"assistant","entrypoint":"sdk-cli","cwd":"\#(b.folder)","timestamp":"\#(EngineRowCodec.stamp(Date()))","message":{"id":"m1","model":"claude-sonnet-5","usage":{"input_tokens":40,"output_tokens":0}}}"#
            try (line + "\n").write(toFile: folder + "/\(session).jsonl", atomically: true, encoding: .utf8)
            _ = CostsCommand.round(paths: b.paths, teams: teams, now: Date())
            _ = CostsCommand.round(paths: b.paths, teams: teams, now: Date().addingTimeInterval(4 * 3600))
            t.expectEqual(try events(b).map(\.input), [40])
        },
        RoleHireSuite.bench("many hellos at once at the edge of a cap, from many processes' stores: each is looked at in the write that begins it") { t, b in
            _ = try RoleHireSpendSuite.book(b) { try $0.set(.project(b.project), .tokens, .lifetime, zone: "UTC", .init(amount: 100), by: "person") }
            let lock = NSLock()
            var asked = 0
            DispatchQueue.concurrentPerform(iterations: 12) { k in
                for _ in 0..<5 {
                    let costs = HelloCosts(paths: b.paths)
                    guard case .begun(let id) = costs.begin(config("w\(k)")) else { continue }
                    lock.withLock { asked += 1 }
                    try? costs.end(id, config("w\(k)"), ProbeOutput(exitCode: 0, stdout: said(50)))
                }
            }
            let total = try events(b).reduce(0) { $0 + $1.input }
            t.expectEqual(total, asked * 50)
            // Past it by those in flight when it was reached: one each, at most.
            t.expect(total >= 100 && total < 100 + 12 * 50, "\(total)")
        },
        RoleHireSuite.bench("what runs that go on hold of a cap is not a hello's to take") { t, b in
            _ = try RoleHireSpendSuite.book(b) { try $0.set(.project(b.project), .tokens, .lifetime, zone: "UTC", .init(amount: 100), by: "person") }
            _ = try CostLedgerSuite.seed(Store.open(b.paths), "going", state: .running, project: b.project, role: "ceo", ended: nil)
            let held = try RoleHireSpendSuite.book(b) { try $0.admit(BudgetWork(project: b.project, role: "ceo", account: "claude:default"), run: "going#1", budget: 100) }
            t.expectNil(held, "the run is admitted, and holds the room")
            guard case .refused(let why) = HelloCosts(paths: b.paths).begin(config()) else { return t.fail("asked") }
            t.expect(why.contains("held by runs that go on"), why)
        },
        RoleHireSuite.bench("a test of settings not saved is capped by the project and charged as the role's") { t, b in
            b.probe.fake(stdout: [RoleProbeSuite.initLine, said(40)])
            func draft() -> TeamCommand.Output {
                RoleTrial.test(paths: b.paths, project: b.project, role: "cto", data: Data("{}".utf8), hello: true, json: false, probe: b.keeper.probe!, unsure: [], caller: .person)
            }
            _ = draft()
            t.expectEqual(try events(b).map { "\($0.role ?? "-") \($0.input)" }, ["cto 40"])
            _ = try RoleHireSpendSuite.book(b) { try $0.set(.project(b.project), .tokens, .lifetime, zone: "UTC", .init(amount: 40), by: "person") }
            let calls = b.probe.calls.count
            t.expect(draft().text.contains("reached its cap"), "said")
            t.expectEqual(b.probe.calls.count, calls, "not asked")
        },
        RoleHireSuite.bench("the caps that cannot be read: nothing is asked") { t, b in
            var costs = HelloCosts(paths: b.paths)
            costs.open = { _ in throw LampDError.io("x") }
            t.expectEqual(costs.begin(config()) == .begun("x"), false)
            _ = try Store.open(b.paths)
            t.expectNotNil(costs.refusal(config()))
        },
        TestCase("T-K16: a first-task interview's run is the system's own cost, apart from the project's work; another run of the role is its work") { t in
            BudgetBookSuite.with(t) { b in
                try b.store.write { _ = try $0.query("INSERT INTO interviews (task, project, role, mode, createdAt) VALUES ('first-shop', 'shop', 'ceo', 'plan', '2026-12-01T10:00:00Z')") }
                for id in ["first-shop", "work"] {
                    try b.run(id)
                    try CostLedgerSuite.result(b.p, id, models: [("m", id == "work" ? 70 : 30, 0)])
                    try b.end(id, .succeeded)
                    _ = try RunCosts(paths: b.p).settle(run: id + "#1")
                }
                let system = try b.store.read { try CostReports($0).total(CostRange(allTime: true), .init(system: true)).input }
                let work = try b.store.read { try CostReports($0).total(CostRange(allTime: true), .init(project: "shop", system: false)).input }
                t.expectEqual(system, 30, "the interview, apart")
                t.expectEqual(work, 70, "the project's work, without it")
                t.expectEqual(try b.store.read { try $0.query("SELECT kind FROM costDetails ORDER BY rowid").compactMap { $0["kind"]?.text } }, ["interview", "work"])
            }
        },
        TestCase("T-K16: a LampMaster round on the Mac is kept by lampd as the system's own, once; an agent cannot write one; a round that says nonsense is refused") { t in
            BudgetBookSuite.with(t) { b in
                let round = LampMasterReceipt(round: "2026-12-01T10:00:00Z", model: "claude-opus-5-5", input: 900, output: 100, costUSD: 0.25, at: Date())
                let desk = SpendDesk(paths: b.p, caller: .person)
                t.expectEqual(desk.answer(SpendAsk(.lampmaster, receipt: round)).ok, true)
                t.expectEqual(desk.answer(SpendAsk(.lampmaster, receipt: round)).words, "already kept", "the same round twice is once")
                t.expectEqual(SpendDesk(paths: b.p, caller: .agent("a run")).answer(SpendAsk(.lampmaster, receipt: LampMasterReceipt(round: "x", model: "m", input: 1, output: 1, costUSD: nil, at: Date()))).ok, false)
                var odd = round
                odd.input = -5
                t.expectEqual(desk.answer(SpendAsk(.lampmaster, receipt: odd)).ok, false)
                let system = try b.store.read { try CostReports($0).total(CostRange(allTime: true), .init(system: true)) }
                t.expectEqual([system.input, system.output, system.owedMicroUsd + system.includedMicroUsd], [900, 100, 250_000])
                t.expectEqual(try b.store.read { try CostReports($0).total(CostRange(allTime: true), .init(system: false)).input }, 0, "nobody's work")
                t.expectEqual(try b.store.read { try $0.query("SELECT kind FROM costDetails").compactMap { $0["kind"]?.text } }, ["lampmaster"])
            }
        },
    ])
}
