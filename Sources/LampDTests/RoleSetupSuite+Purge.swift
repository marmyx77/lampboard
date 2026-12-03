import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// A role off the books, and the whole life by the real binary.
extension RoleSetupSuite {

    // MARK: off the books

    static func out(_ b: Bench, _ role: String = "growth") {
        b.later(60)
        var draft = TeamDraft(H.team(b)!)
        draft.roles.removeAll { $0.slug == role }
        _ = TeamCommand.apply(paths: b.paths, folder: b.folder, change: .init(files: draft.files(slug: b.project), remove: [role]), now: b.now)
    }
    static func purged(_ b: Bench, _ role: String = "growth", _ caller: Caller = .person) -> TeamCommand.Output { RolePurge.run(paths: b.paths, project: b.project, role: role, caller: caller) }
    static func counts(_ b: Bench) throws -> [String: Int] {
        try Store.open(b.paths).read { tx in
            try Dictionary(uniqueKeysWithValues: ["roles", "roleWork", "roleProofs", "roleMays", "roleSwitches", "roleStops", "roleHires"].map { ($0, try tx.query("SELECT count(*) AS n FROM \($0)").first?["n"]?.int ?? -1) })
        }
    }
    static func cost(_ b: Bench, project: String?, role: String?, run: String?, id: String) throws {
        try Store.open(b.paths).write { tx in
            try tx.query("PRAGMA foreign_keys")
            try tx.query("INSERT INTO costEvents (id, idempotencyKey, receiptHash, run, project, role, account, provider, biller, billing, state, model, input, cacheWrite, cacheRead, output, source, occurredAt, createdAt) VALUES (?, ?, 'h', ?, ?, ?, 'a', 'p', 'b', 'unknown', 'unpriced', 'm', 1, 0, 0, 0, 's', '2026-11-29T00:00:00.000Z', '2026-11-29T00:00:00.000Z')",
                         [.text(id), .text(id), run.map { .text($0) } ?? .null, project.map { .text($0) } ?? .null, role.map { .text($0) } ?? .null])
        }
    }

