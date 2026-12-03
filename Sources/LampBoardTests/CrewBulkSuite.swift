import Foundation
import LampBoardCore
import TestKit

/// Several roles given one model, and the roster's filter (T-L29), as Paperclip's bulk
/// sheet and roster filters at dadbc495.
enum CrewBulkSuite {
    typealias M = CrewBulk.Member
    static let chosen = [M(slug: "dev", name: "dev", agent: .claude, model: "claude-sonnet-5"), M(slug: "qa", name: "qa", agent: .claude, model: nil),
                         M(slug: "helper", name: "helper", agent: .command, model: nil), M(slug: "review", name: "review", agent: .codex, model: "gpt-6-luna"),
                         M(slug: "writer", name: "writer", agent: .claude, model: "claude-opus-5")]

    static let suite = TestSuite("Several roles at once, and the roster's filter", [
        // theirs: ui/src/components/agents/AgentBulkRoster.tsx › openEditor(harness): the chosen of one harness
        TestCase("T-L29 the chosen roles by agent: each agent with models of its own, one without none") { t in
            let groups = CrewBulk.groups(chosen)
            t.expectEqual(groups.map(\.agent), [.claude, .codex])
            t.expectEqual(groups.first?.members.map(\.slug), ["dev", "qa", "writer"])
        },
        // theirs: ui/src/components/agents/AgentBulkSettingsSheet.tsx › SheetTitle, «Changes to apply», «already have these settings»
        TestCase("T-L29 the settings sheet: what changes from what to what, what has it already, who is left as it is") { t in
            let claude = chosen.filter { $0.agent == .claude }
            let plan = CrewBulk.plan(claude, chosen: chosen.count, model: "claude-opus-5")
            t.expectEqual(plan.title, "Change 3 Claude Code roles")
            t.expectEqual(plan.note, "2 other chosen roles won’t change.")
            t.expectEqual(plan.now, "3 different models")
            t.expectEqual(plan.changes, [CrewBulk.Change(slug: "dev", name: "dev", from: "claude-sonnet-5", to: "claude-opus-5"),
                                         CrewBulk.Change(slug: "qa", name: "qa", from: "Its default", to: "claude-opus-5")])
            t.expectEqual(plan.already, "1 already has it.")
            let back = CrewBulk.plan(Array(claude.prefix(2)), chosen: 2, model: "default")
            t.expectEqual(back.note, "Change their default model.")
            t.expectEqual(back.changes.map(\.slug), ["dev"])
            t.expectEqual(back.changes.first?.to, "Its default")
            t.expectNil(CrewBulk.plan([claude[1]], chosen: 1, model: "default").changes.first)
            t.expectEqual(CrewBulk.plan([claude[0]], chosen: 1, model: "claude-sonnet-5").now, "claude-sonnet-5")
        },
        // theirs: ui/src/components/agents/AgentRosterFilters.tsx › AgentRosterFilters (status, harness)
        // mock m4: the filter row only past twelve roles
        TestCase("T-L29 the roster's filter is there past twelve roles, as mock m4 has it, and keeps the roles of one agent") { t in
            t.expect(CrewChart.offersFilters(13), "thirteen roles: a filter")
            t.expect(!CrewChart.offersFilters(12), "twelve: none, as the mock")
            t.expect(!CrewChart.offersFilters(2))
            func node(_ slug: String, _ agent: String) -> CrewChart.Node {
                var node = CrewChart.Node(id: slug, slug: slug, kind: .role, level: 1, name: slug, badge: agent, lamp: .idle, text: "", tone: .plain, frame: .plain, how: "",
                                          cost: nil, heat: .plain, boss: nil, lost: nil, session: nil, isDirector: false, isRunning: false, isHeld: false, isBad: false)
                node.agent = agent
                return node
            }
            let nodes = [node("dev", "Claude Code"), node("helper", "Command"), node("qa", "Claude Code")]
            t.expectEqual(CrewChart.agents(nodes), ["Claude Code", "Command"])
            t.expectEqual(CrewChart.filtered(nodes, .all, agent: "Claude Code").map(\.slug), ["dev", "qa"])
            t.expectEqual(CrewChart.filtered(nodes, .all, agent: nil).count, 3)
        },
        // theirs: packages/adapters/claude-local/src/index.ts#claudeLocalReasoningEffortsForModel at dadbc495
        TestCase("T-L29 a role's Settings: Engine and Effort only for a role whose runs start on Claude Code; its model's efforts") { t in
            var page = CrewRolePage(project: "cafe", at: Date(timeIntervalSince1970: 0), role: CrewRole(slug: "qa"))
            t.expect(page.runsClaudeCode(agent: .claude), "a lampd before: as its file says")
            page.adapter = "command"
            t.expect(!page.runsClaudeCode(agent: .claude), "the team runs it through the command adapter")
            page.adapter = "claude"
            t.expect(page.runsClaudeCode(agent: .claude))
            t.expect(!page.runsClaudeCode(agent: .codex))
            t.expectEqual(RoleEfforts.choices(agent: "claude", model: "claude-opus-5"), ["low", "medium", "high", "xhigh", "max"])
            t.expectEqual(RoleEfforts.choices(agent: "claude", model: "claude-haiku-5"), [])
            t.expectEqual(RoleEfforts.choices(agent: "codex", model: "gpt-6-luna"), [], "its runs are given none")
        },
        TestCase("T-L29 a role run through another adapter is named as it: header, Settings, chart; none of its kind is offered a model") { t in
            t.expectEqual(CrewWords.agentLabel("claude", file: .claude, adapter: "command"), "Command", "the adapter wins over the file")
            t.expectEqual(CrewWords.agentLabel("claude", file: .claude, adapter: nil), "Claude Code")
            t.expectEqual(CrewWords.adapterLabel("claude"), "Claude Code")
            t.expectEqual(CrewWords.adapterLabel("process"), "Process")
            t.expectEqual(CrewWords.adapterLabel("http"), "HTTP")
            t.expectEqual(TeamLive.Role(slug: "qa", name: "qa", agent: "command", how: "").agentLabel, "Command")
            t.expectEqual(TeamLive.Role(slug: "qa", name: "qa", agent: "process", how: "").agentLabel, "Process")
            let members = ["dev", "qa"].map { CrewBulk.Member(slug: $0, name: $0, agent: .command, model: nil) }
            t.expect(CrewBulk.groups(members).isEmpty, "a command takes no model")
            t.expectEqual(CrewBulk.none(["Command"]), "None of these Command roles has models to choose from.", "the sheet names their agent")
            t.expectEqual(CrewBulk.none(["Command", "Process"]), "None of these Command and Process roles has models to choose from.")
        },
    ])
}
