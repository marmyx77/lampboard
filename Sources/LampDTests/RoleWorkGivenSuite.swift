import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// T-C02, T-C03, T-C07…T-C10, T-C18 on the machine: an item given, written for another,
/// answered for another, by a person and by an agent that is a role. Paperclip's
/// agent-interaction-mutations.test.ts, agent-interaction-permissions.test.ts,
/// agent-permissions-routes.test.ts and issue-assignee-invokability-routes.test.ts.
enum RoleWorkGivenSuite {

    typealias Bench = RoleKeeperSuite.Bench
    static let qa = RoleAssignment.Actor.agent(role: "core-exec-team/qa"), cto = RoleAssignment.Actor.agent(role: "core-exec-team/cto"),
               ceo = RoleAssignment.Actor.agent(role: "core-exec-team/ceo"), someone = RoleAssignment.Actor.agent(role: nil)

    static func bench(_ name: String, _ body: @escaping (Assertions, Bench) throws -> Void) -> TestCase {
        TestCase(name) { t in
            let b = Bench()
            defer { b.remove() }
            do { try body(t, b) } catch { t.fail("threw: \(error)") }
        }
    }
    static func desk(_ b: Bench) -> RoleAssignDesk { RoleAssignDesk(paths: b.paths) }
    static func store(_ b: Bench) -> RegistroStore { RegistroStore(paths: b.paths) }
    @discardableResult
    static func item(_ b: Bench, _ id: String, _ role: String?, project: String? = nil) -> String {
        try? store(b).append(RegistroEvent(at: b.now, .created(RegistroItem(id: id, kind: .question, title: id, owner: ItemOwner(project: project ?? b.project, role: role), account: "a", author: role ?? "x",
                                                                          source: ItemSource(text: "x", via: "t"), createdAt: b.now))))
        return id
    }
    static func give(_ b: Bench, _ id: String, _ to: String, by actor: RoleAssignment.Actor) -> String? {
        let state = store(b).state()
        return desk(b).refusal(give: state[id]!, to: to, by: actor, in: state)
    }
    static func does(_ b: Bench, _ words: [String], by actor: RoleAssignment.Actor) -> String? { desk(b).refusal(["item"] + words, by: actor) }
    static func off(_ b: Bench, _ role: String, _ setting: RoleInteraction) { _ = RoleSwitches.may(paths: b.paths, project: b.project, role: role, patch: .init(deny: [setting.rawValue]), json: false, caller: .person) }
    static func reset(_ b: Bench, _ role: String, _ setting: RoleInteraction) { _ = RoleSwitches.may(paths: b.paths, project: b.project, role: role, patch: .init(reset: [setting.rawValue]), json: false, caller: .person) }

    static let suite = TestSuite("lampd: work given to a role", who + strangers + lives + settings + policy + screen)

    static let who: [TestCase] = [
        bench("which role runs a command: the run it is in, by its unit, and no other that begins like it; the conversation of a run, the director's; an agent that is none; the person") { t, b in
            b.start("qa"); b.start("cto")
            func actor(_ unit: String? = nil, _ session: String? = nil, _ caller: Caller = .agent("x")) -> RoleAssignment.Actor {
                RoleAssignDesk.actor(paths: b.paths, caller: caller, cgroup: unit.map { "0::/user.slice/user@1000.service/app.slice/\($0).service\n" } ?? "0::/user.slice\n", session: session)
            }
            t.expectEqual(actor(TaskExecutor.unitName("core-qa-1")), qa)
            t.expectEqual(actor(TaskExecutor.unitName("core-cto-2")), cto)
            t.expectEqual(actor(TaskExecutor.unitName("core-qa-1") + "-2"), qa, "a unit of its own")
            t.expectEqual(actor(TaskExecutor.unitName("core-qa-12")), .stranger, "another unit: a run nobody knows has no role's rights")
            t.expectEqual(actor(TaskExecutor.unitName("core-qa")), .stranger)
            let session = "11111111-1111-4111-8111-111111111111", other = "22222222-2222-4222-8222-222222222222"
            try TaskLedger(paths: b.paths).write(runs: [TaskRunRecord(task: "core-qa-1", run: 1, unit: TaskExecutor.unitName("core-qa-1"), phase: .finished, at: b.now, account: "a", session: session)])
            t.expectEqual(actor(nil, session), qa)
            t.expectEqual(actor(nil, other), someone)
            _ = try TeamCommand.updateTeams(b.paths) { $0.projects[b.project]?.directorSession = other }
            t.expectEqual(actor(nil, other), ceo)
            t.expectEqual(actor(TaskExecutor.unitName("core-cto-2"), other), cto, "the unit before the conversation")
            t.expectEqual(actor(TaskExecutor.unitName("core-qa-1"), session, .person), .person)
            t.expectEqual(actor(nil, "not an id"), .stranger)
        },
    ]

    static func life(_ b: Bench, _ role: String, _ state: RoleState, _ holds: [RoleHold] = []) throws {
        try b.store.update("core-exec-team/\(role)") { _ in RoleStanding(id: "core-exec-team/\(role)", state: state, holds: holds, operation: RoleOperation(id: "o"), updatedAt: b.now) }
    }