    static let purge: [TestCase] = [
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › deletes terminated and rejected agents only in the requested company
        // theirs: server/src/services/agent-cost-history-deletion.test.ts › agent purge with retained cost history › still purges an agent whose runs have no cost history
        bench("lifecycle.test.ts :618, agent-cost-history-deletion.test.ts :56 (T-L19) a role that ended and left the team is taken off the books, all of it and of nobody else; before that, or by an agent, it is not") { t, b in
            H.press(b, H.propose(b))
            H.press(b, H.propose(b, other("Design")))
            _ = RoleSwitches.may(paths: b.paths, project: b.project, role: "growth", patch: .init(deny: ["canEditOtherTasks"], propose: true), json: false, caller: .person)
            _ = RoleSwitches.may(paths: b.paths, project: b.project, role: "design", patch: .init(deny: ["canEditOtherTasks"], propose: true), json: false, caller: .person)
            b.start("growth"); _ = b.ask(.pause, "growth"); _ = b.ask(.resume, "growth")
            t.expect(purged(b).text.contains("still in core-exec-team's team"))
            _ = b.ask(.terminate, "growth")
            t.expect(purged(b).text.contains("still in core-exec-team's team"), "ended, its folder is there")
            let aside = b.probe.root + "/growth-aside"
            try FileManager.default.moveItem(atPath: b.folder + "/agents/growth", toPath: aside)
            t.expect(purged(b).text.contains("still in core-exec-team's team"), "its name is in teams.json")
            try FileManager.default.moveItem(atPath: aside, toPath: b.folder + "/agents/growth")
            let named = TeamsConfig.load(b.paths.teamsFile).projects[b.project]
            _ = try TeamCommand.updateTeams(b.paths) { $0.projects[b.project]?.roles?.removeAll { $0 == "growth" } }
            t.expect(purged(b).text.contains("still in core-exec-team's team"), "its files are in the folder")
            _ = try TeamCommand.updateTeams(b.paths) { $0.projects[b.project] = named }
            out(b)
            t.expectEqual(purged(b, "growth", .agent("x")).code, 2)
            let before = try counts(b)
            let said = purged(b)
            t.expectEqual(said.code, 0, said.text)
            let after = try counts(b)
            t.expectEqual(after["roles"], before["roles"]! - 1); t.expectEqual(after["roleWork"], before["roleWork"]! - 1); t.expectEqual(after["roleMays"], 1); t.expectEqual(after["roleSwitches"], 1)
            t.expectEqual(after["roleStops"], 0); t.expectEqual(after["roleHires"], 1)
            t.expect(try Store.open(b.paths).read { try $0.query("SELECT count(*) AS n FROM roleProofs WHERE id LIKE '%growth'").first?["n"]?.int } == 0)
            t.expectEqual(b.role("design")?.state, .ready)
            t.expectEqual(purged(b).code, 2, "there is nothing to remove")
            t.expect((try? FileManager.default.contentsOfDirectory(atPath: b.paths.stateDirectory + "/removed-roles"))?.contains { $0.contains("growth") } == true, "its folder is kept aside")
            t.expectEqual(RoleHireSuite.desk(b).answer(project: b.project, role: "growth", yes: true, caller: .person).code, 2)
        },
        bench("T-L19 only one that is over: every other state refuses, and nothing of it is taken") { t, b in
            for state in RoleState.allCases {
                let role = "s-" + state.rawValue.replacingOccurrences(of: "_", with: "-")
                try b.store.update("core-exec-team/\(role)") { _ in RoleStanding(id: "core-exec-team/\(role)", state: state, operation: RoleOperation(id: "o"), updatedAt: b.now) }
                let ok = [RoleState.terminated, .rejected].contains(state)
                t.expectEqual(purged(b, role).code, ok ? 0 : 2, state.rawValue)
                t.expectEqual(try b.store.standing("core-exec-team/\(role)") == nil, ok, state.rawValue)
            }
        },
        // theirs: server/src/services/agent-cost-history-deletion.test.ts › agent purge with retained cost history › refuses before cleanup when a cost event references one of the agent's runs
        // theirs: server/src/services/agent-cost-history-deletion.test.ts › agent purge with retained cost history › refuses when a cost event is attributed to the agent
        // theirs: server/src/services/agent-cost-history-deletion.test.ts › agent purge with retained cost history › refuses when a finance event references one of the agent's runs
        bench("agent-cost-history-deletion.test.ts :35, :42, :48 (T-L19) one that spent stays, ended: by an event of its own, by a run's of its, by a receipt not settled; another's events keep it not") { t, b in
            for (n, what) in ["own", "run", "receipt", "reservation"].enumerated() {
                let role = "r\(n)", id = "core-exec-team/\(role)"
                try b.store.update(id) { _ in RoleStanding(id: id, state: .terminated, operation: RoleOperation(id: "o"), updatedAt: b.now) }
                let record = TaskRecord(id: "t\(n)", spec: TaskSpec(id: "t\(n)", adapter: .claude, folder: b.folder, instructions: "x"), origin: .auto, team: .init(project: b.project, role: role), status: .done, at: b.now)
                try TaskLedger(paths: b.paths).write(tasks: [record], runs: [TaskRunRecord(task: "t\(n)", run: 1, unit: "u", phase: .finished, at: b.now, account: "a")])
                switch what {
                case "own": try cost(b, project: b.project, role: role, run: nil, id: "c\(n)")
                case "run": try cost(b, project: nil, role: nil, run: "t\(n)#1", id: "c\(n)")
                default:
                    let table = what == "receipt" ? "costReceipts" : "budgetReservations"
                    try Store.open(b.paths).write { tx in
                        let columns = try tx.columns(table)
                        let values = columns.map { c -> String in c == "run" ? "'t\(n)#1'" : c.hasSuffix("At") || c == "at" ? "'2026-11-29T00:00:00.000Z'" : ["amount", "seq", "input", "cacheWrite", "cacheRead", "output", "whole", "microUsd", "debt", "partial", "complete", "rank"].contains(c) ? "1" : "'x\(n)'" }
                        try tx.query("INSERT INTO \(table) (\(columns.joined(separator: ", "))) VALUES (\(values.joined(separator: ", ")))")
                    }
                }
                let said = purged(b, role)
                t.expectEqual(said.code, 2, what); t.expect(said.text.contains("what it spent"), said.text)
                t.expectEqual(try b.store.standing(id)?.state, .terminated, what)
            }
            try b.store.update("core-exec-team/free") { _ in RoleStanding(id: "core-exec-team/free", state: .rejected, operation: RoleOperation(id: "o"), updatedAt: b.now) }
            try cost(b, project: "elsewhere", role: "free", run: nil, id: "c9")
            t.expectEqual(purged(b, "free").code, 0)
        },
    ]

