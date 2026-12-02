import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// T-L06, T-H02, T-H03, T-H05, T-H10, T-H12: a yes that makes a role, once, tested, and
/// what a passed test is worth. Paperclip's agent-harness-verification-preflight.test.ts,
/// lifecycle.test.ts, approvals-service.test.ts, approval-routes-idempotency.test.ts,
/// agents-pending-approval-config.test.ts and agent-permissions-routes.test.ts.
enum RoleHireSuite {

    typealias Bench = RoleKeeperSuite.Bench
    static let payload = #"{"role":"growth","name":"Growth","why":"Nobody follows up.","instructions":"Follow up.","tokens":300000,"reportsTo":"cto"}"#

    static func bench(_ name: String, _ body: @escaping (Assertions, Bench) throws -> Void) -> TestCase {
        TestCase(name) { t in
            let b = Bench()
            defer { b.remove() }
            b.probe.fake(stdout: [RoleProbeSuite.initLine, RoleProbeSuite.hello])
            do { try body(t, b) } catch { t.fail("threw: \(error)") }
        }
    }

    static func desk(_ b: Bench) -> RoleHireDesk { RoleHireDesk(paths: b.paths, keeper: b.keeper, now: { b.now }) }
    static func store(_ b: Bench) -> RegistroStore { RegistroStore(paths: b.paths) }
    static func entry(_ b: Bench, _ item: String) -> RegistroState.Entry? { store(b).state()[item] }

    /// `lampd item new --kind role_proposal`, as an agent writes it; the item's id.
    @discardableResult
    static func propose(_ b: Bench, _ json: String = payload, role: String = "ceo") -> String {
        let said = RegistroCommand.voce(["new", "--kind", "role_proposal", "--project", b.project, "--role", role, "--title", "Add a role", "--proposal", json],
                                        now: b.now, teams: TeamsConfig.load(b.paths.teamsFile), state: store(b).state())
        guard case .wrote(let events, let echo) = said else { return "refused" }
        try? store(b).append(events)
        return RegistroCommand.storedId(events, echo: echo, in: store(b).state())
    }

    /// The press on a device, as the Mac's link and the phone's `v1` carry it out.
    static func press(_ b: Bench, _ item: String, _ option: String = RoleProposal.add, device: String = "phone") {
        var items = ItemDesk(paths: b.paths)
        items.hire = { desk(b).run($0) }
        let action = RegistroAction(item: item, verb: .answer, option: option)
        _ = try? items.write(action, device: device, now: b.now)
        items.follow(action, device: device, now: b.now)
    }

    static func hire(_ b: Bench, _ item: String) -> RoleHireDesk.Hire? { try? Store.open(b.paths).read { try $0.get(RoleHireDesk.Hire.self, item) } }
    static func team(_ b: Bench) -> TeamPackage? { TeamFolder.check(folder: b.folder).team }
    static func words(_ b: Bench, _ item: String) -> [String] { entry(b, item)?.thread.filter { $0.message.name == "lampd" }.map(\.message.text) ?? [] }

    static let suite = TestSuite("lampd: a yes that makes a role", waiting + yes + again + fails + may + proofs)