    static let strangers: [TestCase] = [
        bench("verify7 (4): with lane agents' proof, the run is the proved one; a unit named in the cgroup and not proved is nobody's; with none proved and no unit, the conversation is read as before") { t, b in
            b.start("qa"); b.start("cto")
            let forged = "0::/user.slice/user@1000.service/app.slice/\(TaskExecutor.unitName("core-qa-1")).service\n"
            func actor(_ proof: RoleAssignDesk.ProvedRun?, _ cgroup: String = "0::/user.slice\n", _ session: String? = nil) -> RoleAssignment.Actor {
                RoleAssignDesk.actor(paths: b.paths, caller: .agent("x"), cgroup: cgroup, session: session, proved: proof)
            }
            t.expectEqual(actor(nil, forged), qa, "today: by its name")
            t.expectEqual(actor({ nil }, forged), .stranger, "named, and not proved")
            t.expectEqual(actor({ ("core-exec-team", "cto") }, forged), cto, "the proof, not the name")
            t.expectEqual(actor({ ("core-exec-team", nil) }), .stranger, "a run of no role")
            let other = "22222222-2222-4222-8222-222222222222"
            _ = try TeamCommand.updateTeams(b.paths) { $0.projects[b.project]?.directorSession = other }
            t.expectEqual(actor({ nil }, "0::/user.slice\n", other), ceo, "no run claimed: the conversation")
            t.expectEqual(actor({ nil }, forged, other), .stranger, "a run claimed and not proved is not taken for its conversation either")
        },
        // The seam lampd's main gives (D381): without `proveRuns()` the process is taken for what it is told.
        bench("verify7 (5), by the real binary: a process told it is qa's run, with no run of qa's above it, is nobody's role; lampd asks the proof, never what it was told") { t, b in
            item(b, "own", "qa")
            b.environment[RunScope.projectVariable] = b.project
            b.environment[RunScope.roleVariable] = "qa"
            let out = TeamDeskSuite.lampd(b, ["item", "say", "--item", "own", "--text", "mine"], agent: true)
            t.expect(out.code == 1 && out.err.contains("whose you are is not known"), "\(out.code) \(out.err)")
            t.expectEqual(store(b).state()["own"]?.thread.count, 0, "nothing was said in qa's name")
        },
        bench("verify3: whose session it is is read below the outermost agent above, not from what a command cleans or changes of its own; with none above, from its own") { t, b in
            let a = "11111111-1111-4111-8111-111111111111", other = "22222222-2222-4222-8222-222222222222"
            func session(_ mine: String?, _ above: [(String, [String: String])]) -> String? {
                Caller.session(environment: mine.map { ["CLAUDE_CODE_SESSION_ID": $0] } ?? [:], above: above.map { (name: $0.0, variables: $0.1) })
            }
            t.expectEqual(session(nil, [("bash", [:]), ("claude", ["CLAUDE_CODE_SESSION_ID": "x"]), ("zsh", [:])]), nil, "what claude was itself given is not the session")
            t.expectEqual(session(nil, [("bash", ["CLAUDE_CODE_SESSION_ID": a]), ("claude", [:])]), a, "env -u below claude is read through")
            t.expectEqual(session(other, [("env", ["CLAUDE_CODE_SESSION_ID": a]), ("claude", [:])]), a, "nor is another's taken")
            t.expectEqual(session(other, [("bash", ["CLAUDE_CODE_SESSION_ID": other]), ("sh", ["CLAUDE_CODE_SESSION_ID": a]), ("claude", [:])]), a, "the outermost below the agent")
            t.expectEqual(session(other, [("claude", [:])]), other, "the agent's own child")
            t.expectEqual(session(other, [("zsh", [:])]), other, "with no agent above, what it was given")
            t.expectEqual(session(nil, [("bash", [:]), ("claude", ["X": "y"]), ("codex", [:]), ("sh", ["CLAUDE_CODE_SESSION_ID": a])]), nil, "below the outermost agent alone")
        },
        bench("verify3: an agent nobody knows the role of — no run, no conversation — gives, says, settles and writes for nobody's items; its own claims of none, as before") { t, b in
            let stranger = RoleAssignment.Actor.stranger
            t.expectEqual(RoleAssignDesk.actor(paths: b.paths, caller: .agent("x"), cgroup: "", session: nil), stranger)
            t.expectEqual(RoleAssignDesk.actor(paths: b.paths, caller: .agent("x"), cgroup: "", session: "not an id"), stranger)
            t.expectEqual(RoleAssignDesk.actor(paths: b.paths, caller: .agent("x"), cgroup: "", session: nil, scope: RunScope(project: b.project, role: "qa", run: "t#1")),
                          .agent(role: "\(b.project)/qa"), "a run the executor told its role is that role's (the one reading of D239)")
            t.expectEqual(RoleAssignDesk.actor(paths: b.paths, caller: .agent("x"), cgroup: "", session: nil, scope: RunScope(project: b.project)), stranger, "a run of no role is still nobody's role")
            t.expectEqual(RoleAssignDesk.actor(paths: b.paths, caller: .person, cgroup: "", session: nil, scope: RunScope(project: b.project, role: "qa")), .person, "the person is the person")
            t.expectEqual(RoleAssignDesk.actor(paths: b.paths, caller: .agent("x"), cgroup: "", session: "11111111-1111-4111-8111-111111111111"), someone, "a conversation that is no role's")
            item(b, "qa's", "qa"); item(b, "mine", nil)
            for verb in ["say", "note", "resolve", "withdraw", "give", "snooze", "join"] {
                t.expect(does(b, [verb, "--item", "qa's", "--text", "x", "--to", "x"], by: stranger)?.contains("whose you are is not known") == true, verb)
                t.expectNil(does(b, [verb, "--item", "qa's", "--text", "x", "--to", "x"], by: .person), verb)
            }
            t.expectNil(does(b, ["say", "--item", "mine", "--text", "x"], by: stranger), "nobody's item")
            t.expect(give(b, "qa's", "you", by: stranger)?.contains("not known") == true)
            t.expect(does(b, ["new", "--kind", "question", "--project", b.project, "--title", "t", "--role", "qa"], by: stranger)?.contains("whose role this is is not known") == true)
            t.expectNil(does(b, ["new", "--kind", "question", "--project", b.project, "--title", "t"], by: stranger))
            t.expect(RoleHireDesk.refusal(["item", "new", "--kind", "role_proposal", "--project", b.project, "--title", "t"], paths: b.paths, caller: .agent("x"), actor: stranger)?.contains("who proposes it is not known") == true)
        },
        bench("verify3: item gone of a role there, or of a conversation that is there, is the person's; relink of a role's conversation is its role's alone") { t, b in
            let session = "22222222-2222-4222-8222-222222222222", of = "33333333-3333-4333-8333-333333333333"
            _ = try TeamCommand.updateTeams(b.paths) { $0.projects[b.project]?.directorSession = session }
            item(b, "q", "qa")
            for actor in [ceo, cto, someone, RoleAssignment.Actor.stranger] {
                for owner in ["core-exec-team/qa", "core-exec-team/ceo", "core-exec-team#\(session)"] {
                    t.expect(does(b, ["gone", "--owner", owner], by: actor)?.contains("Only the person says it is gone") == true, "\(owner)")
                }
                t.expectNil(does(b, ["gone", "--owner", "core-exec-team/left"], by: actor), "one that is no role any more")
                t.expectNil(does(b, ["gone", "--owner", "core-exec-team#\(of)"], by: actor), "a conversation nobody knows")
                t.expect(does(b, ["relink", "--from", session, "--to", of], by: actor == ceo ? cto : actor)?.contains("a conversation of ceo's") == true, "\(actor)")
            }
            t.expectNil(does(b, ["relink", "--from", session, "--to", of], by: ceo), "the director rotates its own")
            t.expectNil(does(b, ["relink", "--from", of, "--to", session], by: someone))
            t.expect(does(b, ["relink", "--from", of, "--to", "44444444-4444-4444-8444-444444444444"], by: .stranger)?.contains("not known") == true)
            t.expectNil(does(b, ["gone", "--owner", "core-exec-team/qa"], by: .person))
            // By the real binary: the role's items stay its own.
            let out = TeamDeskSuite.lampd(b, ["item", "gone", "--owner", "core-exec-team/qa"], agent: true)
            t.expect(out.code == 1 && out.err.contains("Only the person says it is gone"), out.err)
            t.expectNil(store(b).state()["q"]?.ownerGoneTo)
        },
    ]

