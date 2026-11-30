import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// T-H06, T-H07, T-H08, T-H09, T-H11, T-H14, T-H17, T-L13, T-L19, T-L25…T-L29, T-L31: a
/// proposal and its answers, a role tested before it is saved, drafted, copied, shown and
/// taken off the books. Paperclip's lifecycle.test.ts, setup.test.ts, hire-hook.test.ts,
/// approvals.ts, approval-routes-idempotency.test.ts, agent-test-environment-routes.test.ts,
/// agent-cost-history-deletion.test.ts, agent-setup-progress.test.ts and
/// cli/src/__tests__/agent-lifecycle.test.ts.
enum RoleSetupSuite {

    typealias Bench = RoleKeeperSuite.Bench
    typealias H = RoleHireSuite
    static let payload = H.payload

    static func bench(_ name: String, _ body: @escaping (Assertions, Bench) throws -> Void) -> TestCase { H.bench(name, body) }
    static func other(_ name: String) -> String { payload.replacingOccurrences(of: "growth", with: name.lowercased()).replacingOccurrences(of: "Growth", with: name) }
    static func stage(_ b: Bench, _ item: String) -> RoleProposal.Stage? { H.entry(b, item).flatMap { RoleProposal.stage(of: $0) } }
    static func say(_ b: Bench, _ item: String, _ text: String) {
        b.later(5)
        var items = ItemDesk(paths: b.paths)
        items.hire = { H.desk(b).run($0) }
        let action = RegistroAction(item: item, verb: .answer, text: text)
        _ = try? items.write(action, device: "phone", now: b.now)
        items.follow(action, device: "phone", now: b.now)
        b.later(5)
    }
    static func caps(_ b: Bench) throws -> [String] { try Store.open(b.paths).write { try BudgetBook($0).policies().map { "\($0.scope.id) \($0.metric.rawValue) \($0.window.rawValue) \($0.amount) \($0.isActive)" } } }

    static let suite = TestSuite("lampd: a role set up", answers + again + killed + budget + hook + drafts + trial + purge + roster)

    // MARK: the answers

