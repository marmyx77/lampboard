import Foundation
@testable import LampBoardCore
import TestKit

/// The MacBook retest of 3.0.96, 5 December 2026 (items 81, 85 / row 69): what a role started from
/// its item is called, and the notes that outlived what they said.
enum Retest96Suite {

    static let id = "d1e2f3a4-2222-4aaa-8bbb-000000000008"

    static func role(_ slug: String, life: String?) -> TeamLive.Role {
        var role = TeamLive.Role(slug: slug, name: slug, agent: "claude", how: "per task")
        role.life = life
        return role
    }

    static let suite = TestSuite("The retest of 3.0.96: names and notes", [

        TestCase("Row 69: a role's conversation taken up from its item is named after the role, for Claude Code too") { t in
            t.expectEqual(NewSession.claudeLine(.resume(sessionId: id, name: "front-desk")),
                          "claude --resume \(id) --name front-desk --permission-mode auto")
            // Its mode and its account keep the name.
            t.expectEqual(NewSession.claudeLine(NewSession.Start.resume(sessionId: id, name: "front-desk").with(.bypass)),
                          "claude --resume \(id) --name front-desk --dangerously-skip-permissions")
            t.expectEqual(NewSession.Start.resume(sessionId: id, name: "front-desk").with(account: nil),
                          .resume(sessionId: id, name: "front-desk"))
            // A conversation of the person's keeps the name Claude Code gave it.
            t.expectEqual(NewSession.claudeLine(.resume(sessionId: id)), "claude --resume \(id) --permission-mode auto")
            // A name a shell would read as more than a name is left out, never quoted in.
            for bad in ["-p", "front desk", "a;rm -rf ~", "it's", "$(x)", "", ".hidden", String(repeating: "a", count: 81)] {
                t.expectNil(NewSession.sessionName(bad), bad)
                t.expectEqual(NewSession.claudeLine(.resume(sessionId: id, name: bad)), "claude --resume \(id) --permission-mode auto", bad)
            }
            t.expectEqual(NewSession.sessionName("content-lead_2.b"), "content-lead_2.b")
        },

        TestCase("Item 81: «Starting front-desk…» holds while the start waits on its trust question, and goes once it runs") { t in
            var route = ItemRoute(.rest, name: "front-desk", session: id, folder: "/work/prova96")
            route.asksTrust = true
            t.expect(!route.started, "at rest")
            route.heldIn = "front-desk"
            route.running = true
            t.expect(!route.started, "held on the question, though a process runs")
            route.heldIn = nil
            t.expect(route.started, "the question answered, it runs")
            t.expect(ItemRoute(.live, name: "front-desk", session: id).started, "it answers")
            t.expect(!ItemRoute(.none, name: "front-desk", why: "nobody").started)
        },

        TestCase("Item 81: «The new roles are paused» stays while one is paused, and goes when the last is resumed") { t in
            t.expect(ChatOpened.anyPaused(nil), "a team not heard of yet keeps it")
            var team = TeamLive(project: "prova96", folder: "/work/prova96", name: "prova96", mode: .org, director: "front-desk",
                                account: "default", roles: [role("front-desk", life: RoleState.paused.rawValue), role("writer", life: RoleState.paused.rawValue)], at: Date(timeIntervalSince1970: 0))
            t.expect(ChatOpened.anyPaused(team))
            team.roles[0] = role("front-desk", life: RoleState.ready.rawValue)
            t.expect(ChatOpened.anyPaused(team), "writer still paused")
            team.roles[1] = role("writer", life: RoleState.pausing.rawValue)
            t.expect(ChatOpened.anyPaused(team), "pausing is paused yet")
            team.roles[1] = role("writer", life: nil)
            t.expect(!ChatOpened.anyPaused(team), "all resumed: the note says nothing true any more")
        },
    ])
}
