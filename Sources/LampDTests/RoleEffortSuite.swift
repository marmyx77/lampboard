import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// A role's effort and the adapter its page says (T-L29): Paperclip's agent `effort`, kept per
/// role over the team's, and the role page telling the adapter its runs really start on.
enum RoleEffortSuite {
    static let suite = TestSuite("lampd: a role's effort, and the adapter its page says", [
        // theirs: packages/adapters/claude-local/src/index.ts › effort (string, optional) passed via --effort
        TestCase("T-L29 a role's effort: the person's word over the team's; default gives the team's back; an agent's word, or one the model has not, changes nothing") { t in
            let p = AcpChoiceSuite.shop()
            t.expectEqual(RoleEffortKept.selection(paths: p, project: "shop", role: "qa"), RoleEffort(effort: nil))
            let agent = RoleEffortKept.run(paths: p, project: "shop", role: "qa", effort: "high", caller: .agent("a run"))
            t.expectEqual(agent.code, 2, agent.text)
            t.expectEqual(RoleEffortKept.run(paths: p, project: "shop", role: "qa", effort: "huge", caller: .person).code, 2, "not an effort of its model")
            t.expectEqual(RoleEffortKept.run(paths: p, project: "shop", role: "nobody", effort: "high", caller: .person).code, 2)
            t.expectNil(RoleEffortKept.said(paths: p, project: "shop", role: "qa"))
            let set = RoleEffortKept.run(paths: p, project: "shop", role: "qa", effort: "high", caller: .person)
            t.expectEqual(set.code, 0, set.text)
            t.expectEqual(set.text, "shop/qa thinks with effort high")
            t.expectEqual(RoleEffortKept.selection(paths: p, project: "shop", role: "qa"), RoleEffort(effort: "high"))
            let spec = TaskSpec(id: "x", adapter: .claude, folder: "/w", instructions: "x", effort: "low")
            t.expectEqual(RoleEffortKept.placed(spec, paths: p, team: ("shop", "qa")).effort, "high", "the role's over the team's")
            t.expectEqual(RoleEffortKept.placed(spec, paths: p, team: ("shop", "ceo")).effort, "low", "another role has the team's")
            let command = TaskSpec(id: "y", adapter: .command, folder: "/w", instructions: "x")
            t.expectNil(RoleEffortKept.placed(command, paths: p, team: ("shop", "qa")).effort, "an adapter that takes none is given none")
            t.expectEqual(RoleEffortKept.run(paths: p, project: "shop", role: "qa", effort: "default", caller: .person).code, 0)
            t.expectEqual(RoleEffortKept.placed(spec, paths: p, team: ("shop", "qa")).effort, "low", "the team's again")
            // The Mac's ask: the same desk, the person's.
            let desk = CrewDesk(paths: p, environment: ["HOME": p.home], caller: .person)
            t.expectEqual(desk.answer(CrewAsk(.effort, project: "shop", role: "qa", text: "medium")).ok, true)
            t.expectEqual(RoleEffortKept.said(paths: p, project: "shop", role: "qa"), "medium")
            t.expectEqual(CrewAsk(.effort, project: "shop", role: "qa", text: "Max!").problem, "an effort is a word, or default")
        },
        TestCase("T-L29 a role's page says the adapter its runs start on: the team's, else none and its file says") { t in
            WorkF.with(t) { p in
                CheckoutSuite.team(p)
                let page = CrewRead(paths: p, now: WorkWakesSuite.t0 + 10).page("shop", "qa")
                t.expectEqual(page?.adapter, "command", "the team runs it through the command adapter")
                t.expectEqual(page?.effort, RoleEffort(effort: nil))
                var config = TeamsConfig.load(p.teamsFile)
                config.projects["shop"]?.adapter = .claude
                try? config.encoded().write(to: URL(fileURLWithPath: p.teamsFile))
                t.expectEqual(CrewRead(paths: p, now: WorkWakesSuite.t0 + 10).page("shop", "qa")?.adapter, "claude")
                config.projects["shop"]?.adapter = nil
                try? config.encoded().write(to: URL(fileURLWithPath: p.teamsFile))
                t.expectNil(CrewRead(paths: p, now: WorkWakesSuite.t0 + 10).page("shop", "qa")?.adapter, "none named: the file's agent, which the Mac reads")
            }
        },
        RoleWorkGivenSuite.bench("T-L29 the team's roles name the adapter teams.json starts them on, not the file's agent; none named, the file's") { t, b in
            func agents() -> [String] { TeamCommand.live(paths: b.paths, now: b.now).first { $0.project == b.project }?.roles.map(\.agent) ?? [] }
            let filed = agents()
            t.expect(!filed.isEmpty && !filed.contains("command"), "none named: the file's agent: \(filed)")
            var config = TeamsConfig.load(b.paths.teamsFile)
            config.projects[b.project]?.adapter = .command
            try config.encoded().write(to: URL(fileURLWithPath: b.paths.teamsFile))
            t.expectEqual(agents(), filed.map { _ in "command" }, "the team runs them through the command adapter")
        },
    ])
}
