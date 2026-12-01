import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// G9 (the rehearsal): a team's first registration asked by an agent is a proposal for the
/// person, as a new role is, with the real lampd.
enum TeamRegistrationSuite {

    typealias Bench = RoleKeeperSuite.Bench
    static func bench(_ name: String, _ body: @escaping (Assertions, Bench, TeamDesk) throws -> Void) -> TestCase { TeamDeskSuite.bench(name, body) }

    static let suite = TestSuite("lampd: a new team is proposed", [
        bench("G9: an agent's team apply of a team that is not registered is a proposal for the person, the real lampd: nothing registered until their yes; their yes registers it, Not now nothing; an agent may not answer it") { t, b, d in
            func copy(_ name: String) -> String {
                let folder = b.probe.root + "/" + name
                try? FileManager.default.copyItem(atPath: TeamSuite.fixtures + "/core-exec-team", toPath: folder)
                let team = folder + "/TEAM.md"
                try? ((try? String(contentsOfFile: team, encoding: .utf8)) ?? "").replacingOccurrences(of: "slug: core-exec-team", with: "slug: \(name)")
                    .write(toFile: team, atomically: true, encoding: .utf8)
                return folder
            }
            func teams() -> Set<String> { Set(TeamsConfig.load(b.paths.teamsFile).projects.keys) }
            func item(_ name: String) -> RegistroState.Entry? { RegistroStore(paths: b.paths).state().all.last { $0.item.source.via == TeamRegistration.via && $0.item.owner.project == name } }
            let fresh = copy("fresh-team")
            let asked = TeamDeskSuite.lampd(b, ["team", "apply", "--folder", fresh], agent: true)
            t.expectEqual(asked.code, 3, asked.out + asked.err)
            t.expect(asked.out.contains("proposed to the person"), asked.out)
            t.expect(!teams().contains("fresh-team"), "nothing registered")
            guard let proposal = item("fresh-team") else { return t.fail("no proposal") }
            t.expectEqual(proposal.item.title, "Register the team fresh-team?")
            t.expectEqual(proposal.item.options.map(\.id), ["register", "not_now"])
            t.expect(proposal.item.detail?.contains("an Org chart under ceo") == true, proposal.item.detail ?? "")
            t.expectEqual(TeamDeskSuite.lampd(b, ["team", "apply", "--folder", fresh], agent: true).code, 3, "asked again: the same one")
            t.expectEqual(RegistroStore(paths: b.paths).state().all.filter { $0.item.source.via == TeamRegistration.via }.count, 1)
            let mine = TeamDeskSuite.lampd(b, ["item", "answer", "--item", proposal.item.id, "--option", "register", "--device", "mac"], agent: true)
            t.expect(mine.code != 0, mine.out + mine.err)
            t.expect(!teams().contains("fresh-team"))
            let yes = TeamDeskSuite.lampd(b, ["item", "answer", "--item", proposal.item.id, "--option", "register", "--device", "mac"])
            t.expectEqual(yes.code, 0, yes.out + yes.err)
            t.expect(teams().contains("fresh-team"), "registered by the person's yes")
            t.expectEqual(item("fresh-team")?.result, "Registered")
            // Not now: nothing.
            let other = copy("other-team")
            _ = TeamDeskSuite.lampd(b, ["team", "apply", "--folder", other], agent: true)
            guard let second = item("other-team") else { return t.fail("no second proposal") }
            _ = TeamDeskSuite.lampd(b, ["item", "answer", "--item", second.item.id, "--option", "not_now", "--device", "mac"])
            t.expect(!teams().contains("other-team"))
            t.expectEqual(item("other-team")?.result, "Not registered")
            // Changed after it was proposed: the yes registers nothing.
            let late = copy("late-team")
            _ = TeamDeskSuite.lampd(b, ["team", "apply", "--folder", late], agent: true)
            guard let third = item("late-team") else { return t.fail("no third proposal") }
            TeamDeskSuite.put(b, "../late-team/" + TeamDeskSuite.entry, "changed after the proposal\n")
            _ = TeamDeskSuite.lampd(b, ["item", "answer", "--item", third.item.id, "--option", "register", "--device", "mac"])
            t.expect(!teams().contains("late-team"), "not what was proposed")
            // The person's own apply registers at once.
            let own = copy("own-team")
            t.expectEqual(TeamDeskSuite.lampd(b, ["team", "apply", "--folder", own]).code, 0)
            t.expect(teams().contains("own-team"))
        },
    ])
}