    static let lives: [TestCase] = [
        // theirs: server/src/services/agent-assignability.ts#assertAssignableAgent at dadbc495
        bench("T-C02 an item is given to a role that stands or is paused; not to one that is over, waits for a yes, is nobody, or answers to one that is over; the person and an agent alike") { t, b in
            item(b, "i", nil)
            for actor in [RoleAssignment.Actor.person, someone, cto] { t.expectNil(give(b, "i", "core-exec-team/qa", by: actor)) }
            t.expectNil(give(b, "i", "qa", by: .person), "by its bare name")
            t.expect(give(b, "i", "core-exec-team/nobody", by: .person)?.contains("is not a role of the team") == true)
            t.expect(give(b, "i", "elsewhere/nobody", by: .person)?.contains("elsewhere is another project") == true)
            _ = try TeamCommand.updateTeams(b.paths) { $0.projects["bare"] = TeamsConfig.Team(mode: .flat, director: nil) }
            item(b, "bare", nil, project: "bare")
            t.expectNil(give(b, "bare", "bare/nobody", by: .person), "one whose roles are not known is nobody's to judge")
            t.expectNil(give(b, "i", "you", by: .person))
            try life(b, "qa", .pendingApproval)
            t.expect(give(b, "i", "qa", by: .person)?.contains("waits for your yes") == true)
            try Store.open(b.paths).write { try $0.query("DELETE FROM roles") }
            try life(b, "qa", .paused, [.manual])
            t.expectNil(give(b, "i", "qa", by: .person))
            for actor in [someone, cto] { t.expect(give(b, "i", "qa", by: actor)?.contains("is paused") == true) }
            try Store.open(b.paths).write { try $0.query("DELETE FROM roles") }
            _ = b.ask(.terminate, "cto")
            for actor in [RoleAssignment.Actor.person, someone] {
                t.expect(give(b, "i", "cto", by: actor)?.contains("is no longer a role") == true)
                t.expect(give(b, "i", "qa", by: actor)?.contains("answers to") == true, give(b, "i", "qa", by: actor) ?? "")
            }
            t.expect(desk(b).assign("core-exec-team/cto", kind: .routine, by: .person)?.contains("cannot be given a routine") == true)
        },
        bench("fence.sh: a gift is read once, into a role or a conversation that is there; every other way to write it is refused, and the rules are asked of what it is") { t, b in
            let session = "22222222-2222-4222-8222-222222222222", of = "33333333-3333-4333-8333-333333333333", made = "44444444-4444-4444-8444-444444444444"
            _ = try TeamCommand.updateTeams(b.paths) { $0.projects["gg"] = $0.projects[b.project]; $0.projects[b.project]?.directorSession = session }
            item(b, "i", "cto")
            let p = b.project
            try store(b).append(RegistroEvent(at: b.now, .created(RegistroItem(id: "filed", kind: .question, title: "f", owner: ItemOwner(project: p, chain: [of]), account: "a", author: "x", source: ItemSource(text: "x", via: "t"), createdAt: b.now))))
            for to in ["\(p)/qa#x", "\(p)/qa#\(session)", "gg/qa", "gg/qa#1", "gg#\(session)", "\(p)#x", "\(p)#\(made)", "\(p)#", "#\(session)", "\(p)#\(session)#x", p.uppercased() + "/qa", "\(p)/QA", "\(p)/qa ", " qa",
                       "\(p)//qa", "\(p)/qa/", "/\(p)/qa", "\(p)/nobody", "nobody", "You", "", " "] {
                for actor in [RoleAssignment.Actor.person, someone, ceo] { t.expectNotNil(give(b, "i", to, by: actor), "«\(to)»") }
            }
            for to in ["qa", "\(p)/qa", "you", "\(p)#\(session)", "\(p)#\(of)"] { t.expectNil(give(b, "i", to, by: .person), to) }
            t.expectNil(give(b, "i", "\(p)#\(of)", by: someone))
            // A role's conversation is the role: paused, over, out of reach, off.
            t.expect(give(b, "i", "\(p)#\(session)", by: qa)?.contains("neither") == true)
            t.expectNil(give(b, "i", "\(p)#\(session)", by: cto), "its manager")
            off(b, "ceo", .receiveAssignments)
            t.expect(give(b, "i", "\(p)#\(session)", by: cto)?.contains(RoleInteraction.receiveAssignments.rawValue) == true)
            reset(b, "ceo", .receiveAssignments)
            try life(b, "ceo", .paused, [.manual])
            t.expect(give(b, "i", "\(p)#\(session)", by: cto)?.contains("is paused") == true)
            t.expectNil(give(b, "i", "\(p)#\(session)", by: .person))
            try Store.open(b.paths).write { try $0.query("DELETE FROM roles") }
            try life(b, "ceo", .terminated)
            t.expect(give(b, "i", "\(p)#\(session)", by: .person)?.contains("no longer a role") == true)
            // To a conversation that is nobody's, a role gives when it may give in the whole project.
            t.expect(give(b, "i", "\(p)#\(of)", by: qa)?.contains("gives work to roles") == true)
            _ = RoleSwitches.may(paths: b.paths, project: p, role: "qa", patch: .init(assign: "project"), json: false, caller: .person)
            t.expectNil(give(b, "i", "\(p)#\(of)", by: qa))
        },
        bench("verify2 N11: a conversation's key is a project's: a «/» in it is refused, said as that") { t, b in
            item(b, "i", "cto")
            let session = "22222222-2222-4222-8222-222222222222"
            _ = try TeamCommand.updateTeams(b.paths) { $0.projects[b.project]?.directorSession = session }
            t.expectEqual(give(b, "i", "core-exec-team/qa#\(session)", by: .person), "core-exec-team/qa#\(session) is nobody: a role is project/role, a conversation project#session")
        },
        bench("verify2 N31, N32, V64 on the machine: a closed item, an ended role, a role that is no role wake nobody; a snooze over before the gift holds nothing") { t, b in
            func wake(_ id: String) -> Bool { if case .wake? = desk(b).given(store(b).state()[id]!) { return true }; return false }
            for id in ["open", "closed", "snoozed", "over"] { item(b, id, nil) }
            try store(b).append([RegistroEvent(at: b.now, .snoozed(item: "over", until: b.now.addingTimeInterval(-1))), RegistroEvent(at: b.now, .snoozed(item: "snoozed", until: b.now.addingTimeInterval(600)))])
            b.later(1)
            for id in ["open", "closed", "snoozed", "over"] { try store(b).append(RegistroEvent(at: b.now, .given(item: id, to: "core-exec-team/qa"))) }
            try store(b).append(RegistroEvent(at: b.now, .resolved(item: "closed", by: "x", result: nil)))
            t.expect(wake("open")); t.expect(!wake("closed")); t.expect(!wake("snoozed")); t.expect(wake("over"), "a snooze that was over")
            _ = b.ask(.terminate, "qa")
            t.expect(!wake("open"), "ended")
            item(b, "nobody", nil)
            try store(b).append(RegistroEvent(at: b.now, .given(item: "nobody", to: "core-exec-team/nobody")))
            t.expectNil(desk(b).given(store(b).state()["nobody"]!).flatMap { if case .wake = $0 { return $0 }; return nil })
        },
        bench("sent again to another is given to that one: the same rules") { t, b in
            item(b, "i", "cto")
            try store(b).append([RegistroEvent(at: b.now, .answered(item: "i", option: nil, text: "go", seq: nil, device: "phone"))])
            var desk = ItemDesk(paths: b.paths)
            for actor in [RoleAssignment.Actor.person, qa] {
                desk.actor = actor
                for to in ["elsewhere/qa", "core-exec-team/qa#x", "core-exec-team/nobody"] { t.expect(desk.refusal(RegistroAction(item: "i", verb: .retry, to: to), now: b.now) != nil, to) }
            }
            desk.actor = qa
            t.expect(desk.refusal(RegistroAction(item: "i", verb: .retry, to: "ceo"), now: b.now)?.contains("neither") == true)
        },
        // theirs: server/src/services/agent-invokability.ts#evaluateAgentInvokabilityFromDb at dadbc495
        bench("T-C03 a role that stands under one that is over is not started, and says whom to change; under one that is paused it is, with a warning; one whose store does not open takes no work") { t, b in
            t.expectEqual(b.gate("qa"), .go)
            _ = b.ask(.pause, "cto")
            t.expectEqual(b.gate("qa"), .go)
            t.expect(RoleCommand.show(project: b.project, role: "qa", json: false, keeper: b.keeper).text.contains("! QA") || RoleCommand.show(project: b.project, role: "qa", json: false, keeper: b.keeper).text.contains("which is paused"), RoleCommand.show(project: b.project, role: "qa", json: false, keeper: b.keeper).text)
            _ = b.ask(.terminate, "cto")
            guard case .no(let why) = b.gate("qa") else { return t.fail("qa may be started") }
            t.expect(why.contains("which is no longer a role"), why)
            t.expectEqual(b.gate("ceo"), .go)
            t.expectEqual(TeamCommand.wake(paths: b.paths, project: b.project, role: "qa", trigger: .message, now: b.now).code, 3)
            // Its own hold is said before its chain.
            try Store.open(b.paths).write { try $0.query("DELETE FROM roles WHERE role = 'qa'") }
            try life(b, "qa", .paused, [.budget])
            t.expectEqual(b.gate("qa"), .held([.budget]))
            try Data("not a store".utf8).write(to: URL(fileURLWithPath: Store.file(b.paths)))
            t.expect(RoleMembers.live(b.project, paths: b.paths).allSatisfy { $0.status == nil })
        },
        // theirs: server/src/__tests__/issue-assignee-invokability-routes.test.ts › agent delegation cycle guard › refuses an agent child assigned to the creator of an open ancestor
        bench("T-C08 an item an agent writes for another role is work given: refused when it hands back what that role handed down, for one that is paused, out of its reach; its own, and a claim of an agent nobody knows, are not") { t, b in
            item(b, "top", "cto")
            func new(_ role: String, _ actor: RoleAssignment.Actor, _ more: [String] = []) -> String? {
                does(b, ["new", "--kind", "question", "--project", b.project, "--title", "t", "--role", role] + more, by: actor)
            }
            t.expectNil(new("cto", qa))
            t.expect(new("cto", qa, ["--cause", "top"])?.contains("top, above this one, was written by cto") == true)
            t.expectNil(new("qa", qa, ["--cause", "top"]), "its own")
            t.expectNil(new("cto", someone, ["--cause", "top"]), "what it says it is")
            t.expectNil(new("cto", .person, ["--cause", "top"]))
            t.expect(new("ceo", qa)?.contains("neither") == true, "not its manager")
            t.expectNil(new("qa", cto)); t.expectNil(new("qa", ceo))
            t.expect(does(b, ["--kind", "question", "--project", b.project, "--title", "t", "--role", "ceo"], by: qa) != nil, "with the verb left out")
            // Given and not written: an item goes back to who wrote it, and not up to who wrote what it is of.
            item(b, "sub", "cto"); item(b, "over", "cto"); item(b, "own", "qa")
            t.expectNil(give(b, "sub", "cto", by: qa))
            try store(b).append(RegistroEvent(at: b.now, .joined(item: "own", into: "over", by: "x")))
            t.expect(give(b, "own", "cto", by: qa)?.contains("over, above this one, was written by cto") == true, give(b, "own", "cto", by: qa) ?? "")
            t.expectNil(give(b, "own", "cto", by: .person))
            try life(b, "qa", .paused, [.manual])
            t.expect(new("qa", cto)?.contains("is paused") == true)
            t.expectNil(new("qa", .person))
        },
    ]

