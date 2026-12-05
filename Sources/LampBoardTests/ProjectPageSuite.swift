@testable import LampBoardCore
import Foundation
import TestKit

/// The project page at the Hub's centre (the mock's `projView`): the line under
/// the name, the chart with the director on top, the headings, the director's
/// conversation first, the rules read from CLAUDE.md.
enum ProjectPageSuite {

    static func team(mode: RegistroRouting.Mode = .org) -> TeamLive {
        TeamLive(project: "shop", folder: "/tmp/h/Development/shop", name: "Shop", mode: mode, director: "director",
                 account: "studio", budget: 3_000_000, roles: [
                    .init(slug: "director", name: "Director", agent: "claude", how: "wakes by task · per task, then ends",
                          weekTokens: 1_500_000, state: .working, doing: "Weekly plan"),
                    .init(slug: "builder", name: "Builder", reportsTo: "director", agent: "claude",
                          how: "wakes by task · kept in tmux", state: .needsYou, doing: "Which staging host?"),
                    .init(slug: "tester", name: "Tester", reportsTo: "builder", agent: "opencode",
                          how: "every 2 hours · per task, then ends", weekTokens: 600_000, state: .resting),
                 ], at: Date(timeIntervalSince1970: 0), directorSession: "d-1")
    }

    static let suite = TestSuite("Project page", [

        TestCase("Item 110: a role lampd calls resting shows what its own session does; at rest or none, resting") { t in
            var chief = TeamLive.Role(slug: "chief", name: "Chief of staff", agent: "claude", how: "")
            chief.session = "s1"
            t.expectEqual(ProjectPage.state(ProjectPage.live(chief, session: .working)), "working", "3.0.101: «resting» while chief worked")
            t.expectEqual(ProjectPage.live(chief, session: .awaiting).state, .needsYou)
            t.expectEqual(ProjectPage.state(ProjectPage.live(chief, session: .idle)), "resting")
            t.expectEqual(ProjectPage.state(ProjectPage.live(chief, session: nil)), "resting")
            let busy = TeamLive.Role(slug: "qa", name: "QA", agent: "claude", how: "", state: .needsYou, doing: "Which host?")
            t.expectEqual(ProjectPage.live(busy, session: .working), busy, "what lampd says of a role at work stays")
        },


        TestCase("The line under the name: machine, mode, account, the folder under home as ~") { t in
            t.expectEqual(ProjectPage.meta(host: nil, team: team(), account: nil, folder: "/tmp/h/Development/shop", home: "/tmp/h"),
                          ["This Mac", "Org chart", "account studio", "~/Development/shop"])
            t.expectEqual(ProjectPage.meta(host: "node", team: nil, account: nil, folder: "/srv/blog", home: "/tmp/h"),
                          ["node", "No team", "account default", "/srv/blog"])
            t.expectEqual(ProjectPage.meta(host: nil, team: team(mode: .flat), account: "x", folder: "/tmp/hb/s", home: "/tmp/h")[1], "Flat")
            t.expectEqual(ProjectPage.tilde("/tmp/hb/s", home: "/tmp/h"), "/tmp/hb/s", "a sibling folder is not under home")
        },

        TestCase("J2: the header and the Rules row say one account, lampd's for the project, after the picker moved it") { t in
            var moved = team()
            moved.account = "work"
            // CLAUDE.md still says the account it was made with.
            let charter = ProjectPage.Charter(account: "default")
            let header = ProjectPage.meta(host: "node", team: moved, account: charter.account, folder: "/srv/shop", home: nil)[2]
            let rules = ProjectPage.rules(team: moved, charter: charter, place: .lampd)[0].value
            t.expectEqual(header, "account work")
            t.expect(rules.hasPrefix("work · "), rules)
            t.expectEqual(ProjectPage.account(team: moved, charter: charter), "work")
            // A team that says none: CLAUDE.md's, then the default, the same in both.
            var none = team()
            none.account = ""
            t.expectEqual(ProjectPage.meta(host: "node", team: none, account: "studio", folder: "/srv/shop", home: nil)[2], "account studio")
            t.expect(ProjectPage.rules(team: none, charter: .init(account: "studio"), place: .lampd)[0].value.hasPrefix("studio · "))
            t.expectEqual(ProjectPage.account(team: none, charter: .init()), "default")
        },

        TestCase("The chart: the director on top as the manager, each role one level under its boss, what it spent") { t in
            let nodes = ProjectPage.nodes(team())
            t.expectEqual(nodes.map(\.level), [1, 2, 3])
            t.expectEqual(nodes.map(\.badge), ["manager · Claude Code", "Claude Code", "opencode"])
            t.expectEqual(nodes.map(\.stateText), ["working · Weekly plan", "needs you · Which staging host?", "resting"])
            t.expectEqual(nodes.map(\.how), ["lampd wakes it on a class change, if set to", "nothing starts it by itself yet · reports to Director",
                                             "nothing starts it by itself yet · reports to Builder"], "what starts it, never what its file asks for (D220)")
            t.expectEqual(ProjectPage.nodes(team(mode: .flat)).map(\.how).first, "nothing starts it by itself yet", "a flat team's first role too")
            t.expectEqual(ProjectPage.nodes(team(), place: .thisMac).first?.how, "no lampd holds this team: nothing wakes it", "read from a Mac's disk")
            t.expectEqual(nodes.map(\.cost), ["1.5 M tokens this week", nil, "600k tokens this week"])
            t.expectEqual(nodes.map(\.isDirector), [true, false, false])
            t.expectEqual(ProjectPage.nodes(team(mode: .flat)).map(\.level), [1, 1, 1], "a flat team has no levels")
            t.expectEqual(ProjectPage.nodes(team(mode: .flat)).first?.badge, "Claude Code", "and no manager")
        },

        TestCase("The headings: the team's, You, the items that wait") { t in
            t.expectEqual(ProjectPage.teamHeading(team()), "Team · org chart · live")
            t.expectEqual(ProjectPage.teamHeading(team(mode: .flat), place: .thisMac), "Team · flat · from its files")
            t.expectEqual(ProjectPage.teamHeading(nil), "Team · only your conversations · live")
            t.expectEqual(ProjectPage.you(needs: 2, team: false, conversations: 1), "1 conversation", "no team: how many conversations")
            t.expectEqual(ProjectPage.you(needs: 0, team: false, conversations: 3), "3 conversations")
            t.expectEqual(ProjectPage.state(.ready), "answer to read")
            t.expectEqual(ProjectPage.state(.waiting), "waiting on a job")
            t.expectEqual(ProjectPage.you(needs: 0), "nothing needs you here")
            t.expectEqual(ProjectPage.you(needs: 3), "3 need you in this project")
            t.expectEqual(ProjectPage.needsHeading(needs: 2, broken: 1), "2 need you · 1 broken")
            t.expectEqual(ProjectPage.needsHeading(needs: 1, broken: 0), "1 needs you")
            t.expectEqual(ProjectPage.needsHeading(needs: 0, broken: 0), "Nothing needs you here")
        },

        TestCase("The measure: the team's own figures, role by role; who is not measured is said; nothing measured is one line") { t in
            let end = Date(timeIntervalSince1970: 1_796_000_000)
            var live = team()
            live.at = end
            t.expectEqual(ProjectPage.measured(live).figures, ": nothing yet. No lampd counts this team's tokens.", "nobody measures it")
            live.measuredSince = end.addingTimeInterval(-7 * 86_400)
            t.expect(ProjectPage.measured(live).figures.hasPrefix(": nothing yet. lampd counts a role from"), ProjectPage.measured(live).figures)
            t.expectEqual(ProjectPage.measured(live).close, "", "one line, no claim after it")
            live.roles[0].measure = .init(tokens: 1_234_567, reRead: 960, input: 1000, calls: 4, runs: 2)
            live.roles[2].measure = .init(runs: 1, uncounted: 1)
            let m = ProjectPage.measured(live)
            t.expect(m.lead.hasPrefix("Why the Org chart mode has these rules. Measured on shop, "), m.lead)
            t.expectEqual(m.figures, " (lampd's own count): Director 1.2 M tokens, 960 read again from the cache (96.0% of the input), 250 of context a call, 4 calls, 2 runs; "
                          + "Tester 1 run that said no tokens; not measured: Builder.")
            t.expect(m.rest.hasSuffix("no saving is claimed."), m.rest)
            t.expect(!ProjectPage.measured(team(mode: .flat)).lead.contains("Org chart"), "a flat team has no manager's rules to explain")
            t.expectEqual(TeamChange.tokens(1_500_000_000), "1.5 bn")
            var ran = team()
            ran.roles[1].session = "b-1"
            t.expectEqual(ProjectPage.teamSessions(ran), ["d-1", "b-1"], "a role's own conversation is not one of the person's")
        },

        TestCase("The project's conversations: the director's first, the others as they came") { t in
            t.expectEqual(ProjectPage.conversations(["a", "b", "d-1", "c"], director: "d-1"), ["d-1", "a", "b", "c"])
            t.expectEqual(ProjectPage.conversations(["a", "b"], director: "d-1"), ["a", "b"], "a director not running changes nothing")
            t.expectEqual(ProjectPage.conversations(["a", "b"], director: nil), ["a", "b"])
        },

        TestCase("The rules: read from the CLAUDE.md New project writes, the team's account and budget first") { t in
            var p = NewProject(name: "Shop", parent: "/x", account: "studio", budget: 2_000_000)
            p.alone.production = true
            let md = p.claudeMD + "- Goal: 20 paying shops by March.\n"
            let charter = ProjectPage.charter(claudeMD: md)
            t.expectEqual(charter.goal, "20 paying shops by March")
            t.expectEqual(charter.decideAlone, "merge to main after green checks and the reviewer's pass · deploy previews · deploy to production (it can be rolled back)")
            t.expectEqual(charter.account, "studio")
            t.expectEqual(charter.budget, "2 M tokens a week")
            let rules = ProjectPage.rules(team: team(), charter: charter, place: .lampd)
            t.expectEqual(rules.map(\.label), ["Account", "Agents decide alone", "Always yours", "Weekly budget", "Its news comes"])
            t.expectEqual(rules[0].value, "studio · " + TeamStanding.account(.lampd))
            t.expect(rules[1].value.hasSuffix(" · a line of CLAUDE.md, an instruction: nothing enforces it"), rules[1].value)
            t.expect(rules[2].value.hasPrefix(NewProject.alwaysYours + " · an instruction"), rules[2].value)
            t.expectEqual(rules[3].value, "3 M tokens · not active yet: " + TeamStanding.Inactive.budget.reason(.lampd), "the team's budget, when it has one")
            t.expect(ProjectPage.rules(team: nil, charter: charter, place: .lampd)[3].value.hasPrefix("2 M tokens a week · not active yet: "), "and CLAUDE.md's")
            let empty = ProjectPage.rules(team: nil, charter: ProjectPage.charter(claudeMD: "# x\n"), place: .thisMac)
            t.expectEqual(empty.map(\.value)[0...1], ["default · " + TeamStanding.ThisMac.account.sentence,
                                                        "nothing written yet"])
            t.expectEqual(empty[4].value, "on Today, from its conversations · nothing of it comes to the Inbox: this Mac keeps no Registro")
            t.expect(empty[2].value.hasSuffix(" · an instruction: nothing on this Mac enforces it"), empty[2].value)
            t.expectEqual(rules[4].value, "in the Inbox and on Today, where its machine runs lampd")
            let mine = ProjectPage.rules(team: team(), charter: charter, place: .thisMac)
            t.expect(!mine.map(\.value).joined().contains("lampd"), "a project of this Mac is promised nothing a lampd does: \(mine)")
            t.expectEqual(empty[3].value, "not set")
            t.expectEqual(ProjectPage.charter(claudeMD: "# x\n").goal, nil, "no goal: the page says the line to write")
        },
    ])
}