    // MARK: shown

    static let roster: [TestCase] = [
        bench("T-L28, T-L29 the team as it travels has each role's life, its badge, what may be done and the manager that does not work; a Mac's press on it is carried out") { t, b in
            func role(_ slug: String) -> TeamLive.Role? { TeamCommand.live(paths: b.paths, now: b.now).first { $0.project == b.project }?.roles.first { $0.slug == slug } }
            t.expectEqual(role("qa")?.life, "ready"); t.expectNil(role("qa")?.badge); t.expectNil(role("qa")?.warning)
            t.expectEqual(role("qa")?.actions?.map(\.action), [.open, .run, .pause, .duplicate, .change, .terminate])
            setenv("LAMPD_SYSTEMCTL", b.probe.bin + "/systemctl", 1)
            defer { unsetenv("LAMPD_SYSTEMCTL") }
            func act(_ verb: TeamAction.Verb, _ role: String? = "cto") -> TeamCommand.Output { TeamCommand.act(paths: b.paths, TeamAction(verb: verb, project: b.project, role: role), now: b.now) }
            t.expectEqual(act(.rolePause).code, 0)
            t.expectEqual(b.role("cto")?.state, .paused)
            t.expectEqual(role("cto")?.life, "paused")
            t.expectEqual(role("cto")?.badge?.label, "Paused: you")
            t.expect(role("cto")?.actions?.contains(.init(.resume)) == true)
            t.expect(role("qa")?.warning?.contains("which is paused") == true)
            t.expectEqual(b.role("ceo")?.state, .ready, "that role alone")
            t.expectEqual(act(.roleRetry).code, 2, "there is nothing to try again")
            t.expectEqual(act(.roleResume).code, 0)
            t.expectEqual(b.role("cto")?.state, .ready)
            t.expectEqual(act(.roleEnd, "qa").code, 0)
            t.expectEqual(b.role("qa")?.state, .terminated)
            t.expectEqual(role("qa")?.actions, [.init(.purge, confirms: true)])
            t.expectEqual(act(.rolePause, nil).code, 2)
            t.expectEqual(act(.rolePause, "nobody").code, 2)
            try RegistroSwitches(paths: b.paths).setStopped(project: b.project, true)
            t.expectEqual(role("ceo")?.badge?.label, "Paused: the project's stop")
            t.expectEqual(role("ceo")?.actions?.first { $0.action == .run }?.why, "Paused: the project's stop")
            let wire = try JSONEncoder().encode(TeamsWire(TeamCommand.live(paths: b.paths, now: b.now)))
            t.expectEqual(try JSONDecoder().decode(TeamsWire.self, from: wire).teams.first?.roles.first?.life, "ready")
            t.expectNil(TeamAction(verb: .rolePause, project: "p", role: "r").problem)
            t.expectNotNil(TeamAction(verb: .stop, project: "p", role: "r").problem)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › retains the failed phase and the same operation for retry
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › permits a board retry and rejects an agent or a different company
        bench("lifecycle.test.ts :880, :1128 (T-L25) what failed is tried again at once by the person, the same operation, what it was parked for taken away; while somebody is at it, it is only asked to look again; by an agent, or of another project, nothing") { t, b in
            let id = "core-exec-team/qa"
            var op = RoleOperation(id: "op-1")
            op.hostComplete = false; op.attempts = 4; op.retryAt = b.now.addingTimeInterval(600); op.retryRequired = true; op.verificationFailures = 3
            var s = RoleStanding(id: id, state: .verifying, operation: op, updatedAt: b.now)
            s.error = "It failed."; s.requiredSteps = []
            try b.store.update(id) { _ in s }
            let kept = try b.store.standing(id)
            t.expectEqual(b.ask(.retry, "qa", .agent("x")).code, 2)
            t.expectEqual(RoleCommand.ask(.retry, project: "elsewhere", role: "qa", caller: .person, keeper: b.keeper).code, 2)
            t.expectEqual(try b.store.standing(id), kept)
            let asked = try b.keeper.command(.retry, project: b.project, role: "qa", caller: .person)
            t.expectEqual(asked.state, .verifying, "the phase that failed")
            t.expectEqual(asked.operation?.id, "op-1")
            t.expectEqual(asked.version, 1)
            t.expectNil(asked.error); t.expectNil(asked.operation?.retryAt)
            t.expectEqual(asked.operation?.retryRequired, false); t.expectEqual(asked.operation?.verificationFailures, 0)
            try b.store.update(id) { found in var f = found!; f.error = "e"; f.operation?.leaseOwner = "w"; f.operation?.leaseUntil = b.now.addingTimeInterval(60); f.operation?.retryRequired = true; return f }
            let live = try b.keeper.command(.retry, project: b.project, role: "qa", caller: .person)
            t.expectEqual(live.operation?.recheckRequested, true); t.expectEqual(live.error, "e"); t.expectEqual(live.operation?.leaseOwner, "w")
            try b.store.update(id) { found in var f = found!; f.operation?.leaseUntil = b.now.addingTimeInterval(-1); return f }
            t.expectEqual(b.ask(.retry, "qa").code, 0)
            t.expectEqual(b.role("qa")?.state, .ready)
        },
        // theirs: cli/src/__tests__/agent-lifecycle.test.ts › agent lifecycle commands › wraps agent lifecycle and state endpoints
        // theirs: cli/src/__tests__/agent-lifecycle.test.ts › agent lifecycle commands › wraps configuration, runtime, skills, and instructions endpoints
        // theirs: cli/src/__tests__/agent-lifecycle.test.ts › agent lifecycle commands › refuses to delete an instructions file without confirmation
        TestCase("agent-lifecycle.test.ts :40, :114, :174 (T-L31) the whole life by the real binary: shown, paused, resumed, its files, its history, its copy, ended only with --yes, taken off the books only with --yes") { t in
            let b = Bench()
            defer { b.remove() }
            b.probe.fake(stdout: [RoleProbeSuite.initLine, RoleProbeSuite.hello])
            func run(_ words: [String], _ input: String? = nil) -> (code: Int32, out: String, err: String) { TeamDeskSuite.lampd(b, ["role"] + words, input: input) }
            let p = ["--project", b.project, "--role", "qa"]
            func show() -> [String: Any] { ((try? JSONSerialization.jsonObject(with: Data(run(["show", "--json"] + p).out.utf8))) as? [String: Any]) ?? [:] }
            t.expectEqual(show()["state"] as? String, "ready")
            t.expectEqual((show()["chain"] as? [[String: Any]])?.compactMap { $0["slug"] as? String }, ["qa", "cto", "ceo"])
            t.expectEqual(show()["startable"] as? Bool, true)
            t.expectEqual((show()["settings"] as? [String: String])?["tokens"], "600000")
            t.expectEqual(run(["pause"] + p).code, 0)
            t.expectEqual(show()["holds"] as? [String], ["manual"])
            t.expectEqual(show()["why"] as? String, "Paused: you")
            t.expectEqual(show()["startable"] as? Bool, false, "what it says is what it answers")
            t.expectEqual(run(["resume"] + p).code, 0)
            t.expectEqual(show()["startable"] as? Bool, true)
            t.expect(show()["why"] == nil)
            t.expectEqual(run(["write"] + p + ["--path", "a.md"], "x").code, 0)
            t.expectEqual(run(["write"] + p + ["--path", "a.md"], "y").code, 3)
            let removal = run(["remove"] + p + ["--path", "a.md"])
            t.expect(removal.code == 2 && removal.err.contains("--yes"), removal.err)
            t.expect(FileManager.default.fileExists(atPath: b.folder + "/agents/qa/a.md"))
            t.expect(run(["show"] + p).out.contains("qa → cto → ceo → you"))
            let end = run(["terminate"] + p)
            t.expect(end.code == 2 && end.err.contains("--yes"), end.err)
            t.expectEqual(show()["state"] as? String, "ready")
            t.expectEqual(run(["terminate", "--yes"] + p).code, 0)
            t.expectEqual(show()["state"] as? String, "terminated")
            t.expectEqual((show()["badge"] as? [String: Any])?["label"] as? String, "Ended")
            t.expect(run(["purge"] + p).err.contains("--yes"))
            t.expect(run(["purge", "--yes"] + p).err.contains("still in"))
            t.expectEqual(run(["show", "--project", b.project, "--role", "nobody"]).code, 2)
            // theirs: cli/src/__tests__/agent-lifecycle.test.ts › agent lifecycle commands › reports a $status clear-error refusal without attempting another lifecycle action
            t.expectEqual(run(["retry", "--project", b.project, "--role", "cto"]).code, 2, "a role with nothing to try again is said, and nothing else is done of it")
        },
        TestCase("T-L26, T-L13 by the real binary: a role set up, tried, finished, and in the team") { t in
            let b = Bench()
            defer { b.remove() }
            b.probe.fake(stdout: [RoleProbeSuite.initLine, RoleProbeSuite.hello])
            func run(_ words: [String], _ input: String? = nil) -> (code: Int32, out: String, err: String) { TeamDeskSuite.lampd(b, ["role"] + words, input: input) }
            t.expectEqual(run(["draft", "new", "--project", b.project, "--name", "Growth", "--id", "d"]).code, 0)
            t.expect(run(["draft", "set", "--id", "d", "--json"], #"{"tokens":5,"reportsTo":"cto"}"#).out.contains(#""revision":2"#))
            let tried = run(["draft", "test", "--id", "d"])
            t.expect(tried.code == 0 || tried.code == 3, tried.out + tried.err)
            t.expect(tried.out.contains("a role not saved (claude)"), tried.out)
            t.expect(!FileManager.default.fileExists(atPath: b.folder + "/agents/growth"))
            let made = run(["draft", "finish", "--id", "d"])
            t.expect(made.out.contains("core-exec-team/growth") || made.err.contains("growth"), made.out + made.err)
            t.expect(FileManager.default.fileExists(atPath: b.folder + "/agents/growth/AGENTS.md"))
            t.expectEqual(run(["test", "--project", b.project, "--role", "qa", "--draft", "x"], #"{"agent":"codex"}"#).err.contains("takes only -"), true)
            t.expectEqual(run(["test", "--project", b.project, "--role", "qa", "--draft", "-"], #"{"agent":"nobody"}"#).code, 2)
        },
        // The live box on 28aaee1c: work given to a role, the role taken out, a week on, `lampd round`: «0 events».
        // A role that has ended is gone for its work, as one that never was; its words still mean what they meant.
        // Theirs: a card whose owner is no one goes to the pool, and up after its week (escalateStaleAudience).
        bench("A-A06: work given to qa, qa ended by the person: a week on, it goes up to the director, and is said why") { t, b in
            setenv("LAMPD_SYSTEMCTL", b.probe.bin + "/systemctl", 1)
            defer { unsetenv("LAMPD_SYSTEMCTL") }
            let then = b.now.addingTimeInterval(-8 * 86_400)
            TeamSuite.write(b.paths, ["new", "--kind", "question", "--project", b.project, "--role", "ceo", "--title", "Look at the index", "--id", "g3"], at: then)
            try RegistroStore(paths: b.paths).append([RegistroEvent(at: then, .given(item: "g3", to: "\(b.project)/qa"))])
            t.expectEqual(TeamCommand.act(paths: b.paths, TeamAction(verb: .roleEnd, project: b.project, role: "qa"), now: b.now).code, 0)
            t.expectEqual(b.role("qa")?.state, .terminated)
            _ = AttentionEscalation.round(paths: b.paths, now: b.now)
            let g3 = RegistroStore(paths: b.paths).state()["g3"]
            t.expectEqual(g3?.givenTo, "\(b.project)/ceo", "up to the director")
            t.expect(g3?.thread.contains { $0.message.text.contains("qa is not a role of \(b.project) any more") } == true, "\(g3?.thread.map(\.message.text) ?? [])")
        },
    ]
}