    static let settings: [TestCase] = [
        // theirs: server/src/__tests__/agent-interaction-permissions.test.ts › individual agent interaction permissions › resolves absent settings without writing defaults, changes only supplied keys, and removes overrides with null
        bench("agent-interaction-permissions.test.ts :72 nothing is written until the person says; only what is named changes; reset, it is as it was never said") { t, b in
            func state() throws -> RoleSwitches.State { try RoleSwitches.state(paths: b.paths, project: b.project, role: "qa") }
            func rows() throws -> [String] { try Store.open(b.paths).read { try $0.all(RoleSwitches.self, order: "name").map { "\($0.id) \($0.name) \($0.value) \($0.by)" } } }
            func may(_ patch: RoleSwitches.Patch, _ role: String = "qa", _ caller: Caller = .person) -> TeamCommand.Output { RoleSwitches.may(paths: b.paths, project: b.project, role: role, patch: patch, json: false, caller: caller) }
            t.expectEqual(try state().effective, Dictionary(uniqueKeysWithValues: RoleInteraction.allCases.map { ($0.rawValue, true) }))
            t.expectEqual(may(.init()).code, 0)
            t.expect(!Store.exists(b.paths), "looked at, nothing is written")
            t.expectEqual(may(.init(deny: ["canEditOtherTasks"])).text, "qa may propose a role: each comes to you; gives work to: team; off: canEditOtherTasks")
            t.expectEqual(may(.init(allow: ["canCommentOnOtherTasks"], assign: "project")).code, 0)
            t.expectEqual(try rows(), ["core-exec-team/qa assign project person", "core-exec-team/qa canCommentOnOtherTasks on person", "core-exec-team/qa canEditOtherTasks off person"])
            t.expectEqual(try state().overrides, ["canCommentOnOtherTasks": true, "canEditOtherTasks": false])
            t.expectEqual(try state().effective["canEditOtherTasks"], false)
            t.expectEqual(try state().effective["canReceiveCommentsFromAgents"], true)
            t.expectEqual(try RoleSwitches.state(paths: b.paths, project: b.project, role: "cto").overrides, [:], "another's are another's")
            t.expectEqual(may(.init(reset: ["canEditOtherTasks", "canCommentOnOtherTasks"])).code, 0)
            t.expectEqual(try state().overrides, [:])
            t.expectEqual(try state().assign, "project")
            t.expectEqual(may(.init(propose: false)).text, "qa may not propose a role; gives work to: project")
            t.expectEqual(try state().proposes, false)
        },
        // theirs: server/src/__tests__/agent-interaction-permissions.test.ts › individual agent interaction permissions › rejects malformed patches and pending hires without side effects
        // theirs: server/src/__tests__/agent-interaction-permissions.test.ts › individual agent interaction permissions › allows own configuration reads but denies agent/CEO changes, foreign users, and humans without permission management
        bench("agent-interaction-permissions.test.ts :93, :107 what it does not know, for nobody, or by an agent, changes nothing of it; an agent reads it") { t, b in
            func may(_ patch: RoleSwitches.Patch, _ role: String = "qa", _ caller: Caller = .person) -> Int32 { RoleSwitches.may(paths: b.paths, project: b.project, role: role, patch: patch, json: false, caller: caller).code }
            t.expectEqual(may(.init(allow: ["canFly"], deny: ["canEditOtherTasks"])), 2)
            t.expectEqual(may(.init(deny: ["canConfigureOtherAgents"])), 2, "a setting with nothing behind it is none")
            t.expectEqual(may(.init(allow: ["canEditOtherTasks"], deny: ["canEditOtherTasks"])), 2)
            t.expectEqual(may(.init(deny: ["canEditOtherTasks"], assign: "everybody at once")), 2)
            t.expectEqual(may(.init(deny: ["canEditOtherTasks"], assign: "nobody-there")), 2)
            t.expectEqual(may(.init(deny: ["canEditOtherTasks"]), "nobody"), 2)
            t.expectEqual(may(.init(deny: ["canEditOtherTasks"]), "qa", .agent("x")), 2)
            t.expectEqual(may(.init(), "qa", .agent("x")), 0)
            t.expect(!Store.exists(b.paths))
            t.expectEqual(may(.init(assign: "ceo,cto")), 0)
        },
        // theirs: server/src/__tests__/agent-interaction-permissions.test.ts › individual agent interaction permissions › uses the real CLI against HTTP and PostgreSQL for inspect, all eleven settings, and reset
        // theirs: cli/src/__tests__/agent-lifecycle.test.ts › agent lifecycle commands › grants and revokes one permission without replacing the grant list
        TestCase("agent-interaction-permissions.test.ts :136, agent-lifecycle.test.ts :163 every setting by the real binary: off, read, on again; each alone") { t in
            let b = Bench()
            defer { b.remove() }
            let p = ["role", "may", "--project", b.project, "--role", "qa"]
            func state() -> [String: Any] { ((try? JSONSerialization.jsonObject(with: Data(TeamDeskSuite.lampd(b, p + ["--json"]).out.utf8))) as? [String: Any]) ?? [:] }
            for setting in RoleInteraction.allCases.map(\.rawValue) {
                t.expectEqual(TeamDeskSuite.lampd(b, p + ["--deny", setting]).code, 0)
                t.expectEqual(state()["overrides"] as? [String: Bool], [setting: false], setting)
                t.expectEqual((state()["effective"] as? [String: Bool])?.filter { !$0.value }.map(\.key), [setting])
                t.expectEqual(TeamDeskSuite.lampd(b, p + ["--reset", setting]).code, 0)
            }
            t.expectEqual(TeamDeskSuite.lampd(b, p + ["--deny", "canEditOtherTasks", "--deny", "canCommentOnOtherTasks", "--assign", "cto"]).code, 0)
            t.expectEqual((state()["overrides"] as? [String: Bool])?.count, 2)
            t.expectEqual(state()["assign"] as? String, "cto")
            t.expectEqual(TeamDeskSuite.lampd(b, p + ["--deny", "nothing"]).code, 2)
        },
    ]

