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
                        "skills/till/SKILL.md": "---\nname: till\ndescription: The till.\nowner: alex\nassignee: somebody\n---\n\nRing it.\n",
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

        TestCase("A role that enters with an agent and a cap: its block joins the sidecar's roles, the others' stay") { t in
            guard var d = draft() else { return t.fail("no draft") }
            var settings = RoleSettings()
            settings.agent = .opencode
            settings.tokens = 300_000
            d.roles.append(.init(slug: "growth", name: "Growth", instructions: "Grow.", reportsTo: "lead", settings: settings))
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

        TestCase("A role's own choices changed: its block alone is written again; the account and the budget, their own lines") { t in
            guard var d = draft() else { return t.fail("no draft") }
            d.roles[d.roles.firstIndex { $0.slug == "qa" }!].settings.every = 60
            d.account = "other"
            d.budget = nil
            t.expectEqual(d.files(slug: "shop")[".lampboard.yaml"],
                          sidecar.replacingOccurrences(of: "every: 120", with: "every: 60").replacingOccurrences(of: "account: studio", with: "account: other")
                            .replacingOccurrences(of: "budget: 3000000\n", with: ""))
            d.roles[0].name = "Chief"
            t.expectEqual(d.files(slug: "shop")["agents/lead/AGENTS.md"], lead.replacingOccurrences(of: "name: Lead", with: "name: \"Chief\""))
        },

        TestCase("A skill says what it likes: an owner of its own is not a role's, and stays; a project's windows line ends too") { t in
            var mine = files
            mine["projects/first/PROJECT.md"] = files["projects/first/PROJECT.md"]!.replacingOccurrences(of: "\n", with: "\r\n")
            guard var d = draft(mine) else { return t.fail("no draft") }
            d.roles[d.roles.firstIndex { $0.slug == "qa" }!].on = false
            let out = d.files(slug: "shop")
            t.expectEqual(out["skills/till/SKILL.md"], files["skills/till/SKILL.md"])
            t.expectEqual(out["projects/first/PROJECT.md"], mine["projects/first/PROJECT.md"]!.replacingOccurrences(of: "owner: qa", with: "owner: lead"))
        },

        TestCase("On the disk, through Change team: a binary and an executable script keep every byte, their mode and their date (D223)") { t in
            let folder = shop()
            let kept = ["skills/till/assets/logo.png", "skills/till/scripts/ring.sh", "projects/first/plan.pdf", "agents/lead/notes.bin", "skills/till/SKILL.md"]
            let before = kept.map { fact(folder + "/" + $0) }
            let read = TeamFolder.read(folder: folder).files
            t.expectEqual(read["skills/till/assets/logo.png"], "", "the team's reading holds no bytes of it: it must not be written back")
            guard let team = TeamFormat.check(files: read, folder: "shop").team else { return t.fail("not read: \(TeamFormat.check(files: read, folder: "shop").problems)") }
            var d = TeamDraft(team, files: read)
            d.addRole(name: "Writer")
            let sent = d.files(slug: "shop")
            t.expect(sent.keys.allSatisfy(TeamFolder.isText), "no script is sent, to this Mac or to a machine: \(sent.keys.sorted())")
            let applied = TeamFolder.apply(folder: folder, files: sent)
            t.expect(applied.team?.role("writer") != nil, "\(applied.problems)")
            t.expectEqual(kept.map { fact(folder + "/" + $0) }, before)
            t.expectEqual(fact(folder + "/skills/till/scripts/ring.sh").mode, 0o755)
        },

        TestCase("A Mac of before this sends a script as the empty text it read: written nowhere over what is there (D223)") { t in
            let folder = shop()
            let before = fact(folder + "/skills/till/scripts/ring.sh"), logo = fact(folder + "/skills/till/assets/logo.png")
            var sent = TeamFolder.read(folder: folder).files
            sent["agents/lead/AGENTS.md"] = lead.replacingOccurrences(of: "You lead.", with: "You lead well.")
            t.expect(TeamFolder.apply(folder: folder, files: sent).team != nil, "applied")
            t.expectEqual(fact(folder + "/skills/till/scripts/ring.sh"), before)
            t.expectEqual(fact(folder + "/skills/till/assets/logo.png"), logo)
            t.expect((try? String(contentsOfFile: folder + "/agents/lead/AGENTS.md", encoding: .utf8))?.contains("You lead well.") == true, "what changed is written")
            t.expectEqual(fact(folder + "/agents/lead/AGENTS.md").mode, 0o640, "with the mode it had")
            t.expectEqual(fact(folder + "/agents/qa/AGENTS.md").mode, 0o600)
        },
    ])

    struct Fact: Equatable, CustomStringConvertible {
        var bytes: Data
        var mode: Int
        var date: Date
        var description: String { "\(bytes.count) bytes, \(String(mode, radix: 8)), \(date.timeIntervalSince1970)" }
    }

    static func fact(_ path: String) -> Fact {
        let a = (try? FileManager.default.attributesOfItem(atPath: path)) ?? [:]
        return Fact(bytes: FileManager.default.contents(atPath: path) ?? Data(), mode: (a[.posixPermissions] as? NSNumber)?.intValue ?? 0,
                    date: a[.modificationDate] as? Date ?? .distantPast)
    }

    /// The shop on a disk, as a person keeps it: a PNG's bytes, a script to run, a PDF.
    static func shop() -> String {
        let folder = NSTemporaryDirectory() + "team-merge-\(UUID().uuidString)/shop"
        func put(_ path: String, _ data: Data, _ mode: Int) {
            let url = URL(fileURLWithPath: folder + "/" + path)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url)
            try? FileManager.default.setAttributes([.posixPermissions: mode, .modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: url.path)
        }
        for (path, text) in files where TeamFolder.isText(path) { put(path, Data(text.utf8), path.hasPrefix("agents/lead") ? 0o640 : 0o600) }
        put("skills/till/assets/logo.png", Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0xFF, 0xD8, 0xFE] + (0...255).map(UInt8.init)), 0o644)
        put("skills/till/scripts/ring.sh", Data("#!/bin/sh\nprintf 'ring\\n'\n".utf8), 0o755)
        put("projects/first/plan.pdf", Data("%PDF-1.7\n".utf8) + Data([0xC3, 0x28, 0x00]), 0o644)
        put("agents/lead/notes.bin", Data([0x00, 0x01, 0xFF]), 0o600)
        return folder
    }
}
