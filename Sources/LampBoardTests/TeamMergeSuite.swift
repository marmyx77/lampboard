@testable import LampBoardCore
import Foundation
import TestKit

/// «Change team…» over a team a person wrote by hand: every key, comment and file that
/// was not edited is as it was, byte for byte.
enum TeamMergeSuite {

    static let entry = """
    ---
    # Who we are
    name: Shop
    description: 'The shop''s team'
    schema: agentcompanies/v1
    slug: shop
    manager: ./agents/lead/AGENTS.md
    includes:
      - agents/qa/AGENTS.md   
      - skills/till/SKILL.md
    tags:
      - retail
      - "point of sale"
    requiredSkills: [till, stock]
    license: MIT

    # Kept by hand
    owner: someone
    ---

    # Shop

    Two  spaces, and a list:

    - one


    """
    static let lead = "---\nname: Lead\nslug: lead\nowner: alex\nmodel: opus\nreportsTo: null\nmetadata:\n  team: shop\n  # inside\n  level: 2\n---\nYou lead.\n\n   Indented.\n"
    static let qa = "---\nname: QA\n# no slug, no title: as it was\nreportsTo: lead\nmodel: haiku\nskills:\n- till\n---\n\nYou check.\n"
    static let sidecar = """
    # How the shop runs
    schema: lampboard/v1

    mode: org
    director: lead
    # the studio's
    account: studio
    budget: 3000000

    roles:
      # the lead thinks
      lead:
        tokens: 400000
        # never asked
        permissions: deny
      # the tester, every two hours
      qa:
        wake: timer
        every: 120
    # the end

    """
    static let files = ["TEAM.md": entry, "agents/lead/AGENTS.md": lead, "agents/qa/AGENTS.md": qa, ".lampboard.yaml": sidecar,
                        "skills/till/SKILL.md": "---\nname: till\ndescription: The till.\nextra: yes\n---\n\nRing it.\n",
                        "skills/till/scripts/ring.py": "",
                        "projects/first/PROJECT.md": "---\nname: First\nowner: qa\nstatus: open\n---\n\nx\n"]

    static func draft(_ files: [String: String] = files) -> TeamDraft? {
        TeamFormat.check(files: files, folder: "shop").team.map { TeamDraft($0, files: files) }
    }

