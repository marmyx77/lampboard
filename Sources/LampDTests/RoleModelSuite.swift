import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// A role's model (E-N6): said by the person from the Hub, kept by lampd, read by every run.
enum RoleModelSuite {

    static let suite = TestSuite("lampd: a role's model (E-N6)", [
        CrewSuite.with("chosen on the role's page, kept, and offered from the agent's list, newest of each family first") { t, c in
            let before = CrewSuite.page(c, "cto")?.model
            t.expectNil(before?.model, "nothing said: the agent's default")
            t.expectEqual(RoleModel.choices(agent: "claude"), ClaudeModels.sorted(ClaudeModels.known))
            t.expectEqual(RoleModel.choices(agent: "claude").first, "claude-fable-5-2")
            t.expectEqual(RoleModel.choices(agent: "codex"), CodexModels.known)
            t.expectEqual(RoleModel.choices(agent: "command"), [], "an agent with no list has no picker")
            t.expectEqual(CrewSuite.ask(c, .init(.model, project: "shop", role: "cto", text: "claude-haiku-4-5"))?.ok, true)
            t.expectEqual(CrewSuite.page(c, "cto")?.model?.model, "claude-haiku-4-5")
            t.expectEqual(RoleModels.said(paths: c.paths, project: "shop", role: "cto"), "claude-haiku-4-5")
            t.expectEqual(CrewSuite.ask(c, .init(.model, project: "shop", role: "cto", text: "default"))?.ok, true)
            t.expectNil(CrewSuite.page(c, "cto")?.model?.model, "default says nothing again")
            t.expect(CrewSuite.ask(c, .init(.model, project: "shop", role: "cto", text: "--dangerously-skip-permissions"), within: 3)?.ok != true, "no option passes for a name")
            t.expectNil(RoleModels.said(paths: c.paths, project: "shop", role: "cto"))
            t.expectEqual(RoleModels.run(paths: c.paths, project: "shop", role: "cto", model: "claude-haiku-4-5", json: false, caller: .agent("a run")).code, 2)
            t.expectNil(RoleModels.said(paths: c.paths, project: "shop", role: "cto"))
        },
        TestCase("the person's model is the run's, over its team's; another role's is its own") { t in
            let p = RunHealSuite.home()
            var ex = RunHealSuite.executor(p)
            ex.circuit()
            try? Store.open(p).write { try $0.save(RoleSwitches(id: "shop/qa", name: RoleModels.name, value: "claude-haiku-4-5", by: "person", at: $0.at)) }
            _ = RunGrantedSuite.role(p, ex, id: "m1") { $0.model = "claude-sonnet-4-6" }
            let words = RunGrantedSuite.argv(p)
            t.expectEqual(words.firstIndex(of: "--model").map { words[$0 + 1] }, "claude-haiku-4-5")
            _ = RunGrantedSuite.role(p, ex, id: "m2", role: "builder") { $0.model = "claude-sonnet-4-6" }
            let other = RunGrantedSuite.argv(p)
            t.expectEqual(other.firstIndex(of: "--model").map { other[$0 + 1] }, "claude-sonnet-4-6")
        },
    ])
}