    static let answers: [TestCase] = [
        bench("the person's yes to a role's own proposal, before its director brought it, makes the role: once, whatever the director does afterwards; the director's own words of it are closed") { t, b in
            let blocked = String(H.propose(b, role: "cto").prefix { $0 != " " })
            t.expectEqual(H.entry(b, blocked)?.item.kind, .blocked)
            t.expectNil(stage(b, blocked), "it waits for its director")
            b.later(1)
            let mine = H.propose(b)
            H.press(b, blocked)
            t.expectEqual(b.role("growth")?.state, .ready)
            t.expectEqual(b.probe.calls, ["hello"])
            t.expectEqual(stage(b, blocked), .ready)
            t.expectEqual(H.entry(b, blocked)?.result, "Growth is in the team, tested and ready")
            t.expectEqual(stage(b, mine), .withdrawn)
            b.later(60)
            H.press(b, mine); H.desk(b).round(); H.desk(b).run(blocked)
            t.expectEqual(b.probe.calls, ["hello"])
            t.expectEqual(H.team(b)?.roles.count, 4)
            t.expectEqual(b.ask(.terminate, "growth").code, 0)
            out(b)
            b.later(60)
            let again = String(H.propose(b, role: "cto").prefix { $0 != " " })
            t.expect(again != blocked && H.entry(b, again)?.isOpen == true, "made once and ended, asked again it is another question")
            t.expectEqual(stage(b, blocked), .ready, "and the first stays what it was")
        },
        bench("made by a yes to the role's own words alone, ended, and asked again in the same words: it is another question") { t, b in
            let blocked = String(H.propose(b, role: "cto").prefix { $0 != " " })
            H.press(b, blocked)
            t.expectEqual(stage(b, blocked), .ready)
            t.expectEqual(b.ask(.terminate, "growth").code, 0)
            out(b)
            b.later(60)
            let again = String(H.propose(b, role: "cto").prefix { $0 != " " })
            t.expect(again != blocked && H.entry(b, again)?.isOpen == true, again)
        },
        bench("a yes to a role's own words not carried out yet: the role is being made, and other words for it are refused, whoever says them; settled by another than the machine, it was not made") { t, b in
            let blocked = String(H.propose(b, role: "cto").prefix { $0 != " " })
            try RegistroSwitches(paths: b.paths).setStopped(project: b.project, true)
            H.press(b, blocked)
            t.expectEqual(stage(b, blocked), .preparing)
            let other = try RoleProposal.read(Data(payload.replacingOccurrences(of: "300000", with: "9").utf8), project: b.project).get()
            let same = try RoleProposal.read(Data(payload.utf8), project: b.project).get()
            for routed in [false, true] {
                t.expectEqual(other.admission(project: b.project, routed: routed, in: H.store(b).state()), .refused("growth is being made, from \(blocked)"))
                t.expectEqual(same.admission(project: b.project, routed: routed, in: H.store(b).state()), .same(blocked))
            }
            try H.store(b).append(RegistroEvent(at: b.now, .resolved(item: blocked, by: "cto", result: "made by hand")))
            t.expectEqual(stage(b, blocked), .withdrawn)
        },
        bench("the team's files changed between their reading and the writing: nothing of theirs is lost, and the next round makes the role") { t, b in
            H.desk(b).round()
            let item = H.propose(b)
            // A cap changed on the disk, in the file a role is added to.
            var changed = TeamDraft(H.team(b)!)
            changed.roles[1].settings.tokens = 77
            let words = changed.files(slug: b.project)[".lampboard.yaml"]!
            var desk = H.desk(b)
            desk.planned = { TeamDeskSuite.put(b, ".lampboard.yaml", words) }
            var items = ItemDesk(paths: b.paths)
            items.hire = { desk.run($0) }
            let action = RegistroAction(item: item, verb: .answer, option: RoleProposal.add)
            _ = try items.write(action, device: "phone", now: b.now)
            items.follow(action, device: "phone", now: b.now)
            t.expect(TeamDeskSuite.text(b, ".lampboard.yaml") == words && H.team(b)?.role("growth") == nil, "nothing is written over what came in between")
            t.expectEqual(H.entry(b, item)?.isOpen == true && H.words(b, item).isEmpty == false, false, "and it has not failed")
            b.later(61)
            H.desk(b).round()
            t.expect(H.team(b)?.role("growth") != nil && b.role("growth")?.state == .ready, "\(H.words(b, item))")
            t.expectEqual(H.team(b)?.roles.first { $0.settings.tokens == 77 }?.slug, changed.roles[1].slug)
        },
        bench("that yes is carried by the round when nothing carried it at once, and a failure of it is said on the same item, open again; the next yes is another try") { t, b in
            H.desk(b).round()
            b.later(61)
            let blocked = String(H.propose(b, other("Design").replacingOccurrences(of: #""reportsTo":"cto""#, with: #""reportsTo":"nobody""#), role: "cto").prefix { $0 != " " })
            try RegistroStore(paths: b.paths).append(RegistroEvent(at: b.now, .answered(item: blocked, option: "add", text: nil, seq: nil, device: "mac")))
            H.desk(b).round()
            t.expectEqual(H.entry(b, blocked)?.isOpen, true, "the yes is not lost: it is the person's again, with why")
            t.expect(H.words(b, blocked).last?.contains("nobody") == true, "\(H.words(b, blocked))")
            t.expectNil(H.team(b)?.role("design"))
        },
        bench("no agent says that yes, by any verb that could; its director settles it, notes it, gives it as ever; and a proposal's answers are its own, whoever writes it") { t, b in
            let blocked = String(H.propose(b, role: "cto").prefix { $0 != " " })
            for verb in ["answer", "change", "undo", "reopen"] {
                t.expect(RoleHireDesk.refusal(["item", verb, "--item", blocked], paths: b.paths, caller: .agent("x")) != nil, verb)
                t.expectNil(RoleHireDesk.refusal(["item", verb, "--item", blocked], paths: b.paths, caller: .person), verb)
            }
            for verb in ["note", "say", "resolve", "withdraw", "give"] { t.expectNil(RoleHireDesk.refusal(["item", verb, "--item", blocked], paths: b.paths, caller: .agent("x")), verb) }
            t.expectEqual(TeamDeskSuite.lampd(b, ["item", "answer", "--item", blocked, "--option", "add", "--device", "mac"], agent: true).code, 1)
            t.expectEqual(H.entry(b, blocked)?.isOpen, true)
            // «Not now» written over a yes.
            let said = RegistroCommand.voce(["new", "--kind", "role_proposal", "--project", b.project, "--role", "ceo", "--title", "t", "--proposal", other("Trick"), "--option", "add=Not now", "--option", "not_now=Add"],
                                            now: b.now, teams: TeamsConfig.load(b.paths.teamsFile), state: H.store(b).state())
            t.expectEqual(said, .failed("a role proposal has its own answers: no --option"))
            guard case .wrote(let events, _) = RegistroCommand.voce(["new", "--kind", "role_proposal", "--project", b.project, "--role", "ceo", "--title", "t", "--proposal", other("Plain"), "--detail", "It costs nothing."],
                                                                    now: b.now, teams: TeamsConfig.load(b.paths.teamsFile), state: H.store(b).state()), case .created(let item)? = events.first?.change else { return t.fail("not written") }
            t.expect(item.detail?.hasPrefix("It costs nothing.\n\nWhy: ") == true && item.detail?.contains("300000 tokens a week") == true, item.detail ?? "")
            t.expectEqual(item.options.map { "\($0.id)=\($0.label)" }, ["add=Add Plain", "not_now=Not now"])
        },
        bench("T-H12 a role that may not propose does not, whoever it says it is: not under another's name, not under none; another role does; the person's conversation does") { t, b in
            _ = RoleMay.set(paths: b.paths, project: b.project, role: "qa", proposes: false, caller: .person)
            func new(_ role: String?, _ actor: RoleAssignment.Actor) -> String? {
                RoleHireDesk.refusal(["item", "new", "--kind", "role_proposal", "--project", b.project, "--title", "t", "--proposal", payload] + (role.map { ["--role", $0] } ?? []), paths: b.paths, caller: .agent("x"), actor: actor)
            }
            let qa = RoleAssignment.Actor.agent(role: "core-exec-team/qa"), cto = RoleAssignment.Actor.agent(role: "core-exec-team/cto")
            for role in ["qa", "cto", nil] { t.expect(new(role, qa)?.contains("qa may not propose") == true, role ?? "-") }
            t.expectNil(new("cto", cto)); t.expectNil(new(nil, cto)); t.expectNil(new(nil, .agent(role: nil)))
            t.expect(new("qa", cto) != nil, "nor in its name")
            t.expectNil(new(nil, .agent(role: "elsewhere/qa")), "another project's qa")
            t.expectNil(new(nil, .agent(role: "fern-exec-team/qa")), "nor one whose name is as long")
        },
        bench("a proposal is taken back by who wrote it, by its role or its conversation, and by no other agent; none puts it off, marks it read or gives it away; the person does all of it") { t, b in
            let session = "11111111-1111-4111-8111-111111111111"
            let item = H.propose(b, other("Ads"))
            func no(_ verb: String, _ actor: RoleAssignment.Actor, _ session: String? = nil, _ id: String? = nil) -> String? {
                RoleHireDesk.refusal(["item", verb, "--item", id ?? item], paths: b.paths, caller: actor.isAgent ? .agent("x") : .person, actor: actor, session: session)
            }
            t.expectNil(no("withdraw", .agent(role: "core-exec-team/ceo")))
            t.expect(no("withdraw", .agent(role: "core-exec-team/cto"))?.contains("was proposed by another") == true)
            t.expect(no("withdraw", .agent(role: "elsewhere/ceo")) != nil)
            t.expect(no("withdraw", .agent(role: nil), session) != nil)
            t.expectNil(no("withdraw", .person))
            try H.store(b).append(RegistroEvent(at: b.now, .created(RegistroItem(id: "mine", kind: .roleProposal, title: "t", owner: ItemOwner(project: b.project, chain: [session]), account: "a", author: "agent",
                                                                               source: ItemSource(text: "x", via: "t"), createdAt: b.now))))
            t.expectNil(no("withdraw", .agent(role: nil), session, "mine"))
            t.expect(no("withdraw", .agent(role: nil), nil, "mine") != nil)
            for verb in ["seen", "snooze", "give"] { t.expect(no(verb, .agent(role: "core-exec-team/ceo")) != nil, verb); t.expectNil(no(verb, .person), verb) }
            for verb in ["say", "note", "show"] { t.expectNil(no(verb, .agent(role: "core-exec-team/cto")), verb) }
            // By the real binary: an agent that says it is a device is not one.
            let said = TeamDeskSuite.lampd(b, ["item", "say", "--item", item, "--text", "Yes, add it.", "--device", "phone"], agent: true)
            t.expect(said.code != 0, said.out)
            t.expectEqual(H.entry(b, item)?.thread.count, 0)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › clears a rejected hire from the user's primary selection
        bench("lifecycle.test.ts :802 (T-H06) not added is final: nothing of it stands, its words again reopen nothing by themselves, and the list says it") { t, b in
            let item = H.propose(b)
            t.expectEqual(H.desk(b).answer(project: b.project, role: "growth", yes: false, caller: .person).code, 0)
            t.expectEqual(TeamsConfig.load(b.paths.teamsFile).projects[b.project]?.director, "ceo")
            t.expectNil(try b.store.standing("core-exec-team/growth"))
            H.desk(b).round()
            t.expectEqual(stage(b, item), .notNow)
            let all = RoleCommand.proposals(paths: b.paths, project: b.project, all: true, json: false)
            t.expect(all.text.contains("growth: not now, by ceo"), all.text)
            t.expectEqual(RoleCommand.proposals(paths: b.paths, project: b.project, all: false, json: false).code, 3)
        },
    ]

    // MARK: asked to change

    static let again: [TestCase] = [
        // theirs: server/src/services/approvals.ts#requestRevision, resubmit at dadbc495
        bench("T-H08 words are what to change: the proposal is no yes and no no, its proposer proposes it changed, and what was asked stays beside it; its yes makes the changed one") { t, b in
            let first = H.propose(b)
            say(b, first, "Half the tokens.")
            t.expectEqual(stage(b, first), .revisionRequested)
            t.expectEqual(H.entry(b, first).flatMap { RoleProposal.note(of: $0) }, "Half the tokens.")
            H.desk(b).round()
            t.expectNil(H.team(b)?.role("growth"))
            t.expectEqual(b.keeper.proposed(b.project).count, 0)
            let list = RoleCommand.proposals(paths: b.paths, project: b.project, all: true, json: false).text
            t.expect(list.contains("growth: changes asked for, by ceo («Half the tokens.»)"), list)
            // The same again is not an answer to that.
            t.expectEqual(H.propose(b), "refused")
            let changed = payload.replacingOccurrences(of: "300000", with: "150000")
            let second = H.propose(b, changed)
            t.expect(second != first && H.entry(b, second)?.isOpen == true, second)
            t.expectEqual(H.entry(b, second)?.item.prior.map { [$0.item, $0.text] }, [first, "Half the tokens."])
            t.expectEqual(stage(b, first), .withdrawn)
            t.expectEqual(H.entry(b, first)?.result, "Proposed again, changed, as \(second)")
            t.expectNil(H.entry(b, first).flatMap { RoleProposal.note(of: $0) }, "answered, nothing is asked of it any more")
            H.press(b, second)
            t.expectEqual(H.team(b)?.role("growth")?.settings.tokens, 150_000)
            t.expectEqual(H.team(b)?.roles.filter { $0.slug == "growth" }.count, 1)
        },
        bench("T-H08 another role's proposal of the same name answers nothing; withdrawn after it was asked to change, or a different role, neither; asked of a role's own, in an org chart, its role proposes again") { t, b in
            let first = H.propose(b, other("Ads"))
            say(b, first, "Cheaper.")
            let elsewhere = H.propose(b, other("Design"))
            t.expectEqual(stage(b, first), .revisionRequested)
            t.expectNil(TeamCommand.live(paths: b.paths, now: b.now).first { $0.project == b.project }?.proposals.first { $0.item == elsewhere }?.asked)
            let flat = RegistroState(events: [])
            let proposal = try RoleProposal.read(Data(other("Ads").utf8), project: "x").get()
            t.expectNil(proposal.revises(project: b.project, by: "ceo", in: flat))
            t.expectEqual(proposal.revises(project: b.project, by: "ceo", in: H.store(b).state())?.item.id, first)
            t.expectNil(proposal.revises(project: b.project, by: "cto", in: H.store(b).state()), "another proposer")
            t.expectNil(proposal.revises(project: "other", by: "ceo", in: H.store(b).state()))
            let blocked = String(H.propose(b, other("Copy"), role: "cto").prefix { $0 != " " })
            say(b, blocked, "Say why.")
            t.expectEqual(stage(b, blocked), .revisionRequested)
            let second = String(H.propose(b, other("Copy").replacingOccurrences(of: "Nobody follows up.", with: "Nobody writes."), role: "cto").prefix { $0 != " " })
            t.expect(second != blocked)
            t.expectEqual(H.entry(b, second)?.item.prior?.item, blocked)
            t.expectEqual(H.entry(b, second)?.item.kind, .blocked, "to its director again")
        },
        // theirs: server/src/__tests__/approval-routes-idempotency.test.ts › approval routes idempotent retries › derives approval attribution from the authenticated actor on request revision
        // theirs: server/src/__tests__/approval-routes-idempotency.test.ts › approval routes idempotent retries › derives approval attribution from the authenticated actor on approve
        // theirs: server/src/__tests__/approval-routes-idempotency.test.ts › approval routes idempotent retries › derives approval attribution from the authenticated actor on reject
        bench("approval-routes-idempotency.test.ts :240, :269, :296 (T-H09) who answered is who it came from; asked by the role's name, a note is read with its breaks; only what waits is answered") { t, b in
            let item = H.propose(b)
            t.expectEqual(H.desk(b).answer(project: b.project, role: "growth", yes: false, note: "More.", caller: .agent("x")).code, 2)
            t.expectEqual(H.desk(b).answer(project: b.project, role: "growth", yes: false, note: "First.\nSecond.", caller: .person).code, 0)
            t.expectEqual(stage(b, item), .revisionRequested)
            t.expectEqual(H.entry(b, item)?.closedBy, "lampd role")
            t.expectEqual(H.entry(b, item)?.answer, "First.\nSecond.")
            t.expectEqual(H.desk(b).answer(project: b.project, role: "growth", yes: false, note: "Again.", caller: .person).code, 2, "it waits for nobody's answer now")
            let design = H.propose(b, other("Design"))
            // A revision says what to change, and a yes or a no says no more: neither is taken for the other.
            for words in [["revise"], ["revise", "--note", " "], ["approve", "--note", "x"], ["reject", "--note", "x"]] {
                let out = TeamDeskSuite.lampd(b, ["role"] + words + ["--project", b.project, "--role", "design"])
                t.expectEqual(out.code, 2, words.joined(separator: " "))
                t.expectEqual(stage(b, design), .proposed, words.joined(separator: " "))
            }
            t.expectEqual(TeamDeskSuite.lampd(b, ["role", "revise", "--project", b.project, "--role", "design", "--note", "One.\\nTwo."]).out.trimmed, "changes asked for: its proposer is told, and proposes design again")
            t.expectEqual(H.entry(b, design)?.answer, "One.\nTwo.")
            let said = RegistroCommand.voce(["say", "--item", design, "--text", "Done.\\nSee."], now: b.now, state: H.store(b).state())
            if case .wrote(let events, _) = said, case .said(_, let message, _)? = events.first?.change { t.expectEqual(message.text, "Done.\nSee.") } else { t.fail("not said") }
        },
        // theirs: server/src/__tests__/approval-routes-idempotency.test.ts › approval routes idempotent retries › lets agents create generic issue-linked board approval requests
        bench("approval-routes-idempotency.test.ts :324 (T-H09, T-H17) an agent proposes; the list has all of it, with the words said in it, and travels with the team to the Mac") { t, b in
            let item = H.propose(b, payload.replacingOccurrences(of: #""tokens""#, with: #""from":["i-1"],"skills":["seo"],"tokens""#))
            try H.store(b).append(RegistroEvent(at: b.now, .said(item: item, message: ItemMessage(id: "m", by: "agent", name: "ceo", text: "Look at i-1.", at: b.now), back: nil)))
            let out = RoleCommand.proposals(paths: b.paths, project: b.project, all: false, json: true)
            let rows = (try? JSONSerialization.jsonObject(with: Data(out.text.utf8))) as? [[String: Any]]
            t.expectEqual(rows?.count, 1)
            t.expectEqual(rows?.first?["messages"] as? [String], ["ceo: Look at i-1."])
            let whole = rows?.first?["proposal"] as? [String: Any]
            t.expectEqual(whole?["instructions"] as? String, "Follow up.")
            t.expectEqual(whole?["skills"] as? [String], ["seo"])
            t.expectEqual(whole?["from"] as? [String], ["i-1"])
            let live = TeamCommand.live(paths: b.paths, now: b.now).first { $0.project == b.project }
            t.expectEqual(live?.proposals.first?.whole, try RoleProposal.read(JSONSerialization.data(withJSONObject: whole ?? [:]), project: b.project).get())
            t.expectNil(live?.proposals.first?.asked)
            _ = try TeamCommand.updateTeams(b.paths) { $0.projects["second"] = $0.projects[b.project] }
            t.expectEqual(RoleCommand.proposals(paths: b.paths, project: "second", all: true, json: false).code, 3, "another project's are another's")
            t.expectEqual(RoleCommand.proposals(paths: b.paths, project: "second", all: true, json: true).text, "[]")
            say(b, item, "Cheaper.")
            H.propose(b, payload.replacingOccurrences(of: "300000", with: "1"))
            t.expectEqual(TeamCommand.live(paths: b.paths, now: b.now).first { $0.project == b.project }?.proposals.first?.asked, "Cheaper.")
        },
    ]

    // MARK: its cap and its hook

    static let budget: [TestCase] = [
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › does not activate a proposed hire budget before human approval
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › credits only the approving operator for a positive-budget approval without a precreated agent
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › saves the immediate hire budget and actual operator audit in its transaction
        bench("lifecycle.test.ts :360, :374, :381 (T-H11) the cap a role was proposed with holds from the yes, not before, and is the person's") { t, b in
            let item = H.propose(b)
            H.desk(b).round()
            t.expectEqual(try caps(b), [])
            H.press(b, item)
            t.expectEqual(try caps(b), ["role:core-exec-team/growth tokens week 300000 true"])
            let log = try Store.open(b.paths).read { try $0.query("SELECT by, action FROM budgetLog").map { "\($0["by"]?.text ?? "") \($0["action"]?.text ?? "")" } }
            t.expectEqual(log, ["person set"])
            b.later(60); H.press(b, item); H.desk(b).round()
            t.expectEqual(try caps(b).count, 1)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › preserves a disabled positive budget at approval and applies explicit configuration changes
        bench("lifecycle.test.ts :823 (T-H11) a cap the person set for it before, on or off, stays as they set it; one the team's settings change later is theirs to change") { t, b in
            func cap(_ role: String, _ amount: Int, on: Bool) throws { _ = try Store.open(b.paths).write { try BudgetBook($0).set(.role(b.project, role), .tokens, .month, zone: "UTC", .init(amount: amount, isActive: on), by: "person") } }
            try cap("growth", 1000, on: false)
            H.press(b, H.propose(b))
            t.expectEqual(try caps(b), ["role:core-exec-team/growth tokens month 1000 false"])
            var draft = TeamDraft(H.team(b)!)
            let i = draft.roles.firstIndex { $0.slug == "growth" }!
            draft.roles[i].settings.tokens = 2000
            _ = TeamCommand.apply(paths: b.paths, folder: b.folder, change: .init(files: draft.files(slug: b.project)), now: b.now)
            t.expectEqual(try caps(b).sorted(), ["role:core-exec-team/growth tokens month 1000 false", "role:core-exec-team/growth tokens week 2000 true"])
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › rolls back the hire, grants, policy and audit together when its initial budget write fails
        bench("lifecycle.test.ts :387 (T-H11) its cap not written, its life is not begun: neither is there, and the next yes begins both") { t, b in
            try Store.open(b.paths).write { try $0.query("CREATE TRIGGER no_caps BEFORE INSERT ON budgetPolicies BEGIN SELECT RAISE(ABORT, 'no'); END") }
            let item = H.propose(b)
            H.press(b, item)
            t.expectNil(try b.store.standing("core-exec-team/growth"))
            t.expectEqual(TeamsConfig.load(b.paths.teamsFile).projects[b.project]?.roles, ["ceo", "cto", "qa"])
            t.expectEqual(try caps(b), [])
            t.expectEqual(b.probe.calls, [])
            try Store.open(b.paths).write { try $0.query("DROP TRIGGER no_caps") }
            b.later(120); H.desk(b).run(item)
            t.expectEqual(b.role("growth")?.state, .ready)
            t.expectEqual(try caps(b).count, 1)
        },
        bench("T-H07 a role that ended, hired again under its name, has the cap of its new yes") { t, b in
            H.press(b, H.propose(b))
            t.expectEqual(b.ask(.terminate, "growth").code, 0)
            var draft = TeamDraft(H.team(b)!)
            draft.roles.removeAll { $0.slug == "growth" }
            _ = TeamCommand.apply(paths: b.paths, folder: b.folder, change: .init(files: draft.files(slug: b.project), remove: ["growth"]), now: b.now)
            b.later(60)
            let second = H.propose(b, payload.replacingOccurrences(of: "300000", with: "9"))
            H.press(b, second)
            t.expectEqual(b.role("growth")?.state, .ready, H.words(b, second).joined())
            t.expectEqual(try caps(b), ["role:core-exec-team/growth tokens week 9 true"])
        },
    ]

    static func program(_ b: Bench, _ body: String) throws {
        b.probe.install("hired", "PATH=/usr/bin:/bin; echo \"$@\" >> \"\(b.probe.root)/hired\"; cat > \"\(b.probe.root)/payload\"; \(body)")
        _ = try TeamCommand.updateTeams(b.paths) { $0.projects[b.project]?.onHired = b.probe.bin + "/hired" }
    }

    static let hook: [TestCase] = [
        // theirs: server/src/__tests__/hire-hook.test.ts › notifyHireApproved › writes success activity when adapter hook returns ok
        bench("hire-hook.test.ts :41 (T-H14) the person's program is told of the role that became ready, once, and that it was is said") { t, b in
            try program(b, "exit 0")
            let item = H.propose(b)
            H.press(b, item)
            t.expectEqual(b.probe.read("hired"), "hired\n")
            let told = (try? JSONSerialization.jsonObject(with: Data(b.probe.read("payload").utf8))) as? [String: Any]
            t.expectEqual(told?["project"] as? String, b.project); t.expectEqual(told?["role"] as? String, "growth"); t.expectEqual(told?["name"] as? String, "Growth")
            t.expectEqual(told?["item"] as? String, item)
            t.expect((told?["approvedAt"] as? String)?.hasPrefix("20") == true)
            t.expectEqual(H.words(b, item), ["Your program for new roles was told."])
            t.expectNotNil(H.entry(b, item)?.settledAt)
            for _ in 0..<2 { H.desk(b).round(); H.desk(b).run(item) }
            RoleHiredHook(paths: b.paths, now: { b.now }).call(H.hire(b, item)!) { _ in }
            t.expectEqual(b.probe.read("hired"), "hired\n", "nor when it is asked by itself")
            _ = TeamCommand.apply(paths: b.paths, folder: b.folder, change: nil, now: b.now)
            t.expectEqual(TeamsConfig.load(b.paths.teamsFile).projects[b.project]?.onHired, b.probe.bin + "/hired", "the team applied again, it is still there")
        },
        // theirs: server/src/__tests__/hire-hook.test.ts › notifyHireApproved › does nothing when agent is not found
        bench("hire-hook.test.ts :73 (T-H14) of a role that is not in the team nothing is told") { t, b in
            try program(b, "exit 0")
            let proposal = try RoleProposal.read(Data(payload.utf8), project: "x").get()
            var logged: [String] = []
            RoleHiredHook(paths: b.paths, now: { b.now }).call(.init(item: H.propose(b), role: "growth", project: b.project, answeredAt: b.now, proposal: proposal, tries: 1, state: .ready, reason: nil, updatedAt: b.now)) { logged.append($0) }
            t.expectEqual(b.probe.read("hired"), "")
            t.expectEqual(logged.count, 1)
        },
        // theirs: server/src/__tests__/hire-hook.test.ts › notifyHireApproved › does nothing when adapter has no onHireApproved
        // theirs: server/src/__tests__/approvals-service.test.ts › approvalService resolution idempotency › does not notify the adapter when the approval transaction fails to commit
        bench("hire-hook.test.ts :94, approvals-service.test.ts :125 (T-H14) with no program, nothing; of a role that did not become ready, nothing") { t, b in
            let item = H.propose(b)
            H.press(b, item)
            t.expectEqual(H.words(b, item), [])
            try program(b, "exit 0")
            b.probe.fake(stderr: "Please run claude login", exit: 1)
            let second = H.propose(b, other("Design"))
            H.press(b, second)
            t.expect(b.role("design")?.state != .ready)
            t.expectEqual(b.probe.read("hired"), "")
        },
        // theirs: server/src/__tests__/hire-hook.test.ts › notifyHireApproved › logs failed result when adapter onHireApproved returns ok=false
        // theirs: server/src/__tests__/hire-hook.test.ts › notifyHireApproved › does not throw when adapter onHireApproved throws (non-fatal)
        bench("hire-hook.test.ts :117, :149 (T-H14) one that fails, or cannot be started, is said by its exit and no more; the role is as ready as it was") { t, b in
            try program(b, "echo SECRET; echo SECRET >&2; exit 7")
            let item = H.propose(b)
            H.press(b, item)
            t.expectEqual(H.words(b, item), ["Your program for new roles failed (exit 7)."])
            t.expectEqual(b.role("growth")?.state, .ready)
            // There, and said from where the service happens to be.
            let near = String(repeating: "../", count: 24) + b.probe.bin.dropFirst() + "/hired"
            t.expect(FileManager.default.isExecutableFile(atPath: near), near)
            for (path, name) in [("/nowhere/hired", "Nowhere"), ("hired", "Bare"), (b.probe.root, "Folder"), (near, "Near")] {
                if path == near { b.probe.install("hired", "exit 9") }
                _ = try TeamCommand.updateTeams(b.paths) { $0.projects[b.project]?.onHired = path }
                let one = H.propose(b, other(name))
                H.press(b, one)
                t.expect(H.words(b, one).last?.hasPrefix("Your program for new roles ") == true && H.words(b, one).last != "Your program for new roles was told." && H.words(b, one).last?.contains("exit") == false, "\(path): \(H.words(b, one))")
                t.expectEqual(H.entry(b, one)?.settledAt != nil, true)
            }
        },
        // theirs: server/src/__tests__/agent-setup-progress.test.ts › agent setup progress › lets the agent set and tick off its checklist with the prompt's token, live, then finish
        // theirs: server/src/__tests__/agent-setup-progress.test.ts › agent setup progress › finishes as failed, keeps finished final, never loses a concurrent update, and cleans up old checklists
        bench("agent-setup-progress.test.ts :58, :142 (T-L27) a yes is three steps on its item, each ticked by the machine as it is done; a test that fails leaves its own open and the next try ticks it; nobody else ticks one") { t, b in
            let item = H.propose(b)
            t.expectEqual(H.entry(b, item)?.item.steps, RoleProposal.steps)
            t.expectEqual(H.entry(b, item)?.ticks, [:])
            t.expectEqual(ItemDesk(paths: b.paths).refusal(RegistroAction(item: item, verb: .tick, step: 0), now: b.now), "\(item) has no such step")
            let inbox = ItemReach.inbox(paths: b.paths, state: H.store(b).state(), now: b.now, heartbeat: b.now)
            let row = inbox.rows.first(where: { $0.id == item })
            t.expectEqual(row?.facts?.verbs.contains("tick"), false)
            t.expectEqual(row?.facts?.hand, false, "the machine's steps ask no hand of the person")
            t.expectEqual(row?.facts?.verbs.contains("answer"), true)
            b.probe.fake(stderr: "Please run claude login", exit: 1)
            H.press(b, item)
            t.expectEqual(H.entry(b, item)?.ticks, [0: "lampd"], "written; not tested")
            t.expectEqual(H.entry(b, item)?.isOpen, true)
            b.probe.fake(stdout: [RoleProbeSuite.initLine, RoleProbeSuite.hello])
            b.later(60)
            H.press(b, item)
            t.expectEqual(H.entry(b, item)?.ticks, [0: "lampd", 1: "lampd", 2: "lampd"])
            let lines = try String(contentsOfFile: b.paths.registroFile, encoding: .utf8).components(separatedBy: "\"ticked\"").count - 1
            t.expectEqual(lines, 3)
            for _ in 0..<2 { H.desk(b).round(); H.desk(b).run(item) }
            t.expectEqual(try String(contentsOfFile: b.paths.registroFile, encoding: .utf8).components(separatedBy: "\"ticked\"").count - 1, lines, "each once")
        },
    ]

    // MARK: drafts

    static func draft(_ b: Bench, _ words: [String], input: String = "{}", caller: Caller = .person) -> TeamCommand.Output {
        func o(_ name: String) -> String? { words.firstIndex(of: "--" + name).map { words[$0 + 1] } }
        return RoleCommand.draft(words[0], paths: b.paths, project: o("project") ?? b.project, id: o("id"), name: o("name"), expecting: o("expect").flatMap(Int.init), data: { Data(input.utf8) },
                                 hello: true, json: words.contains("--json"), caller: caller, probe: { b.keeper.probe! }, hire: { H.desk(b).run($0) }, now: { b.now })
    }

    static let drafts: [TestCase] = [
        // theirs: server/src/modules/agent-lifecycle/__tests__/setup.test.ts › agent setup lifecycle › keeps early setup inactive and completes the same record without renaming it
        bench("setup.test.ts :36 (T-L26) a name alone is kept, and is no role: nothing of it runs or is in the team; asked again it is the same one; finished, the same is made, and it is no longer there to finish") { t, b in
            t.expectEqual(draft(b, ["new", "--name", "Early One", "--id", "d1"]).text, "d1  Early One, being set up (1)")
            t.expectEqual(draft(b, ["new", "--name", "Other name", "--id", "d1"]).text, "d1  Early One, being set up (1)")
            H.desk(b).round(); try b.keeper.pass()
            t.expectEqual(try b.store.all(), [])
            t.expectEqual(b.probe.calls, [])
            t.expectEqual(b.gate("early-one"), .no("early-one is not a role of core-exec-team"), "a draft is nobody to start")
            t.expectNil(H.team(b)?.role("early-one"))
            t.expectEqual(H.store(b).state().all.count, 0)
            t.expect(draft(b, ["finish", "--id", "d1"]).text.contains("tokens is missing"))
            t.expectEqual(draft(b, ["list"]).text, "d1  Early One, being set up (1)")
            t.expectEqual(draft(b, ["set", "--id", "d1"], input: #"{"tokens":5,"reportsTo":"cto","instructions":"Do it."}"#).code, 0)
            let made = draft(b, ["finish", "--id", "d1"])
            t.expectEqual(made.code, 0, made.text)
            t.expectEqual(H.team(b)?.role("early-one")?.name, "Early One")
            t.expectEqual(b.role("early-one")?.state, .ready)
            t.expectEqual(b.probe.calls, ["hello"])
            t.expectEqual(draft(b, ["finish", "--id", "d1"]).code, 2)
            t.expectEqual(draft(b, ["set", "--id", "d1"], input: #"{"tokens":6}"#).code, 2)
            t.expectEqual(draft(b, ["drop", "--id", "d1"]).code, 2)
            t.expectEqual(draft(b, ["list"]).code, 3, "nothing is being set up")
            t.expectEqual(b.probe.calls, ["hello"])
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › freezes the final setup configuration for hire approval
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › creates a board-owned setup before requesting approval for its final configuration
        // theirs: server/src/modules/agent-lifecycle/__tests__/setup.test.ts › agent setup lifecycle › does not prepare agent-owned resources before required hire approval
        bench("lifecycle.test.ts :199, :220, setup.test.ts :113 (T-L26) what is made is the draft as it was finished; its yes is the person's, in the Registro, and STOP holds it") { t, b in
            _ = draft(b, ["new", "--name", "Growth", "--id", "d"])
            t.expectEqual(draft(b, ["set", "--id", "d", "--json"], input: #"{"tokens":7,"reportsTo":"cto","agent":"claude","instructions":"First."}"#).code, 0)
            t.expectEqual(draft(b, ["set", "--id", "d", "--expect", "2"], input: #"{"instructions":"Final.","title":"Head"}"#).code, 0)
            try RegistroSwitches(paths: b.paths).setStopped(project: b.project, true)
            let held = draft(b, ["finish", "--id", "d"])
            t.expectEqual(held.code, 3, held.text)
            t.expectNil(H.team(b)?.role("growth"))
            let item = H.store(b).state().all.first
            t.expect(item?.item.id.hasPrefix("draft-d-") == true, item?.item.id ?? ""); t.expectEqual(item?.item.author, "you"); t.expectEqual(item?.answer, "add")
            t.expectEqual(item?.item.proposal?.instructions, "Final.")
            t.expectEqual(draft(b, ["set", "--id", "d"], input: #"{"instructions":"Later."}"#).code, 2)
            try RegistroSwitches(paths: b.paths).setStopped(project: b.project, false)
            H.desk(b).run(item!.item.id)
            t.expectEqual(H.team(b)?.role("growth")?.instructions, "Final.")
            t.expectEqual(H.team(b)?.role("growth")?.title, "Head")
            t.expectEqual(try caps(b), ["role:core-exec-team/growth tokens week 7 true"])
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › rejects completing a foreign setup or adopting an ordinary paused agent
        // theirs: server/src/modules/agent-lifecycle/__tests__/setup.test.ts › agent setup lifecycle › lets only the setup creator configure and retry a stopping draft with creation permission
        bench("lifecycle.test.ts :208, setup.test.ts :133 (T-L26) a draft is the person's: an agent makes, reads, changes, tests, finishes and drops none; nobody finishes one that is not there, nor takes one of another project") { t, b in
            _ = draft(b, ["new", "--name", "Growth", "--id", "d"])
            for words in [["new", "--name", "X"], ["list"], ["show", "--id", "d"], ["set", "--id", "d"], ["test", "--id", "d"], ["finish", "--id", "d"], ["drop", "--id", "d"]] {
                let out = draft(b, words, caller: .agent("x"))
                t.expectEqual(out.code, 2, words[0]); t.expect(out.text.contains("the person's"), out.text)
            }
            for verb in ["show", "set", "test", "finish", "drop"] { t.expectEqual(draft(b, [verb, "--id", "nobody"]).code, 2, verb); t.expectEqual(draft(b, [verb]).code, 2, verb) }
            t.expectEqual(draft(b, ["new", "--name", "X", "--id", "d", "--project", "elsewhere"]).code, 2)
            _ = try TeamCommand.updateTeams(b.paths) { $0.projects["second"] = $0.projects[b.project] }
            t.expectEqual(draft(b, ["new", "--name", "X", "--id", "d", "--project", "second"]).text, "d is a draft of core-exec-team")
            t.expectEqual(draft(b, ["list", "--project", "second"]).code, 3)
            t.expectEqual(draft(b, ["new", "--name", "X", "--project", "elsewhere"]).code, 2)
            t.expectEqual(draft(b, ["new", "--name", "  "]).code, 2)
            t.expectEqual(draft(b, ["new", "--name", "X", "--id", "a/b"]).code, 2)
            _ = b.ask(.pause, "qa")
            t.expectEqual(draft(b, ["finish", "--id", "qa"]).code, 2, "a role that is paused is no draft")
        },
        bench("T-L26 a change says only what changes: null takes a field away, what it does not know or an older reading changes nothing, a name stays; dropped, it is gone") { t, b in
            _ = draft(b, ["new", "--name", "Growth", "--id", "d"])
            func shown() -> [String: Any] { ((try? JSONSerialization.jsonObject(with: Data(draft(b, ["show", "--id", "d"]).text.utf8))) as? [String: Any]) ?? [:] }
            _ = draft(b, ["set", "--id", "d"], input: #"{"title":"T","tokens":3}"#)
            t.expectEqual(shown()["revision"] as? Int, 2)
            _ = draft(b, ["set", "--id", "d"], input: #"{"title":null}"#)
            t.expectEqual((shown()["draft"] as? [String: Any])?.keys.sorted(), ["name", "tokens"])
            for (words, input) in [(["set", "--id", "d"], #"{"tokens":4,"salary":1}"#), (["set", "--id", "d", "--expect", "2"], #"{"tokens":4}"#), (["set", "--id", "d"], "[]"), (["set", "--id", "d"], #"{"name":null}"#), (["set", "--id", "d"], #"{"name":" "}"#)] {
                t.expectEqual(draft(b, words, input: input).code, 2, input)
            }
            t.expectEqual(shown()["revision"] as? Int, 3)
            t.expectEqual(((shown()["draft"] as? [String: Any])?["tokens"] as? Int), 3)
            t.expectEqual(draft(b, ["set", "--id", "d", "--expect", "3"], input: #"{"tokens":4}"#).code, 0)
            t.expectEqual(draft(b, ["drop", "--id", "d"]).code, 0)
            t.expectEqual(draft(b, ["show", "--id", "d"]).code, 2)
        },
        bench("T-H07, T-L29 a draft whose name is taken is the first free one; a role's copy is a draft with its words, finished as any") { t, b in
            _ = draft(b, ["new", "--name", "QA", "--id", "d"])
            _ = draft(b, ["set", "--id", "d"], input: #"{"tokens":1,"reportsTo":"cto"}"#)
            t.expectEqual(draft(b, ["finish", "--id", "d"]).code, 0)
            t.expectNotNil(H.team(b)?.role("qa-2"))
            // One that ended and left leaves its name free.
            t.expectEqual(b.ask(.terminate, "qa-2").code, 0)
            out(b, "qa-2")
            _ = draft(b, ["new", "--name", "QA 2", "--id", "e"])
            _ = draft(b, ["set", "--id", "e"], input: #"{"tokens":1,"reportsTo":"cto"}"#)
            t.expectEqual(draft(b, ["finish", "--id", "e"]).code, 0)
            t.expectNotNil(H.team(b)?.role("qa-2"))
            t.expectEqual(RoleCommand.duplicate(paths: b.paths, project: b.project, role: "qa", caller: .agent("x")).code, 2)
            t.expectEqual(RoleCommand.duplicate(paths: b.paths, project: b.project, role: "nobody", caller: .person).code, 2)
            let out = RoleCommand.duplicate(paths: b.paths, project: b.project, role: "qa", caller: .person, now: { b.now })
            t.expect(out.text.hasSuffix("Copy, being set up (2)"), out.text)
            let before = H.team(b)?.roles.count
            let id = String(out.text.prefix { $0 != " " })
            t.expectEqual(draft(b, ["finish", "--id", id]).code, 0)
            t.expectEqual(H.team(b)?.roles.count, before.map { $0 + 1 })
            let copy = H.team(b)?.roles.first { $0.slug.hasSuffix("-copy") }, qa = H.team(b)?.role("qa")
            t.expectEqual(copy?.instructions, qa?.instructions); t.expectEqual(copy?.reportsTo, qa?.reportsTo); t.expectEqual(copy?.settings, qa?.settings)
        },
        bench("T-L26 finished, cut before its item was written, it is finished by being asked again, once") { t, b in
            _ = draft(b, ["new", "--name", "Growth", "--id", "d"])
            _ = draft(b, ["set", "--id", "d"], input: #"{"tokens":1,"reportsTo":"cto"}"#)
            try Store.open(b.paths).write { try $0.query("UPDATE roleDrafts SET state = 'finished', item = 'draft-d-x'") }
            t.expectEqual(draft(b, ["finish", "--id", "d"]).code, 0)
            t.expectEqual(H.store(b).state().all.map(\.item.id), ["draft-d-x"])
            t.expectEqual(b.role("growth")?.state, .ready)
            t.expectEqual(draft(b, ["finish", "--id", "d"]).code, 2)
            t.expectEqual(H.store(b).state().all.count, 1)
        },
    ]

    // MARK: tested before it is saved

    static func tried(_ b: Bench, _ json: String, role: String? = "qa", hello: Bool = true, caller: Caller = .person) -> TeamCommand.Output {
        RoleTrial.test(paths: b.paths, project: b.project, role: role, data: Data(json.utf8), hello: hello, json: false, probe: b.keeper.probe!, unsure: [], caller: caller)
    }

    static let trial: [TestCase] = [
        // theirs: server/src/__tests__/agent-test-environment-routes.test.ts › agent test-environment route › tests a prospective adapter switch before saving the agent
        // theirs: server/src/__tests__/agent-test-environment-routes.test.ts › agent test-environment route › tests the prospective managed Cursor API default without converting saved Legacy agents (%s)
        bench("agent-test-environment-routes.test.ts :740, :446 (T-L13) another agent is tested before it is saved, over the role's own folder and account; nothing of the role changes") { t, b in
            let token = try TeamDeskSuite.desk(b).token()
            _ = try TeamCommand.updateTeams(b.paths) { $0.projects[b.project]?.configDir = "/home/dev/.claude-work" }
            let claude = tried(b, "{}")
            t.expectEqual(claude.code, 0, claude.text)
            t.expect(claude.text.hasPrefix("core-exec-team/qa (claude): pass"), claude.text)
            t.expect(b.probe.read("env").contains("CLAUDE_CONFIG_DIR=/home/dev/.claude-work"))
            let codex = tried(b, #"{"agent":"codex"}"#)
            t.expectEqual(codex.code, 1); t.expect(codex.text.hasPrefix("core-exec-team/qa (codex): fail"), codex.text)
            t.expectEqual(H.team(b)?.role("qa")?.settings.agent, .claude)
            t.expectEqual(try TeamDeskSuite.desk(b).token(), token)
            t.expect(!TeamDeskSuite.rows(b).contains { _ in true })
            let nobody = tried(b, "{}", role: nil)
            t.expect(nobody.text.hasPrefix("core-exec-team/a role not saved (claude): pass"), nobody.text)
            t.expectEqual(tried(b, "{}", role: "nobody").code, 2)
        },
        // theirs: server/src/__tests__/agent-test-environment-routes.test.ts › agent test-environment route › requires agent update permission to test a prospective adapter switch
        bench("agent-test-environment-routes.test.ts :753 (T-L13) a test of what is not saved is the person's; STOP holds its hello, and not what spends nothing") { t, b in
            t.expectEqual(tried(b, "{}", caller: .agent("x")).code, 2)
            try RegistroSwitches(paths: b.paths).setStopped(project: b.project, true)
            t.expectEqual(tried(b, "{}").code, 3)
            t.expectEqual(b.probe.calls, [])
            t.expectEqual(tried(b, "{}", hello: false).code, 0)
        },
        // theirs: server/src/__tests__/agent-test-environment-routes.test.ts › agent test-environment route › tests the instance default sandbox when the agent inherits its environment
        // theirs: server/src/__tests__/agent-test-environment-routes.test.ts › agent test-environment route › resolves the saved agent environment when the request selection is $selection
        // theirs: server/src/__tests__/agent-test-environment-routes.test.ts › agent test-environment route › keeps an explicit local override ahead of the instance sandbox default
        bench("agent-test-environment-routes.test.ts :596, :614, :645 (T-L13) what it does not say is the saved role's, or the team's; what it says is before them; of another agent, the saved model and effort are not its own") { t, b in
            var saved = ProbeConfig(agent: .claude, folder: "/a", model: "m", effort: "high", maxTurns: 3, environment: ["CLAUDE_CONFIG_DIR": "/c", "K": "1"], command: "/cmd")
            var d = RoleTrial.Draft()
            t.expectEqual(RoleTrial.config(d, over: saved), saved)
            d.agent = .claude
            t.expectEqual(RoleTrial.config(d, over: saved), saved)
            d.agent = .codex
            var want = saved
            want.agent = .codex; want.model = ""; want.effort = ""; want.command = nil
            t.expectEqual(RoleTrial.config(d, over: saved), want)
            d.folder = "/b"; d.model = "n"; d.effort = "low"; d.maxTurns = 9; d.command = "/x"; d.credentials = ["K": "2", "OPENAI_API_KEY": "k"]
            saved.folder = "/a"
            t.expectEqual(RoleTrial.config(d, over: saved), ProbeConfig(agent: .codex, folder: "/b", model: "n", effort: "low", maxTurns: 9, environment: ["CLAUDE_CONFIG_DIR": "/c", "K": "2", "OPENAI_API_KEY": "k"], command: "/x"))
            let other = b.probe.root + "/other"
            try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
            t.expectEqual(tried(b, #"{"folder":"\#(other)"}"#).code, 0)
            t.expect(b.probe.read("pwd").hasSuffix("/other\n"))
        },
        // theirs: server/src/__tests__/agent-test-environment-routes.test.ts › agent test-environment route › passes one-shot provider credentials only to the probe, never persistence normalization
        bench("agent-test-environment-routes.test.ts :921 (T-L13) a key said for a test is the test's alone: the agent has it, nothing says it and nothing keeps it") { t, b in
            let out = tried(b, #"{"credentials":{"ANTHROPIC_API_KEY":"fake-once"}}"#)
            t.expectEqual(out.code, 0, out.text)
            t.expect(b.probe.read("env").contains("ANTHROPIC_API_KEY=fake-once"))
            t.expect(!out.text.contains("fake-once"))
            t.expect(!b.logged.joined().contains("fake-once"))
            for root in [b.paths.home, b.folder] {
                for path in (try? FileManager.default.subpathsOfDirectory(atPath: root)) ?? [] {
                    let data = FileManager.default.contents(atPath: root + "/" + path) ?? Data()
                    t.expect(data.range(of: Data("fake-once".utf8)) == nil, path)
                }
            }
            b.probe.write("env", "")
            t.expectEqual(tried(b, "{}").code, 0)
            t.expect(!b.probe.read("env").contains("ANTHROPIC_API_KEY"), "and is gone with it")
        },
        // theirs: server/src/__tests__/agent-test-environment-routes.test.ts › agent test-environment route › rejects non-provider variables in one-shot credentials
        bench("agent-test-environment-routes.test.ts :932 (T-L13) no variable but those that sign in, no field it does not know, nothing that is not what it should be: nothing is started") { t, b in
            for json in [#"{"credentials":{"NODE_OPTIONS":"--require x"}}"#, #"{"credentials":{"PATH":"/x"}}"#, #"{"credentials":{"CLAUDE_CONFIG_DIR":"/x"}}"#, #"{"credentials":{"ANTHROPIC_BASE_URL":"http://x"}}"#,
                         #"{"credentials":["x"]}"#, #"{"credentials":{"ANTHROPIC_API_KEY":1}}"#, #"{"salary":1}"#, #"{"agent":"nobody"}"#, #"{"agent":1}"#, #"{"folder":"rel"}"#, #"{"command":"rel"}"#,
                         #"{"maxTurns":0}"#, #"{"maxTurns":1.5}"#, #"{"maxTurns":true}"#, #"{"model":"a\nb"}"#, "[]", "x", #"{"effort":"huge"}"#, #"{"model":"claude-haiku-4-5","effort":"low"}"#, #"{"agent":"opencode","effort":"low"}"#] {
                t.expectEqual(tried(b, json).code, 2, json)
            }
            t.expectEqual(b.probe.calls, [])
            t.expectEqual(tried(b, #"{"model":"claude-opus-5-5","effort":"xhigh","maxTurns":1,"agent":null}"#).code, 0)
            t.expect(b.probe.read("args").contains("claude-opus-5-5") && b.probe.read("args").contains("xhigh"), b.probe.read("args"))
        },
        // theirs: ui/src/lib/test-agent-setup.test.ts › does not report a connection when runtime readiness passes but provider authentication fails
        // theirs: ui/src/lib/test-agent-setup.test.ts › does not repeat a completed model probe
        // theirs: ui/src/lib/test-agent-setup.test.ts › preserves runtime warnings after a successful provider request
        bench("test-agent-setup.test.ts :46, :100, :114 (T-L13) an agent that is there and not signed in is no pass; one hello is said; a warning stays beside a hello that passed") { t, b in
            t.expectEqual(RoleTrial.test(paths: b.paths, project: b.project, role: "qa", data: Data("{}".utf8), hello: true, json: false, probe: b.keeper.probe!, unsure: ["the environment is this shell's"], caller: .person).code, 3)
            t.expectEqual(b.probe.calls.filter { $0 == "hello" }.count, 1)
            b.probe.fake(stderr: "Please run claude login", exit: 1)
            let out = tried(b, "{}")
            t.expect(out.code != 0 && !out.text.contains("): pass"), out.text)
        },
        // theirs: ui/src/lib/agent-setup-fields.test.ts › model-specific setup efforts › offers current Claude efforts without offering them on Haiku
        // theirs: ui/src/lib/agent-setup-fields.test.ts › model-specific setup efforts › caps Luna at max while exposing ultra on Sol
        TestCase("agent-setup-fields.test.ts :6, :19 (T-L29) the efforts a model takes") { t in
            let all = ["low", "medium", "high", "xhigh", "max"]
            for model in ["claude-fable-5-1", "claude-fable-5", "claude-sonnet-5-5", "claude-opus-5-5", "claude-opus-5", "claude-opus-4-8", "claude-opus-4-7", "us.anthropic.claude-opus-5-5", "anthropic.claude-sonnet-5", "claude-opus-5-5[1m]", " claude-opus-5 "] {
                t.expectEqual(RoleEfforts.claude(model), all, model)
            }
            for model in ["claude-haiku-4-5", "eu.anthropic.claude-haiku-5"] { t.expectEqual(RoleEfforts.claude(model), [], model) }
            for model in ["claude-sonnet-4-6", "claude-opus-4-6-v1"] { t.expectEqual(RoleEfforts.claude(model), ["low", "medium", "high", "max"], model) }
            for model in ["claude-sonnet-4-5", "claude-opus-5-6", "another", ""] { t.expectEqual(RoleEfforts.claude(model), ["low", "medium", "high"], model) }
            t.expectEqual(RoleEfforts.codex("gpt-6-luna"), all)
            t.expectEqual(RoleEfforts.codex("gpt-6-sol"), all + ["ultra"])
            t.expectEqual(RoleEfforts.codex("gpt-5.6-terra"), all + ["ultra"])
            t.expectEqual(RoleEfforts.codex("gpt-5.4"), ["minimal", "low", "medium", "high", "xhigh"])
        },
    ]
}
