import Foundation
import LampBoardCore
import TestKit

/// The team pages as the journeys found them (J3): the account a team added later runs on, what
/// starts its roles, and why a role does not run.
enum JourneyTeamSuite {

    static let suite = TestSuite("The team pages as the journeys found them", [

        TestCase("J3: a team added to a project made with an account runs on that account, not on default") { t in
            let charter = ProjectPage.charter(claudeMD: { var p = NewProject(name: "bakery", parent: "/srv"); p.account = "credit"; return p }().claudeMD)
            t.expectEqual(charter.account, "credit", "what «Start empty» wrote")
            t.expectEqual(TeamDraft.blank(name: "bakery").taking(charter).account, "credit")
            t.expectEqual(TeamDraft.chief(name: "bakery").taking(charter).account, "credit", "a ready-made team too")
            t.expectEqual(TeamDraft.blank(name: "bakery").taking(.init()).account, "default", "a project that says none: the machine's own")
            var chosen = TeamDraft.blank(name: "bakery")
            chosen.account = "studio"
            t.expectEqual(chosen.taking(charter).account, "studio", "one the person chose for the team stays")
        },

        TestCase("J3: the column says a role starts by itself where its machine says so") { t in
            var team = ProjectPageSuite.team(mode: .flat)
            team.startsByItself = true
            t.expectEqual(ProjectPage.nodes(team).map(\.how).first, TeamStanding.startsByItself)
            t.expectEqual(ProjectPage.how(team.roles[1], in: team, place: .lampd), TeamStanding.startsByItself + " · reports to Director")
            team.startsByItself = false
            t.expectEqual(ProjectPage.nodes(team).map(\.how).first, TeamStanding.notStarted, "off: nothing starts it")
            team.startsByItself = nil
            t.expectEqual(ProjectPage.nodes(team).map(\.how).first, TeamStanding.notStarted, "a machine that says nothing is not taken to start it")
        },

        TestCase("J3: a role says why it is held, in the person's words") { t in
            let cap = CrewCap(policy: BudgetPolicy(id: "p1", scope: .role("bakery", "chief"), metric: .tokens, window: .week, zone: "UTC", amount: 1_000_000), spent: 1_000_000, state: "hard_stop")
            t.expectEqual(CrewWords.held(CrewRole(slug: "chief", state: .paused, holds: [.budget], cap: cap)), ["Weekly cap reached"])
            t.expectEqual(CrewWords.held(CrewRole(slug: "chief", state: .paused, holds: [.stop])), ["STOP is on"])
            t.expectEqual(CrewWords.held(CrewRole(slug: "chief", state: .paused, holds: [.projectStop])), ["Project paused"])
            t.expectEqual(CrewWords.held(CrewRole(slug: "chief", state: .paused, holds: [.manual])), ["Paused by you"])
            t.expectEqual(CrewWords.held(CrewRole(slug: "chief", state: .paused)), ["Paused"], "paused, and nothing of its own says by whom")
            var quota = CrewRole(slug: "chief")
            quota.quota = "the 5-hour limit is reached"
            quota.quotaUntil = Date(timeIntervalSince1970: 7200)
            let said = CrewWords.held(quota, now: Date(timeIntervalSince1970: 0))
            t.expectEqual(said.count, 1)
            t.expect(said.first?.hasPrefix("Its account's quota is used up: the 5-hour limit is reached") == true, "\(said)")
            t.expectEqual(CrewWords.state(quota).text, CrewWords.held(quota).joined(separator: " + "), "and its line says it, never «resting»")
            t.expectEqual(CrewWords.held(CrewRole(slug: "chief")), [], "nothing holds a role at rest")
        },
    ])
}