    static let waiting: [TestCase] = [
        bench("in an org chart a role's proposal goes to its director, who brings the same words to the person; only that one is a yes to a role") { t, b in
            let role = propose(b, role: "cto")
            t.expect(role.hasSuffix(" (to the director)"), role)
            let blocked = String(role.prefix { $0 != " " })
            t.expectEqual(b.keeper.proposed(b.project).count, 0)
            b.later(1)
            let item = propose(b)
            t.expect(item != blocked && entry(b, item)?.item.kind == .roleProposal, item)
            t.expectEqual(propose(b, role: "cto"), item, "asked again by the role: the person has it")
            press(b, item)
            t.expectEqual(b.role("growth")?.state, .ready)
            t.expectEqual(entry(b, blocked)?.isOpen, false, "the same words ask for what is there")
            t.expectEqual(entry(b, blocked).flatMap { RoleProposal.stage(of: $0) }, .withdrawn)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › does not prepare a proposed hire until approval
        bench("lifecycle.test.ts :703 nothing is prepared of a proposed role until the yes; it is on the list, inert") { t, b in
            let before = try FileManager.default.subpathsOfDirectory(atPath: b.folder).sorted()
            let item = propose(b)
            RoleHireDesk.round(paths: b.paths, now: b.now)
            desk(b).round()
            t.expectEqual(try FileManager.default.subpathsOfDirectory(atPath: b.folder).sorted(), before)
            t.expectNil(try b.store.standing("core-exec-team/growth"))
            t.expectEqual(b.probe.calls, [])
            t.expect(RoleCommand.list(project: b.project, json: false, keeper: b.keeper).text.contains("core-exec-team/growth: proposed, waits for your yes (\(item))"))
            t.expectEqual(b.keeper.proposed(b.project).map(\.role), ["growth"])
            t.expectEqual(b.keeper.proposed("other").count, 0)
        },
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › blocks direct agent creation for authenticated company members without agent create permission
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › rejects direct agent creation when new agents require board approval
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › allows direct agent creation for authenticated board users with agent create permission when approval is not required
        bench("agent-permissions-routes.test.ts :1256, :1387 an agent adds no role to a team that is there; :1348 the person does; applied as it stands it changes nothing") { t, b in
            let (files, _) = TeamFolder.read(folder: b.folder)
            guard case .files(let new) = RoleHire.plan(try! RoleProposal.read(Data(payload.utf8), project: "x").get(), files: files, folder: "core-exec-team") else { return t.fail("no plan") }
            let more = files.merging(new) { $1 }, agent = Caller.agent("x")
            t.expect(RoleGate.applyRefusal(paths: b.paths, folder: b.folder, files: more, caller: agent)?.hasPrefix("growth: a new role is the person's to add") == true)
            t.expectNil(RoleGate.applyRefusal(paths: b.paths, folder: b.folder, files: more, caller: .person))
            t.expectNil(RoleGate.applyRefusal(paths: b.paths, folder: b.folder, files: files, caller: agent), "as it stands on the disk")
            // A team made new is proposed to the person as its folder holds it (G9): its files are not written by the apply.
            t.expect(RoleGate.applyRefusal(paths: b.paths, folder: b.folder + "-new", files: files, caller: agent)?.contains("is not a team yet") == true, "a team made new, with files")
            t.expectNil(RoleGate.applyRefusal(paths: b.paths, folder: b.folder + "-new", files: nil, caller: agent), "as its folder holds it: proposed")
            t.expectEqual(RoleGate.isNew(paths: b.paths, folder: b.folder + "-new", caller: agent), "x")
            t.expectNil(RoleGate.isNew(paths: b.paths, folder: b.folder + "-new", caller: .person))
            // Written by hand into the folder, and registered without files: the same.
            try TeamFolder.write(new, to: b.folder)
            t.expect(RoleGate.applyRefusal(paths: b.paths, folder: b.folder, files: nil, caller: agent) != nil)
        },
        bench("an agent answers no proposal, by any verb; the person does; an agent answers its other items as ever") { t, b in
            let item = propose(b)
            for verb in ["answer", "close", "settle", "did", "reopen", "change", "undo", "resolve"] {
                t.expect(RoleHireDesk.refusal(["item", verb, "--item", item], paths: b.paths, caller: .agent("x"))?.contains("is the person's to answer") == true, verb)
                t.expectNil(RoleHireDesk.refusal(["item", verb, "--item", item], paths: b.paths, caller: .person), verb)
            }
            t.expectNil(RoleHireDesk.refusal(["item", "withdraw", "--item", item], paths: b.paths, caller: .agent("x")), "its own it may take back")
            t.expectNil(RoleHireDesk.refusal(["item", "answer", "--item", "other"], paths: b.paths, caller: .agent("x")))
            t.expectEqual(desk(b).answer(project: b.project, role: "growth", yes: true, caller: .agent("x")).code, 2)
            t.expectEqual(entry(b, item)?.isOpen, true)
        },
        // theirs: server/src/services/approvals.ts#withdraw at dadbc495
        bench("approvals.ts withdraw (T-H10): taken back while it is open, once, and it is no yes; after a yes there is nothing to take back") { t, b in
            let item = propose(b)
            func withdraw() { if case .wrote(let events, _) = RegistroCommand.voce(["withdraw", "--item", item], now: b.now, state: store(b).state()) { try? store(b).append(events) } }
            withdraw(); b.later(1); withdraw()
            t.expectEqual(entry(b, item).flatMap { RoleProposal.stage(of: $0) }, .withdrawn)
            press(b, item)
            t.expectNil(desk(b).run(item))
            t.expectNil(team(b)?.role("growth"))
            b.later(1)
            let second = propose(b, payload.replacingOccurrences(of: "growth", with: "design"))
            press(b, second); b.later(5)
            if case .wrote(let events, _) = RegistroCommand.voce(["withdraw", "--item", second], now: b.now, state: store(b).state()) { try store(b).append(events) }
            t.expectNotNil(team(b)?.role("design"))
            t.expectEqual(b.role("design")?.state, .ready)
        },
    ]

    static let yes: [TestCase] = [
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › uses the same %s hire decision for an agent and its approval
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › allows board users to directly approve pending agents
        bench("lifecycle.test.ts :715 and agent-permissions-routes.test.ts :1635 a yes from a phone writes the role as proposed, tests it, and then it is ready; the item is settled") { t, b in
            let item = propose(b)
            press(b, item)
            t.expectEqual(team(b)?.role("growth"), try RoleProposal.read(Data(payload.utf8), project: b.project).get().teamRole)
            t.expectEqual(TeamsConfig.load(b.paths.teamsFile).projects[b.project]?.roles, ["ceo", "cto", "growth", "qa"].sorted { a, c in a < c }, "in teams.json")
            t.expectEqual(b.role("growth")?.state, .ready)
            t.expectEqual(b.gate("growth"), .go)
            t.expectEqual(b.probe.calls, ["hello"], "tested, once")
            t.expectEqual(b.probe.read("stdin"), "Respond with hello.")
            t.expectEqual(hire(b, item)?.state, .ready)
            t.expectEqual(entry(b, item)?.result, "Growth is in the team, tested and ready")
            t.expectNotNil(entry(b, item)?.settledAt)
            t.expectEqual(team(b)?.roles.count, 4)
        },
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › resolves the linked hire approval when approving from the agent detail page
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › rejects direct approval for agents that are not pending approval
        // theirs: server/src/__tests__/approvals-service.test.ts › approvalService.findOpenHireApprovalForAgent › returns the open hire approval the company/type/status/agentId filter yields
        // theirs: server/src/__tests__/approvals-service.test.ts › approvalService.findOpenHireApprovalForAgent › returns null when no open approval matches the agent
        bench("agent-permissions-routes.test.ts :1676 a yes said to the role is the yes to its item; :1945 a role nobody proposed is refused; approvals-service.test.ts :180, :197 the one open proposal of that role") { t, b in
            let item = propose(b)
            t.expectEqual(desk(b).answer(project: b.project, role: "nobody", yes: true, caller: .person).code, 2)
            t.expectEqual(desk(b).answer(project: b.project, role: "qa", yes: true, caller: .person).code, 2, "one that is there was not proposed")
            let out = desk(b).answer(project: b.project, role: "growth", yes: true, caller: .person)
            t.expectEqual(out.code, 0, out.text)
            t.expectEqual(entry(b, item)?.answer, RoleProposal.add)
            t.expectEqual(b.role("growth")?.state, .ready)
            t.expectEqual(desk(b).answer(project: b.project, role: "growth", yes: true, caller: .person).code, 2, "answered, it waits no more")
        },
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › rejects the linked hire approval when terminating a still-pending agent without double-terminating
        bench("agent-permissions-routes.test.ts :1714, lifecycle.test.ts «Reject» not now, said to the item or to the role, writes nothing and is final") { t, b in
            let item = propose(b)
            t.expectEqual(desk(b).answer(project: b.project, role: "growth", yes: false, caller: .person).code, 0)
            t.expectEqual(entry(b, item).flatMap { RoleProposal.stage(of: $0) }, .notNow)
            desk(b).round(); b.later(120); desk(b).round()
            t.expectNil(team(b)?.role("growth"))
            t.expectNil(try b.store.standing("core-exec-team/growth"))
            t.expectEqual(b.probe.calls, [])
        },
        // theirs: server/src/__tests__/agents-pending-approval-config.test.ts › pending approval agent config integrity › freezes generic pending hire config and reapplies the approval snapshot on activation
        // theirs: server/src/__tests__/agent-skills-routes.test.ts › agent skill routes › preserves hire source issues, icons, desired skills, and approval payload details
        bench("agents-pending-approval-config.test.ts :92 and agent-skills-routes.test.ts :1445 what is made is what was said yes to, frozen then: title, skills, settings, where it comes from") { t, b in
            let full = #"{"role":"growth","name":"Growth","why":"w","instructions":"Follow up.","tokens":7,"reportsTo":"ceo","title":"Head","skills":["seo"],"wake":"timer","every":90,"runs":"tmux","permissions":"skip","from":["i-1"],"tools":["mail"]}"#
            let item = propose(b, full)
            press(b, item)
            t.expectEqual(team(b)?.role("growth"), try RoleProposal.read(Data(full.utf8), project: "x").get().teamRole)
            t.expectEqual(hire(b, item)?.proposal, try RoleProposal.read(Data(full.utf8), project: "x").get())
            // Made, another yes in other words changes nothing of it, and is told so.
            b.later(60)
            let other = propose(b, full.replacingOccurrences(of: "Follow up.", with: "Other."))
            press(b, other)
            t.expectEqual(words(b, other).last, "Growth is not ready: growth is already a role of core-exec-team")
            t.expectEqual(team(b)?.role("growth"), try RoleProposal.read(Data(full.utf8), project: "x").get().teamRole)
            t.expectEqual(b.role("growth")?.state, .ready)
        },
        bench("the Mac's link, the phone's v1 and the command line come to the same desk; a second yes, from another device, does nothing") { t, b in
            let item = propose(b)
            press(b, item, device: "phone")
            let files = try FileManager.default.subpathsOfDirectory(atPath: b.folder).sorted(), calls = b.probe.calls.count, version = b.role("growth")?.version
            press(b, item, device: "mac"); desk(b).run(item); desk(b).round()
            t.expectEqual(try FileManager.default.subpathsOfDirectory(atPath: b.folder).sorted(), files)
            t.expectEqual(b.probe.calls.count, calls)
            t.expectEqual(b.role("growth")?.version, version)
            t.expectEqual(store(b).state().all.filter { $0.item.kind == .roleProposal }.count, 1)
        },
    ]

    static let again: [TestCase] = [
        // theirs: server/src/__tests__/approvals-service.test.ts › approvalService resolution idempotency › treats repeated approve retries as no-ops after another worker resolves the approval
        // theirs: server/src/__tests__/approvals-service.test.ts › approvalService resolution idempotency › treats repeated reject retries as no-ops after another worker resolves the approval
        // theirs: server/src/__tests__/approvals-service.test.ts › approvalService resolution idempotency › still performs side effects when the resolution update is newly applied
        // theirs: server/src/__tests__/approval-routes-idempotency.test.ts › approval routes idempotent retries › does not emit duplicate approval side effects when approve is already resolved
        // theirs: server/src/__tests__/approval-routes-idempotency.test.ts › approval routes idempotent retries › does not emit duplicate rejection logs when reject is already resolved
        bench("approvals-service.test.ts :84, :99, :113 and approval-routes-idempotency.test.ts :146, :177 carried once, however many find it; said once") { t, b in
            let item = propose(b)
            press(b, item, RoleProposal.add)
            let events = (try String(contentsOfFile: b.paths.registroFile, encoding: .utf8)).split(separator: "\n").count
            for _ in 0..<3 { desk(b).round(); desk(b).run(item) }
            t.expectEqual((try String(contentsOfFile: b.paths.registroFile, encoding: .utf8)).split(separator: "\n").count, events, "nothing more is written")
            t.expectEqual(b.probe.calls, ["hello"])
            // Four at once, from a yes nobody has carried yet.
            let second = propose(b, payload.replacingOccurrences(of: "growth", with: "design"))
            let action = RegistroAction(item: second, verb: .answer, option: RoleProposal.add)
            _ = try ItemDesk(paths: b.paths).write(action, device: "phone", now: b.now)
            b.probe.install("claude", "PATH=/usr/bin:/bin; echo hello >> \"\(b.probe.root)/calls\"; cat >/dev/null; sleep 0.4; echo '\(RoleProbeSuite.hello)'")
            let group = DispatchGroup()
            for n in 0..<4 { let d = desk(b); DispatchQueue.global().asyncAfter(deadline: .now() + Double(n) * 0.1, execute: DispatchWorkItem { group.enter(); d.run(second); group.leave() }) }
            usleep(500_000)
            group.wait()
            t.expectEqual(words(b, second), [], "none of the four took another's work for work cut short")
            t.expectEqual(b.role("design")?.state, .ready)
            t.expectEqual(b.probe.calls.count, 2, "one more hello")
        },
        bench("a yes nobody carried (the service was down, the phone's line fell) is carried by the round; those of before this machine knew how are not touched") { t, b in
            let old = propose(b, payload.replacingOccurrences(of: "growth", with: "older"))
            _ = try ItemDesk(paths: b.paths).write(RegistroAction(item: old, verb: .answer, option: RoleProposal.add), device: "phone", now: b.now)
            b.later(3600)
            desk(b).round()
            t.expectNil(team(b)?.role("older"), "the Mac's, of before")
            t.expectNil(hire(b, old))
            b.later(10)
            let item = propose(b)
            _ = try ItemDesk(paths: b.paths).write(RegistroAction(item: item, verb: .answer, option: RoleProposal.add), device: "phone", now: b.now)
            b.later(120)
            desk(b).round()
            t.expectEqual(b.role("growth")?.state, .ready)
            t.expectNil(team(b)?.role("older"))
        },
        bench("STOP, or the project's, holds a yes before anything of it is written; lifted, the round carries it") { t, b in
            let switches = RegistroSwitches(paths: b.paths)
            let item = propose(b)
            try switches.setStopped(project: b.project, true)
            desk(b).round()
            press(b, item)
            t.expectNil(team(b)?.role("growth"))
            t.expectEqual(b.probe.calls, [])
            t.expectEqual(hire(b, item)?.state, .approved)
            try switches.setStopped(project: b.project, false)
            b.later(120); desk(b).round()
            t.expectEqual(b.role("growth")?.state, .ready)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › rolls back the approval and agent together when activation fails
        bench("lifecycle.test.ts :729 cut short at each step: what was done is found done, nothing is done twice, a hello begun is not begun again") { t, b in
            let p = try RoleProposal.read(Data(payload.utf8), project: b.project).get()
            // The yes taken, nothing written.
            let item = propose(b)
            _ = try ItemDesk(paths: b.paths).write(RegistroAction(item: item, verb: .answer, option: RoleProposal.add), device: "phone", now: b.now)
            let engine = try Store.open(b.paths)
            let taken = try desk(b).take(entry(b, item)!, proposal: p, answeredAt: entry(b, item)!.closed!.at, in: engine)!
            // The files written, and then the process gone.
            guard case .files(let new) = RoleHire.plan(p, files: TeamFolder.read(folder: b.folder).files, folder: "core-exec-team") else { return t.fail("no plan") }
            try TeamFolder.write(new, to: b.folder)
            t.expect(!b.gate("growth").goes || !(TeamsConfig.load(b.paths.teamsFile).projects[b.project]?.roles?.contains("growth") ?? false), "not a role yet")
            // Its life begun, and gone again before its name is in teams.json.
            try b.keeper.hire(project: b.project, role: "growth")
            t.expect(!b.gate("growth").goes)
            let written = try desk(b).write(taken, engine)
            t.expectEqual(written.state, .written)
            t.expect(!b.gate("growth").goes, "in the team and not tried")
            // The test begun, and gone.
            var begun = written; begun.state = .trying
            try engine.write { try $0.save(begun) }
            let done = desk(b).run(item)
            t.expectEqual(done?.state, .failed)
            t.expectEqual(b.probe.calls, [], "a hello is not spent again by itself")
            t.expect(words(b, item).first?.contains("its test was cut short") == true, words(b, item).joined())
            t.expectEqual(entry(b, item)?.isOpen, true, "the person's again")
            // Their word again: tested now.
            b.later(5); press(b, item)
            t.expectEqual(b.role("growth")?.state, .ready)
            t.expectEqual(b.probe.calls, ["hello"])
            t.expectEqual(team(b)?.roles.filter { $0.slug == "growth" }.count, 1)
        },
    ]

    static let fails: [TestCase] = [
        bench("a test that fails leaves the role out of ready and the item the person's again, with why; mended and said yes to again, it is ready") { t, b in
            b.probe.fake(stderr: "Please run claude login sk-fake-LEAK", exit: 1)
            let item = propose(b)
            press(b, item)
            t.expectEqual(hire(b, item)?.state, .failed)
            t.expectEqual(b.role("growth")?.state, .verifying)
            t.expect(!b.gate("growth").goes)
            t.expectEqual(words(b, item).count, 1)
            t.expect((words(b, item).first ?? "").hasPrefix("Growth is not ready: The role's test failed. Authentication failed."), words(b, item).joined())
            t.expect(!words(b, item).joined().contains("LEAK"))
            t.expectEqual(entry(b, item)?.isOpen, true)
            b.later(120); desk(b).round(); desk(b).round()
            t.expectEqual(words(b, item).count, 1, "said once, and not tried again by itself")
            t.expectEqual(b.probe.calls.count, 1)
            b.probe.fake(stdout: [RoleProbeSuite.initLine, RoleProbeSuite.hello])
            t.expectNil(desk(b).run(item), "open, it has no yes")
            b.later(5); press(b, item)
            t.expectEqual(b.role("growth")?.state, .ready)
            t.expectEqual(entry(b, item)?.result, "Growth is in the team, tested and ready")
            t.expectEqual(words(b, item).count, 1, "nothing more is said of the failure")
        },
        // theirs: server/src/modules/agent-lifecycle/adapters/approvals.ts#hireApprovalService at dadbc495 (one approval, its hire carried and settled)
        bench("T-H05, the collaudo's red (02/12): its test failed, then `role retry` makes the role ready: the one yes is settled at once, no second yes asked") { t, b in
            b.probe.fake(stderr: "The agent's program was not found", exit: 1)
            let item = propose(b)
            press(b, item)
            t.expectEqual(hire(b, item)?.state, .failed)
            t.expectEqual(entry(b, item)?.isOpen, true)
            b.probe.fake(stdout: [RoleProbeSuite.initLine, RoleProbeSuite.hello])
            b.later(5)
            let retried = RoleCommand.ask(.retry, project: b.project, role: "growth", caller: .person, keeper: b.keeper)
            t.expectEqual(retried.code, 0, retried.text)
            t.expectEqual(b.role("growth")?.state, .ready)
            t.expectEqual(entry(b, item)?.isOpen, false, "the proposal still waits for a yes after the retry")
            t.expectEqual(entry(b, item)?.result, "Growth is in the team, tested and ready")
            t.expect(b.keeper.proposed(b.project).isEmpty, "\(b.keeper.proposed(b.project))")
            t.expectEqual(hire(b, item)?.state, .ready)
        },
        bench("a yes that failed, then withdrawn and asked in other words: the next yes makes those") { t, b in
            let item = propose(b, payload.replacingOccurrences(of: "cto", with: "gone"))
            press(b, item)
            t.expectEqual(hire(b, item)?.state, .failed)
            let state = hire(b, item)
            t.expectEqual(desk(b).run(item)?.state, nil, "and a failed one is not run for nothing")
            t.expectEqual(hire(b, item), state)
            // The same item asked anew (D200): other words in it, and a new yes.
            let fixed = try RoleProposal.read(Data(payload.utf8), project: b.project).get()
            b.later(5); press(b, item)
            let engine = try Store.open(b.paths)
            guard let entry = entry(b, item) else { return t.fail("no item") }
            let taken = try desk(b).take(entry, proposal: fixed, answeredAt: b.now.addingTimeInterval(60), in: engine)
            t.expectEqual(taken?.proposal, fixed)
            t.expectEqual(taken?.state, .approved)
            t.expectNil(taken?.reason)
        },
        bench("a role there already, word for word, is not taken for this yes's: not one of old, not one that stands") { t, b in
            let old = team(b)!.role("qa")!
            let same = RoleProposal(role: "qa", name: old.name, why: "w", instructions: old.instructions, tokens: old.settings.tokens ?? 1, reportsTo: old.reportsTo, title: old.title, skills: old.skills)
            let json = String(decoding: try JSONEncoder().encode(same), as: UTF8.self)
            let item = propose(b, json)
            press(b, item)
            t.expectEqual(words(b, item).last, "\(old.name) is not ready: qa is already a role of core-exec-team")
            t.expectNil(try b.store.standing("core-exec-team/qa"), "its life is not begun over it")
            t.expectEqual(b.gate("qa"), .go)
            // One that stands by a hire of its own.
            b.later(5)
            let made = propose(b)
            press(b, made); b.later(5)
            let version = b.role("growth")?.version
            let again = propose(b)
            t.expect(again != made, again)
            press(b, again)
            t.expectEqual(words(b, again).last, "Growth is not ready: growth is already a role of core-exec-team")
            t.expectEqual(b.role("growth")?.version, version)
            t.expectEqual(b.probe.calls, ["hello"])
        },
        bench("two yeses in one second are two: the second, after the first failed, is tried, however often") { t, b in
            b.probe.fake(stderr: "Please run claude login", exit: 1)
            let item = propose(b)
            press(b, item); press(b, item); press(b, item)
            t.expectEqual(b.probe.calls.count, 3)
            t.expectEqual(words(b, item).count, 3)
            t.expectEqual(entry(b, item)?.isOpen, true, "never left closed and unmade")
            b.probe.fake(stdout: [RoleProbeSuite.initLine, RoleProbeSuite.hello])
            press(b, item)
            t.expectEqual(b.role("growth")?.state, .ready)
            t.expectNotNil(entry(b, item)?.settledAt)
        },
        bench("a failure whose words were lost, the process gone before them, is said by the round; said again it is the same words") { t, b in
            desk(b).round()
            let item = propose(b)
            _ = try ItemDesk(paths: b.paths).write(RegistroAction(item: item, verb: .answer, option: RoleProposal.add), device: "phone", now: b.now)
            let engine = try Store.open(b.paths)
            guard let found = entry(b, item), let at = found.closed?.at,
                  let taken = try desk(b).take(found, proposal: try RoleProposal.read(Data(payload.utf8), project: "x").get(), answeredAt: at, in: engine) else { return t.fail("not taken") }
            let failed = try desk(b).fail(taken, "why", engine)
            t.expectEqual(words(b, item), [])
            b.later(120); desk(b).round()
            t.expectEqual(words(b, item), ["Growth is not ready: why"])
            t.expectEqual(entry(b, item)?.isOpen, true)
            try desk(b).say(failed, engine); try desk(b).say(failed, engine)
            t.expectEqual(words(b, item), ["Growth is not ready: why"])
            t.expectEqual(b.probe.calls, [], "and nothing is tried for it")
            t.expectEqual(hire(b, item)?.state, .failed)
        },
        bench("a team that does not register is said, and the role is not startable") { t, b in
            let item = propose(b)
            try FileManager.default.removeItem(atPath: b.paths.teamsFile)
            try FileManager.default.createDirectory(atPath: b.paths.teamsFile + ".lock", withIntermediateDirectories: true)
            let entry = TeamsConfig.Team(mode: .org, director: "ceo", folder: b.folder, roles: ["ceo", "cto", "qa"])
            try TeamsConfig(projects: [b.project: entry]).encoded().write(to: URL(fileURLWithPath: b.paths.teamsFile))
            press(b, item)
            t.expectEqual(hire(b, item)?.state, .failed)
            t.expect(words(b, item).last?.contains("teams.json not written") == true, words(b, item).joined())
            t.expect(!b.gate("growth").goes)
            t.expectEqual(b.probe.calls, [])
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › rolls back a hire and its grants when hire initialization fails
        bench("lifecycle.test.ts :403 a role that cannot be written is not begun: a name taken, a boss that is gone, a project with no team; nothing stays") { t, b in
            for (json, why) in [(payload.replacingOccurrences(of: "growth", with: "qa"), "qa is already a role of core-exec-team"),
                                (payload.replacingOccurrences(of: "cto", with: "gone"), "which is not a role of")] {
                let before = try FileManager.default.subpathsOfDirectory(atPath: b.folder).sorted()
                let sidecar = try String(contentsOfFile: b.folder + "/.lampboard.yaml", encoding: .utf8)
                let item = propose(b, json)
                press(b, item)
                t.expect(words(b, item).first?.contains(why) == true, words(b, item).joined())
                t.expectEqual(entry(b, item)?.isOpen, true)
                t.expectEqual(try FileManager.default.subpathsOfDirectory(atPath: b.folder).sorted(), before)
                t.expectEqual(try String(contentsOfFile: b.folder + "/.lampboard.yaml", encoding: .utf8), sidecar)
                t.expectNil(try b.store.standing("core-exec-team/growth"))
                t.expectEqual(try String(contentsOfFile: b.folder + "/agents/qa/AGENTS.md", encoding: .utf8).contains("Follow up"), false, "qa is not written over")
                if case .wrote(let events, _) = RegistroCommand.voce(["withdraw", "--item", item], now: b.now, state: store(b).state()) { try store(b).append(events) }
                b.later(1)
            }
            try? TeamsConfig(projects: [:]).encoded().write(to: URL(fileURLWithPath: b.paths.teamsFile))
            let item = propose(b)
            press(b, item)
            t.expect(words(b, item).last?.contains("core-exec-team has no team here") == true, words(b, item).joined())
        },
        bench("a role that ended may be asked for again under its name: another life, with nothing proved and nothing held") { t, b in
            press(b, propose(b))
            t.expectEqual(b.ask(.terminate, "growth").code, 0)
            try FileManager.default.removeItem(atPath: b.folder + "/agents/growth")
            let sidecar = try String(contentsOfFile: b.folder + "/.lampboard.yaml", encoding: .utf8)
            try sidecar.replacingOccurrences(of: "  growth:\n    tokens: 300000\n", with: "").write(toFile: b.folder + "/.lampboard.yaml", atomically: true, encoding: .utf8)
            t.expectEqual(TeamCommand.apply(paths: b.paths, folder: b.folder, change: nil, now: b.now).code, 0)
            b.later(5)
            let item = propose(b, payload.replacingOccurrences(of: "Follow up.", with: "Anew."))
            press(b, item)
            t.expectEqual(b.role("growth")?.state, .ready)
            t.expectEqual(b.probe.calls.count, 2)
            t.expectEqual(team(b)?.role("growth")?.instructions, "Anew.")
            // And word for word the first again, once this one is over too.
            t.expectEqual(b.ask(.terminate, "growth").code, 0)
            b.later(5)
            let third = propose(b)
            t.expect(third != item && entry(b, third)?.isOpen == true, "another question")
        },
        // theirs: server/src/__tests__/budgets-history.test.ts › budget history for deleted scopes › keeps current budgets and deleted %s policy/incident history readable without changing stored rows
        bench("budgets-history.test.ts :34 (T-L18) a role's end closes its caps in the write that ends it, and nobody else's; a life anew under its name may be capped, and is not until the person says") { t, b in
            press(b, propose(b))
            let engine = try Store.open(b.paths), scope = BudgetScope.role(b.project, "growth"), other = BudgetScope.role(b.project, "qa")
            func cap(_ scope: BudgetScope, _ amount: Int) -> Bool {
                (try? engine.write { tx in try BudgetBook(tx).set(scope, .tokens, .month, zone: "UTC", .init(amount: amount), by: "person") }) != nil
            }
            func caps(_ scope: BudgetScope) throws -> BudgetPolicy? { try engine.write { try BudgetBook($0).policies().first { $0.scope == scope && $0.window == .month } } }
            t.expect(cap(scope, 100) && cap(other, 100))
            _ = b.ask(.pause, "growth"); _ = b.ask(.resume, "growth")
            t.expectEqual(try caps(scope)?.closed, false, "a pause ends nothing")
            t.expectEqual(b.ask(.terminate, "growth").code, 0)
            t.expectEqual(b.role("growth")?.state, .terminated)
            t.expectEqual(try caps(scope)?.closed, true)
            t.expectEqual(try caps(scope)?.amount, 100, "kept to be read")
            t.expectEqual(try caps(other)?.closed, false)
            t.expect(!cap(scope, 200))
            let log = { try engine.read { try $0.query("SELECT action FROM budgetLog WHERE policy LIKE '%growth%month%' ORDER BY rowid").compactMap { $0["action"]?.text } } }
            t.expectEqual(try log(), ["set", "closed"])
            try b.keeper.hire(project: b.project, role: "growth")
            t.expectEqual(try caps(scope)?.closed, false)
            t.expectEqual(try caps(scope)?.isActive, false)
            t.expectEqual(try caps(other)?.amount, 100)
            t.expectEqual(try log(), ["set", "closed", "reopened"])
            t.expect(cap(scope, 200))
            t.expectEqual(try caps(scope)?.isActive, true)
        },
        bench("a life is begun where there is none or it is over, and nowhere else") { t, b in
            for state in RoleState.allCases {
                let id = "core-exec-team/s-\(state.rawValue)"
                try b.store.update(id) { _ in RoleStanding(id: id, state: state, holds: [.manual], version: 1, operation: RoleOperation(id: "old"), updatedAt: b.now) }
                let after = try b.keeper.hire(project: b.project, role: "s-\(state.rawValue)")
                switch state {
                case .terminated, .rejected:
                    t.expectEqual(after.state, .preparing, state.rawValue); t.expectEqual(after.holds, [], state.rawValue)
                case .pendingApproval: t.expectEqual(after.state, .preparing, state.rawValue)
                default: t.expectEqual(after.state, state, state.rawValue); t.expectEqual(after.operation?.id, "old", state.rawValue)
                }
            }
        },
        bench("a role paused while it was being hired is ready only after it is resumed") { t, b in
            desk(b).round()
            let item = propose(b)
            _ = try ItemDesk(paths: b.paths).write(RegistroAction(item: item, verb: .answer, option: RoleProposal.add), device: "phone", now: b.now)
            let engine = try Store.open(b.paths)
            let taken = try desk(b).take(entry(b, item)!, proposal: try RoleProposal.read(Data(payload.utf8), project: "x").get(), answeredAt: entry(b, item)!.closed!.at, in: engine)!
            _ = try desk(b).write(taken, engine)
            _ = b.ask(.pause, "growth")
            b.later(5)
            t.expectEqual(desk(b).run(item)?.state, .written)
            t.expectEqual(b.probe.calls, [])
            _ = b.ask(.resume, "growth")
            b.later(120); desk(b).round()
            t.expectEqual(b.role("growth")?.state, .ready)
        },
    ]

    static let may: [TestCase] = [
        // theirs: server/src/__tests__/agent-permissions-service.test.ts › agent permissions service › grants agent-creation authority to new agents by default
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › tells a denied agent that its hiring denial is final and where a person can act via %s
        bench("agent-permissions-service.test.ts :14 a role may propose another until the person says no; agent-permissions-routes.test.ts :1282 then it is told, and that it is final") { t, b in
            func refused(_ role: String = "cto") -> String? {
                RoleHireDesk.refusal(["item", "new", "--kind", "role_proposal", "--project", b.project, "--role", role], paths: b.paths, caller: .agent("x"))
            }
            t.expectNil(refused())
            t.expectEqual(RoleMay.set(paths: b.paths, project: b.project, role: "cto", proposes: false, caller: .person).code, 0)
            t.expect(refused()?.contains("cto may not propose a role") == true && refused()?.contains("that is final") == true, refused() ?? "")
            t.expect(refused()?.contains("lampd role may --project core-exec-team --role cto --propose on") == true)
            t.expectNil(refused("qa"), "another is not it")
            t.expectNil(RoleHireDesk.refusal(["item", "new", "--kind", "question", "--project", b.project, "--role", "cto"], paths: b.paths, caller: .agent("x")), ":1302 its other items are its own")
            t.expectNil(RoleHireDesk.refusal(["item", "--kind", "question", "--project", b.project], paths: b.paths, caller: .agent("x")))
            t.expectEqual(RoleHireDesk.refusal(["item", "--kind", "role_proposal", "--project", b.project, "--role", "cto"], paths: b.paths, caller: .agent("x")), refused(), "the verb left out is new")
        },
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › does not let a CEO denied hiring restore it for itself or grant it to another agent
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › records the board user who saves a CEO's hiring as off
        // theirs: server/src/__tests__/agents-pending-approval-config.test.ts › pending approval agent config integrity › keeps a CEO's hiring authority as saved when another permission changes
        bench("agent-permissions-routes.test.ts :2313, :2337 no agent brings it back, for itself or for another; agents-pending-approval-config.test.ts :191 no other change does") { t, b in
            _ = RoleMay.set(paths: b.paths, project: b.project, role: "cto", proposes: false, caller: .person)
            for role in ["cto", "qa"] { t.expectEqual(RoleMay.set(paths: b.paths, project: b.project, role: role, proposes: true, caller: .agent("x")).code, 2) }
            t.expectEqual(try RoleMay.said(paths: b.paths, project: b.project, role: "cto")?.by, "person")
            // A save of the team, a pause, a resume, the team read anew (company-portability :1816).
            t.expectEqual(TeamCommand.apply(paths: b.paths, folder: b.folder, change: nil, now: b.now).code, 0)
            _ = b.ask(.pause, "cto"); _ = b.ask(.resume, "cto")
            t.expectEqual(try RoleMay.said(paths: b.paths, project: b.project, role: "cto")?.proposes, false)
            t.expectEqual(RoleMay.set(paths: b.paths, project: b.project, role: "cto", proposes: true, caller: .person).code, 0)
            t.expectNil(RoleMay.refusal(paths: b.paths, project: b.project, role: "cto"))
            t.expectEqual(RoleMay.set(paths: b.paths, project: b.project, role: "nobody", proposes: false, caller: .person).code, 2)
        },
        // theirs: server/src/__tests__/agent-permissions-service.test.ts › agent permissions service › keeps stored rows without an explicit value fail-closed
        bench("agent-permissions-service.test.ts :23 what cannot be read is not a yes") { t, b in
            _ = RoleMay.set(paths: b.paths, project: b.project, role: "cto", proposes: true, caller: .person)
            try Data("not a database".utf8).write(to: URL(fileURLWithPath: Store.file(b.paths)))
            t.expect(RoleMay.refusal(paths: b.paths, project: b.project, role: "qa") != nil)
        },
    ]

    // MARK: T-L06

    /// A role waiting for its test, whose account has a sign-in file.
    static func tried(_ b: Bench) throws -> () throws -> RoleState? {
        try? FileManager.default.createDirectory(atPath: b.probe.home + "/.claude", withIntermediateDirectories: true)
        // Unreadable: a test that opened it would not name it.
        _ = FileManager.default.createFile(atPath: b.probe.home + "/.claude/.credentials.json", contents: Data("fake".utf8), attributes: [.posixPermissions: 0o000])
        _ = b.ask(.pause, "cto")
        return {
            // Back to its test, whatever it was.
            let id = "core-exec-team/qa"
            _ = try Store.open(b.paths).write { tx in try tx.query("DELETE FROM roles WHERE id = ?", [.text(id)]); try tx.query("DELETE FROM roleWork WHERE id = ?", [.text(id)]) }
            try b.store.update(id) { _ in RoleStanding(id: id, state: .verifying, operation: RoleOperation(id: "o"), updatedAt: b.now) }
            try b.keeper.pass(only: id, trying: true)
            return try b.store.standing(id)?.state
        }
    }
    static func proof(_ b: Bench) -> RoleProof? { try? Store.open(b.paths).read { try $0.get(RoleProof.self, "core-exec-team/qa") } }

    static let proofs: [TestCase] = [
        // theirs: server/src/__tests__/agent-harness-verification-preflight.test.ts › saved harness account preflight › reuses a passed verification of the same configuration and tests again after a change
        bench("agent-harness-verification-preflight.test.ts :173 reuses a passed verification of the same configuration and tests again after a change") { t, b in
            b.probe.trusted["FIXTURE_TOKEN"] = "first-literal"
            let verify = try tried(b)
            t.expectEqual(try verify(), .ready)
            t.expectEqual(b.probe.calls.count, 1)
            t.expect(proof(b)?.digest.range(of: "^v1:hmac-sha256:[a-f0-9]{64}$", options: .regularExpression) != nil, proof(b)?.digest ?? "none")
            t.expectEqual(try verify(), .ready)
            t.expectEqual(b.probe.calls.count, 1, "not paid for twice")
            var calls = 1
            func changed(_ what: String, _ change: () throws -> Void) throws {
                try change()
                t.expectEqual(try verify(), .ready, what)
                calls += 1
                t.expectEqual(b.probe.calls.count, calls, what)
                t.expectEqual(try verify(), .ready, what)
                t.expectEqual(b.probe.calls.count, calls, "\(what), and then it is the same")
            }
            try changed("a literal of the environment") { b.probe.trusted["FIXTURE_TOKEN"] = "second-literal" }
            try changed("one more variable") { b.probe.trusted["MORE"] = "x" }
            try changed("the program, updated") { b.probe.fake(stdout: [RoleProbeSuite.initLine, RoleProbeSuite.hello], version: "2.1.999 (Claude Code)") }
            try changed("its instructions") { try RoleFiles(folder: b.folder, role: "qa")!.write("NOTES.md", "x") }
            try changed("its turns") {
                var entry = TeamsConfig.load(b.paths.teamsFile); entry.projects[b.project]?.maxTurns = 9
                try entry.encoded().write(to: URL(fileURLWithPath: b.paths.teamsFile))
            }
            guard let digest = proof(b)?.digest else { return t.fail("no proof") }
            t.expect(!digest.contains("second-literal"))
            // Keyed: the same with another machine's key is another.
            guard case .success(let found) = RoleCommand.config(paths: b.paths, project: b.project, role: "qa") else { return t.fail("no config") }
            func with(_ key: SymmetricKey) -> String? {
                RoleProof.digest(found.config, trusted: b.probe.trusted, key: key, instructions: RoleFiles.fingerprint(folder: b.folder, role: "qa"), program: b.probe.bin + "/claude")
            }
            t.expectEqual(with(try RoleProof.machineKey(b.paths)), digest)
            t.expect(with(SymmetricKey(size: .bits256)) != digest)
            let mode = (try FileManager.default.attributesOfItem(atPath: b.paths.stateDirectory + "/role-proof.key"))[.posixPermissions] as? NSNumber
            t.expectEqual(mode?.intValue, 0o600)
        },
        // theirs: server/src/__tests__/agent-harness-verification-preflight.test.ts › saved harness account preflight › tests again after the selected AI account's credential rotates
        bench(":202 tests again after the account's credential changes; and after the account does") { t, b in
            let verify = try tried(b)
            _ = try verify()
            let file = b.probe.home + "/.claude/.credentials.json"
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: file)
            t.expectEqual(try verify(), .ready)
            t.expectEqual(b.probe.calls.count, 2)
            let other = b.probe.home + "/.claude-work"
            try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
            try "fake".write(toFile: other + "/.credentials.json", atomically: true, encoding: .utf8)
            var entry = TeamsConfig.load(b.paths.teamsFile); entry.projects[b.project]?.configDir = other
            try entry.encoded().write(to: URL(fileURLWithPath: b.paths.teamsFile))
            t.expectEqual(try verify(), .ready)
            t.expectEqual(b.probe.calls.count, 3)
        },
        // theirs: server/src/__tests__/agent-harness-verification-preflight.test.ts › saved harness account preflight › keeps a pass whose probe refreshed its own credential, never one rotated by a person meanwhile
        bench(":213 a credential that changed while the test ran makes no proof, whoever changed it (theirs tells a refresh from a person's; a file's time does not say)") { t, b in
            let verify = try tried(b)
            let file = b.probe.home + "/.claude/.credentials.json"
            b.probe.install("claude", "PATH=/usr/bin:/bin; echo hello >> \"\(b.probe.root)/calls\"; rm -f '\(file)'; echo refreshed > '\(file)'; cat >/dev/null; echo '\(RoleProbeSuite.hello)'")
            t.expectEqual(try verify(), .ready)
            t.expectNil(proof(b))
            t.expectEqual(try verify(), .ready)
            t.expectEqual(b.probe.calls.count, 2)
        },
        // theirs: server/src/__tests__/agent-harness-verification-preflight.test.ts › saved harness account preflight › records nothing when the probe tested a different account than the digest describes (A, then B, then A)
        bench(":235 the account changed under the test (A, then B, then A): what is recorded is what was tested, so B is tested") { t, b in
            let verify = try tried(b)
            let other = b.probe.home + "/.claude-work"
            try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
            try "fake".write(toFile: other + "/.credentials.json", atomically: true, encoding: .utf8)
            // The team moves to B while the hello of A is being said.
            let moved = try TeamsConfig(projects: [b.project: { var e = TeamsConfig.load(b.paths.teamsFile).projects[b.project]!; e.configDir = other; return e }()]).encoded()
            try moved.write(to: URL(fileURLWithPath: b.probe.root + "/teams-b.json"))
            b.probe.install("claude", "PATH=/usr/bin:/bin; echo \"hello $CLAUDE_CONFIG_DIR\" >> \"\(b.probe.root)/calls\"; cp \"\(b.probe.root)/teams-b.json\" '\(b.paths.teamsFile)'; cat >/dev/null; echo '\(RoleProbeSuite.hello)'")
            t.expectEqual(try verify(), .ready)
            t.expectEqual(b.probe.calls, ["hello "], "A")
            t.expectEqual(try verify(), .ready)
            t.expectEqual(b.probe.calls, ["hello ", "hello \(other)"], "B is not A's proof")
        },
        // theirs: server/src/__tests__/agent-harness-verification-preflight.test.ts › saved harness account preflight › never reuses a local probe that may use the host's own credentials
        bench(":254 a credential nobody can name makes no proof: no file, Bedrock's kept elsewhere, an agent that is not Claude Code") { t, b in
            let verify = try tried(b)
            try FileManager.default.removeItem(atPath: b.probe.home + "/.claude/.credentials.json")
            t.expectEqual(try verify(), .ready); t.expectEqual(try verify(), .ready)
            t.expectEqual(b.probe.calls.count, 2)
            t.expectNil(proof(b))
            func named(_ environment: [String: String]) -> String? { RoleProof.credential(environment) }
            t.expectNil(named(["CLAUDE_CODE_USE_BEDROCK": "1", "AWS_PROFILE": "work", "ANTHROPIC_API_KEY": "k"]))
            t.expectNil(named(["CLAUDE_CODE_USE_BEDROCK": "1", "AWS_ACCESS_KEY_ID": "a"]))
            t.expectNotNil(named(["CLAUDE_CODE_USE_BEDROCK": "1", "AWS_ACCESS_KEY_ID": "a", "AWS_SECRET_ACCESS_KEY": "s"]))
            t.expectNotNil(named(["CLAUDE_CODE_USE_BEDROCK": "1", "AWS_BEARER_TOKEN_BEDROCK": "t"]))
            for key in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN"] { t.expectEqual(named([key: "k"]), key); t.expectNil(named([key: " "]), key) }
            t.expectNil(named([:]))
            try FileManager.default.createDirectory(atPath: b.probe.home + "/.claude-two", withIntermediateDirectories: true)
            try "x".write(toFile: b.probe.home + "/.claude-two/.credentials.json", atomically: true, encoding: .utf8)
            t.expectNotNil(named(["HOME": b.probe.home, "CLAUDE_CONFIG_DIR": b.probe.home + "/.claude-two"]), "the account's own file, not the default's")
            let folder = b.probe.home + "/.claude"
            try FileManager.default.createDirectory(atPath: folder + "/.credentials.json", withIntermediateDirectories: true)
            t.expectNil(named(["HOME": b.probe.home]), "a folder is no file")
            let key = try RoleProof.machineKey(b.paths)
            t.expectNil(RoleProof.digest(ProbeConfig(agent: .codex, folder: "/w"), trusted: ["ANTHROPIC_API_KEY": "k"], key: key, instructions: nil, program: b.probe.bin + "/claude"))
            t.expectNil(RoleProof.digest(ProbeConfig(agent: .claude, folder: "/w"), trusted: ["ANTHROPIC_API_KEY": "k"], key: key, instructions: nil, program: nil))
            t.expectNil(RoleProof.digest(ProbeConfig(agent: .claude, folder: "/w"), trusted: ["ANTHROPIC_API_KEY": "k"], key: key, instructions: nil, program: "/absent"))
            t.expectNotNil(RoleProof.digest(ProbeConfig(agent: .claude, folder: "/w"), trusted: ["ANTHROPIC_API_KEY": "k"], key: key, instructions: nil, program: b.probe.bin + "/claude"))
        },
        bench("a proof is kept only for the life that was tested") { t, b in
            let verify = try tried(b)
            // Its settings saved anew while its hello was being said: another version.
            // A state, not a time: the hello has begun, and goes on once the version moved.
            let root = b.probe.root
            b.probe.install("claude", "PATH=/usr/bin:/bin; cat >/dev/null; touch \(root)/began; while [ ! -f \(root)/bumped ]; do sleep 0.02; done; echo '\(RoleProbeSuite.hello)'")
            let id = "core-exec-team/qa", paths = b.paths
            DispatchQueue.global().async {
                for _ in 0..<3000 where !FileManager.default.fileExists(atPath: root + "/began") { usleep(10_000) }
                _ = try? Store.open(paths).write { tx in try tx.query("UPDATE roles SET version = version + 1 WHERE id = ?", [.text(id)]) }
                _ = FileManager.default.createFile(atPath: root + "/bumped", contents: nil)
            }
            _ = try verify()
            t.expectNil(proof(b))
        },
        // theirs: server/src/__tests__/agent-harness-verification-preflight.test.ts › saved harness account preflight › does not record a failed verification
        bench(":264 does not record a failed verification") { t, b in
            let verify = try tried(b)
            b.probe.fake(stderr: "Please run claude login", exit: 1)
            t.expectEqual(try verify(), .verifying)
            t.expectNil(proof(b))
            b.probe.fake(stdout: [RoleProbeSuite.initLine, RoleProbeSuite.hello])
            let before = b.probe.calls.count
            t.expectEqual(try verify(), .ready)
            t.expectEqual(b.probe.calls.count, before + 1)
        },
        TestCase("two lists that only differ in where one value ends are not the same proof") { t in
            let key = SymmetricKey(size: .bits256)
            func digest(_ env: [String: String], _ folder: String = "/w") -> String? {
                RoleProof.digest(ProbeConfig(agent: .claude, folder: folder), trusted: env.merging(["ANTHROPIC_API_KEY": "k"]) { $1 }, key: key, instructions: nil, program: "/bin/sh")
            }
            t.expect(digest(["A": "1", "B": "2"]) != digest(["A": "1B2"]))
            t.expect(digest(["A": ""]) != digest([:]))
            t.expect(digest([:], "/w") != digest([:], "/x"))
            // Where one value ends and the next begins.
            t.expect(digest(["AB": "C"]) != digest(["A": "BC"]))
            t.expect(digest(["A": "B", "C": "D"]) != digest(["A": "BCD"]))
            t.expectEqual(digest(["A": "1", "B": "2"]), digest(["B": "2", "A": "1"]))
        },
    ]
}