    static let policy: [TestCase] = [
        // theirs: server/src/__tests__/agent-interaction-mutations.test.ts › agent interaction mutation boundaries › keeps unrestricted peer comments and edits working without persisting defaults
        // theirs: server/src/__tests__/agent-interaction-mutations.test.ts › agent interaction mutation boundaries › rejects an outgoing comment on an unassigned task but permits self comments
        // theirs: server/src/__tests__/agent-interaction-mutations.test.ts › agent interaction mutation boundaries › blocks incoming comments before saving anything, including through plugin host services
        bench("agent-interaction-mutations.test.ts :40, :50, :63 a word on another's item: said, until either side's setting is off; on nobody's it is still not its own; on its own always") { t, b in
            item(b, "mine", "qa"); item(b, "theirs", "cto"); item(b, "nobody", nil)
            for verb in ["say", "note"] {
                for id in ["mine", "theirs", "nobody"] { t.expectNil(does(b, [verb, "--item", id, "--text", "x"], by: qa)) }
                off(b, "qa", .commentOnOthers)
                t.expectNil(does(b, [verb, "--item", "mine", "--text", "x"], by: qa))
                for id in ["theirs", "nobody"] { t.expect(does(b, [verb, "--item", id, "--text", "x"], by: qa)?.contains("canCommentOnOtherTasks of qa is off") == true, "\(verb) \(id)") }
                t.expectNil(does(b, [verb, "--item", "theirs", "--text", "x"], by: ceo), "another role's is its own setting")
                t.expectNil(does(b, [verb, "--item", "theirs", "--text", "x"], by: someone), "an agent that is no role has none")
                reset(b, "qa", .commentOnOthers)
                off(b, "cto", .receiveComments)
                t.expect(does(b, [verb, "--item", "theirs", "--text", "x"], by: qa)?.contains("canReceiveCommentsFromAgents of cto is off") == true)
                t.expectNil(does(b, [verb, "--item", "theirs", "--text", "x"], by: cto))
                t.expectNil(does(b, [verb, "--item", "nobody", "--text", "x"], by: qa))
                _ = RoleSwitches.may(paths: b.paths, project: b.project, role: "cto", patch: .init(allow: [RoleInteraction.receiveComments.rawValue], assign: "project"), json: false, caller: .person)
                t.expectNil(does(b, [verb, "--item", "theirs", "--text", "x"], by: qa), "said to be on, it is on")
                reset(b, "cto", .receiveComments)
            }
        },
        // theirs: server/src/__tests__/agent-interaction-mutations.test.ts › agent interaction mutation boundaries › keeps comments independent from task-edit permission
        // theirs: server/src/__tests__/agent-interaction-mutations.test.ts › agent interaction mutation boundaries › blocks peer edits and reassignment-to-self against the current owner
        // theirs: server/src/__tests__/agent-interaction-mutations.test.ts › agent interaction mutation boundaries › checks a work product's destination task when moving it from the sender's own task
        bench("agent-interaction-mutations.test.ts :86, :94, :256 every verb that changes an item is an edit of who has it now; a word is not; joined to another's, the other's setting counts") { t, b in
            item(b, "mine", "qa"); item(b, "theirs", "cto")
            off(b, "cto", .receiveEdits)
            for verb in ["resolve", "withdraw", "close", "settle", "did", "done", "snooze", "tick", "join", "reopen", "undo", "change", "retry", "wake", "seen", "split", "run", "answer", "accept_unverified", "clear"] {
                t.expect(does(b, [verb, "--item", "theirs"], by: qa)?.contains("canReceiveTaskEditsFromAgents of cto is off") == true, verb)
                t.expectNil(does(b, [verb, "--item", "theirs"], by: cto), verb)
                t.expectNil(does(b, [verb, "--item", "mine"], by: qa), verb)
                t.expectNil(does(b, [verb, "--item", "theirs"], by: .person), verb)
            }
            for verb in ["say", "note", "show", "list", "attach"] { t.expectNil(does(b, [verb, "--item", "theirs", "--text", "x"], by: qa), verb) }
            t.expect(does(b, ["join", "--item", "mine", "--to", "theirs"], by: qa) != nil)
            t.expect(give(b, "theirs", "you", by: qa)?.contains("canReceiveTaskEditsFromAgents of cto") == true, "taken from who has it")
            t.expect(give(b, "theirs", "qa", by: qa) != nil)
            // Given on, it is who has it now's.
            try store(b).append(RegistroEvent(at: b.now, .given(item: "theirs", to: "core-exec-team/qa")))
            t.expectNil(does(b, ["resolve", "--item", "theirs"], by: qa))
            try store(b).append(RegistroEvent(at: b.now, .given(item: "mine", to: "core-exec-team/cto")))
            t.expect(does(b, ["resolve", "--item", "mine"], by: qa) != nil)
            // Its owner gone, it is whom it passed to's.
            item(b, "left", "gone")
            try store(b).append(RegistroEvent(at: b.now, .ownerGone(owner: "core-exec-team/gone", to: "cto")))
            t.expect(does(b, ["resolve", "--item", "left"], by: qa) != nil)
        },
        // theirs: server/src/__tests__/agent-interaction-mutations.test.ts › agent interaction mutation boundaries › rejects creating work for a protected recipient without inserting a task
        // theirs: server/src/__tests__/agent-interaction-mutations.test.ts › agent interaction mutation boundaries › checks assignment restrictions on native create_task before saving tasks or enqueueing wakes
        // theirs: server/src/__tests__/agent-interaction-mutations.test.ts › agent interaction mutation boundaries › blocks parent influence when creating a child even if the child is self-assigned
        bench("agent-interaction-mutations.test.ts :102, :121, :217 work for a role that takes none from agents, from one that gives none, to the person from one that may not") { t, b in
            item(b, "mine", "qa"); item(b, "free", nil)
            off(b, "cto", .receiveAssignments)
            t.expect(give(b, "mine", "cto", by: qa)?.contains("canReceiveAssignmentsFromAgents of cto is off") == true)
            t.expectNil(give(b, "mine", "cto", by: .person))
            t.expect(does(b, ["new", "--project", b.project, "--kind", "question", "--title", "t", "--role", "cto"], by: qa) != nil)
            reset(b, "cto", .receiveAssignments); off(b, "qa", .assignRoles)
            t.expect(give(b, "mine", "cto", by: qa)?.contains("canAssignTasksToAgents of qa is off") == true)
            t.expectNil(give(b, "mine", "you", by: qa))
            off(b, "qa", .assignPerson)
            t.expect(give(b, "mine", "you", by: qa)?.contains("canAssignTasksToHumans of qa is off") == true)
        },
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › grants tasks:assign by default when board creates a new agent
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › exposes explicit task assignment access on agent detail
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › reports simple-mode task assignment as enabled for active company agent members
        bench("agent-permissions-routes.test.ts :1415, :2208, :2238 whom a role gives work to: those below it and its manager until the person says; shown with the role; a scope that cannot be read is no yes") { t, b in
            item(b, "i", "qa")
            t.expectNil(give(b, "i", "cto", by: qa))
            t.expect(give(b, "i", "ceo", by: qa)?.contains("--assign project") == true)
            _ = RoleSwitches.may(paths: b.paths, project: b.project, role: "qa", patch: .init(assign: "project"), json: false, caller: .person)
            t.expectNil(give(b, "i", "ceo", by: qa))
            t.expect(RoleCommand.show(project: b.project, role: "qa", json: true, keeper: b.keeper).text.contains(#""assign":"project""#))
            _ = RoleSwitches.may(paths: b.paths, project: b.project, role: "qa", patch: .init(assign: "ceo"), json: false, caller: .person)
            t.expectNil(give(b, "i", "ceo", by: qa))
            t.expect(give(b, "i", "cto", by: qa)?.contains("ceo alone") == true)
            // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › keeps task assignment enabled when agent creation privilege is enabled
            for proposes in [true, false] {
                _ = RoleSwitches.may(paths: b.paths, project: b.project, role: "qa", patch: .init(propose: proposes), json: false, caller: .person)
                t.expectNil(give(b, "i", "ceo", by: qa), "proposing is another thing")
            }
            try Store.open(b.paths).write { try $0.query("UPDATE roleSwitches SET value = 'x y'") }
            t.expect(give(b, "i", "ceo", by: qa)?.contains("cannot be read") == true)
        },
        // theirs: server/src/__tests__/grok-local-skill-sync.test.ts › grok local skill sync › tracks unavailable desired Grok skills as missing without persistent install state
        bench("E-E10 on the role's page: a skill given whose files went is missing, with why, and warned of; the others are mounted") { t, b in
            _ = SkillVerbSuite.new(b.paths, "Audit", "audit", "Audit it.")
            t.expectEqual(SkillVerbSuite.run(b.paths, ["skill", "assign", "--role", "\(b.project)/qa", "--mode", "add", "audit"]).code, 0)
            let before = RoleCommand.show(project: b.project, role: "qa", json: true, keeper: b.keeper).text
            t.expect(before.contains(#""skillsGiven":[{"name":"audit","state":"configured","version":1}]"#) && before.contains(#""skillWarnings":[]"#), before)
            if let audit = SkillVerbSuite.shelf(b.paths).find("audit") { try? FileManager.default.removeItem(atPath: SkillStore(paths: b.paths).folder(audit.hash)) }
            let json = RoleCommand.show(project: b.project, role: "qa", json: true, keeper: b.keeper).text
            t.expect(json.contains(#""state":"missing""#) && json.contains("has no files on lampd's shelf any more (version 1)"), json)
            t.expect(json.contains(#""skillWarnings":["the skill «audit» is given to this role"#), json)
            t.expect(RoleCommand.show(project: b.project, role: "qa", json: false, keeper: b.keeper).text.contains("  ! the skill «audit» is given to this role but its files are unavailable"))
            t.expect(!RoleCommand.show(project: b.project, role: "cto", json: false, keeper: b.keeper).text.contains("«audit»"), "another role's page says nothing of it")
        },
    ]

    static let screen: [TestCase] = [
        TestCase("by the real binary: the person gives an item to a role that is over and is told why, nothing moves; an agent writes another's item and is told the setting") { t in
            let b = Bench()
            defer { b.remove() }
            item(b, "i", nil)
            _ = b.ask(.terminate, "cto")
            let given = TeamDeskSuite.lampd(b, ["item", "give", "--item", "i", "--to", "core-exec-team/cto"])
            t.expect(given.code == 1 && given.err.contains("cto is no longer a role") || given.err.contains("CTO is no longer a role"), "\(given)")
            t.expectNil(store(b).state()["i"]?.givenTo)
            t.expect(TeamDeskSuite.lampd(b, ["item", "give", "--item", "i", "--to", "core-exec-team/qa"]).err.contains("answers to"))
            // An agent of the director's conversation, on another role's item.
            let session = "22222222-2222-4222-8222-222222222222"
            _ = try? TeamCommand.updateTeams(b.paths) { $0.projects[b.project]?.directorSession = session }
            item(b, "theirs", "qa")
            off(b, "qa", .receiveComments)
            guard let binary = ProcessInfo.processInfo.environment["LAMPD_BIN"] else { return t.fail("no LAMPD_BIN") }
            let process = RoleKillSuite.lampd(binary, ["item", "say", "--item", "theirs", "--text", "x"], b), err = Pipe()
            process.environment?["CLAUDE_CODE_SESSION_ID"] = session
            process.standardError = err
            try? process.run()
            let said = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            t.expect(process.terminationStatus == 1 && said.contains("canReceiveCommentsFromAgents of qa is off, and that is final"), said)
            t.expectEqual(store(b).state()["theirs"]?.thread.count, 0)
        },
        // theirs: server/src/__tests__/heartbeat-paused-assignee-new-task.test.ts › new task for a manually paused assignee › explains a stopped task in plain words when the assignee cannot run
        TestCase("T-C12 by the real binary: an item given to a role that is paused is given, and why it waits is said; to one that stands, nothing is added; a hold of its cap is said as that") { t in
            let b = Bench()
            defer { b.remove() }
            for id in ["i", "j", "k"] { item(b, id, nil) }
            try? TaskLedger(paths: b.paths).write(tasks: [TaskRecord(id: "t", spec: TaskSpec(id: "t", adapter: .claude, folder: b.folder, instructions: "x"), origin: .auto, team: .init(project: b.project, role: "qa"), status: .done, at: b.now)],
                                                  runs: [TaskRunRecord(task: "t", run: 1, unit: "u", phase: .finished, at: b.now, account: "a", session: "11111111-1111-4111-8111-111111111111")])
            func given(_ id: String) -> String { TeamDeskSuite.lampd(b, ["item", "give", "--item", id, "--to", "core-exec-team/qa"]).out }
            t.expect(!given("i").contains("can't work"))
            t.expectEqual(store(b).state()["i"]?.givenTo, "core-exec-team/qa")
            if let entry = store(b).state()["i"], case .wake(let key, _)? = desk(b).given(entry) { t.expect(key.hasPrefix("given:i:"), key) } else { t.fail("no wake") }
            _ = b.ask(.pause, "qa")
            let said = given("j")
            t.expect(said.contains("can't work on it now (paused: you). It is still given to") && said.contains("it starts once when you resume it"), said)
            t.expectEqual(store(b).state()["j"]?.givenTo, "core-exec-team/qa")
            _ = b.ask(.resume, "qa")
            if let entry = store(b).state()["j"], case .wake? = desk(b).given(entry) {} else { t.fail("it goes on") }
            _ = try? Store.open(b.paths).write { try RoleGate.budget(true, project: b.project, role: "qa", in: $0) }
            t.expect(given("k").contains("paused: its budget"))
            t.expectNil(desk(b).given(store(b).state()["i"]!).flatMap { if case .wake = $0 { return $0 } else { return nil } }, "held, it is no wake")
            _ = try? Store.open(b.paths).write { try RoleGate.budget(false, project: b.project, role: "qa", in: $0) }
            try? RegistroSwitches(paths: b.paths).setStopped(project: b.project, true)
            if case .waits(let words, let tells)? = desk(b).given(store(b).state()["i"]!) { t.expect(!tells && words.contains("it starts once when you resume it"), words) } else { t.fail("the project's stop is the person's") }
            try? RegistroSwitches(paths: b.paths).setStopped(project: b.project, false)
            item(b, "l", nil)
            t.expectNil(desk(b).given(store(b).state()["l"]!))
            _ = try? TeamCommand.updateTeams(b.paths) { $0.projects["elsewhere"] = $0.projects[b.project] }
            try? store(b).append(RegistroEvent(at: b.now, .given(item: "l", to: "elsewhere/qa")))
            t.expectNil(desk(b).given(store(b).state()["l"]!), "another project's role")
        },
        // theirs: ui/src/lib/assignees.ts#suggestedCommentAssigneeValue at dadbc495
        bench("T-C18 the page offers first the one it is suggested to, and not one that takes no work") { t, b in
            for role in ["ceo", "cto", "qa"] {
                try TaskLedger(paths: b.paths).write(tasks: [TaskRecord(id: "t-\(role)", spec: TaskSpec(id: "t-\(role)", adapter: .claude, folder: b.folder, instructions: "x"), origin: .auto,
                                                                       team: .init(project: b.project, role: role), status: .done, at: b.now)],
                                                     runs: [TaskRunRecord(task: "t-\(role)", run: 1, unit: "u", phase: .finished, at: b.now, account: "a", session: "s-\(role)")])
            }
            func offered(_ entry: String? = nil) -> [String] {
                let state = store(b).state()
                let targets = ItemReach(paths: b.paths, state: state).targets(project: b.project)
                return (entry.flatMap { state[$0] }.map { GiveSuggestion.first(targets, for: $0) } ?? targets).map(\.name)
            }
            t.expectEqual(offered(), ["ceo", "cto", "qa"])
            item(b, "q", "qa")
            t.expectEqual(offered("q"), ["qa", "ceo", "cto"])
            try store(b).append(RegistroEvent(at: b.now, .given(item: "q", to: "core-exec-team/qa")))
            t.expectEqual(offered("q"), ["ceo", "cto", "qa"], "who has it is not suggested")
            _ = b.ask(.terminate, "cto")
            t.expectEqual(offered("q"), ["ceo"], "cto is over, and qa answers to it")
            _ = b.ask(.pause, "ceo")
            t.expectEqual(offered("q"), ["ceo"], "paused, the person may")
        },
    ]
}