    static let suite = TestSuite("Team merge", [

        TestCase("Nothing edited: every file is as it was, whatever it holds — tags, requiredSkills, owner, model, comments, order, blank lines") { t in
            guard let d = draft() else { return t.fail("\(TeamFormat.check(files: files, folder: "shop").problems)") }
            let out = d.files(slug: "shop")
            for (path, text) in files where TeamFolder.isText(path) { t.expectEqual(out[path], text, path) }
            t.expectEqual(out["skills/till/scripts/ring.py"], nil, "a script is not read, so it is not written")
            let windows = files.mapValues { $0.replacingOccurrences(of: "\n", with: "\r\n") }
            t.expectEqual(draft(windows)?.files(slug: "shop")["TEAM.md"], windows["TEAM.md"], "and its line ends")
            t.expectEqual(draft(windows)?.files(slug: "shop")[".lampboard.yaml"], windows[".lampboard.yaml"])
        },

        TestCase("A role that leaves: its lines go, everyone else's stay, comments too") { t in
            guard var d = draft() else { return t.fail("no draft") }
            d.roles[d.roles.firstIndex { $0.slug == "qa" }!].on = false
            let out = d.files(slug: "shop")
            t.expectEqual(out["TEAM.md"], entry.replacingOccurrences(of: "  - agents/qa/AGENTS.md   \n", with: ""))
            t.expectEqual(out["agents/lead/AGENTS.md"], lead)
            t.expectEqual(out[".lampboard.yaml"], sidecar.replacingOccurrences(of: "  qa:\n    wake: timer\n    every: 120\n", with: ""),
                          "the comment over it is the person's, and stays")
            t.expectEqual(out["agents/qa/AGENTS.md"], nil)
            t.expect(out["projects/first/PROJECT.md"]?.contains("owner: lead\nstatus: open") == true, "what it owned passes, the rest of the file stays")
            t.expect(TeamFormat.check(files: out, folder: "shop").isValid, "\(TeamFormat.check(files: out, folder: "shop").problems)")
        },

        TestCase("A role that enters: one line in the includes, its own file, nothing else moves") { t in
            guard var d = draft() else { return t.fail("no draft") }
            d.addRole(name: "Writer")
            let out = d.files(slug: "shop")
            t.expectEqual(out["TEAM.md"], entry.replacingOccurrences(of: "  - skills/till/SKILL.md\n", with: "  - skills/till/SKILL.md\n  - agents/writer/AGENTS.md\n"))
            t.expectEqual(out[".lampboard.yaml"], sidecar, "its settings are the defaults: no line")
            t.expectEqual(out["agents/qa/AGENTS.md"], qa)
            t.expect(out["agents/writer/AGENTS.md"]?.contains("reportsTo: lead") == true, "\(out["agents/writer/AGENTS.md"] ?? "")")
        },

        TestCase("A proposed role with an agent and a cap: its block joins the sidecar's roles, the others' stay") { t in
            guard var d = draft() else { return t.fail("no draft") }
            d.add(TeamLive.Proposal(item: "p", role: "growth", name: "Growth", why: "w", tokens: 300_000, reportsTo: "lead", instructions: "Grow.", agent: "opencode"))
            let out = d.files(slug: "shop")[".lampboard.yaml"]
            t.expectEqual(out, sidecar.replacingOccurrences(of: "    every: 120\n", with: "    every: 120\n  growth:\n    agent: opencode\n    tokens: 300000\n"))
        },

        TestCase("The shape: mode, director and who reports change, each on its own line; back to what it was, the same team") { t in
            guard var d = draft() else { return t.fail("no draft") }
            d.mode = .flat
            let out = d.files(slug: "shop")
            t.expectEqual(out[".lampboard.yaml"], sidecar.replacingOccurrences(of: "mode: org\ndirector: lead\n", with: "mode: flat\n"))
            t.expectEqual(out["agents/qa/AGENTS.md"], qa.replacingOccurrences(of: "reportsTo: lead", with: "reportsTo: null"))
            t.expectEqual(out["agents/lead/AGENTS.md"], lead)
            t.expectEqual(out["TEAM.md"], entry)
            guard let flat = TeamFormat.check(files: out, folder: "shop").team else { return t.fail("\(TeamFormat.check(files: out, folder: "shop").problems)") }
            var back = TeamDraft(flat, files: out)
            back.mode = .org
            back.director = "lead"
            let again = back.files(slug: "shop")
            t.expectEqual(TeamFormat.check(files: again, folder: "shop").team, TeamFormat.check(files: files, folder: "shop").team)
            t.expect(again["TEAM.md"] == entry && again["agents/qa/AGENTS.md"] == qa, "byte for byte")
        },

        TestCase("Another manager: TEAM.md's line and its includes, the old one's kept as a role") { t in
            guard var d = draft() else { return t.fail("no draft") }
            d.director = "qa"
            let out = d.files(slug: "shop")
            t.expect(out["TEAM.md"]?.contains("manager: agents/qa/AGENTS.md\n") == true, out["TEAM.md"] ?? "")
            t.expect(out["TEAM.md"]?.contains("requiredSkills: [till, stock]\nlicense: MIT\n\n# Kept by hand\nowner: someone\n") == true, out["TEAM.md"] ?? "")
            t.expectEqual(TeamFormat.check(files: out, folder: "shop").team?.manager, "qa", "\(TeamFormat.check(files: out, folder: "shop").problems)")
        },

        TestCase("A template keeps its own keys under the project's name: its tags are in TEAM.md") { t in
            var p = NewProject(name: "Atlas Shop", parent: "/srv", team: TeamCatalog.template("core-exec-team")!.draft())
            p.team?.name = "Atlas Shop"
            let text = p.teamFiles?["TEAM.md"] ?? ""
            t.expect(text.contains("name: \"Atlas Shop\"\n") && text.contains("slug: atlas-shop\n"), text)
            t.expect(text.contains("tags:\n  - executive\n  - engineering\n  - qa\n"), text)
            t.expect(TeamFormat.check(files: p.teamFiles ?? [:], folder: "atlas-shop").isValid, text)
        },

        TestCase("On the disk: a script and a picture of the team are never written over with nothing") { t in
            let folder = NSTemporaryDirectory() + "team-merge-\(UUID().uuidString)/shop"
            for (path, text) in files {
                let url = URL(fileURLWithPath: folder + "/" + path)
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Data((path.hasSuffix(".py") ? "print('ring')\n" : text).utf8).write(to: url)
            }
            let read = TeamFolder.read(folder: folder).files
            guard let team = TeamFormat.check(files: read, folder: "shop").team else { return t.fail("not read") }
            let applied = TeamFolder.apply(folder: folder, files: TeamDraft(team, files: read).files(slug: "shop"))
            t.expect(applied.team != nil, "\(applied.problems)")
            // A sheet of before this sent the script too, as the empty text it was read as.
            _ = TeamFolder.apply(folder: folder, files: read)
            t.expectEqual(try? String(contentsOfFile: folder + "/skills/till/scripts/ring.py", encoding: .utf8), "print('ring')\n")
        },
    ])
}
