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

    /// QA's block with a blank line or a comment at the margin inside it, and after it.
    static func gapped(_ gap: String, role: String = "qa") -> [String: String] {
        var f = files
        f[".lampboard.yaml"] = "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: studio\nroles:\n  lead:\n    tokens: 5\n  qa:\n    wake: timer\n    every: 120\n\(gap)    permissions: skip\n    tokens: 900000000\n"
        return f
    }

    static let suite = TestSuite("Team merge", [
        TestCase("A role that leaves gives its rights to nobody: a blank line or a comment at the margin inside its block is its own (D224)") { t in
            for gap in ["\n", "# at the margin\n", "\n# and a blank\n\n", "  # at the roles' own depth\n", "\t\n", "    \n"] {
                let f = gapped(gap)
                guard let before = TeamFormat.check(files: f, folder: "shop").team, var d = draft(f) else { return t.fail("\(gap.debugDescription) is not a team") }
                t.expectEqual(before.role("qa")?.settings.permissions, .skip, gap.debugDescription)
                d.roles[d.roles.firstIndex { $0.slug == "qa" }!].on = false
                let check = TeamFormat.check(files: d.files(slug: "shop"), folder: "shop")
                t.expectEqual(check.team?.role("lead")?.settings, before.role("lead")?.settings, "\(gap.debugDescription): \(check.problems) \(d.files(slug: "shop")[".lampboard.yaml"] ?? "")")
                t.expectNil(d.refusal(slug: "shop"), gap.debugDescription)
            }
        },

        TestCase("Where a role's block ends is where YAML says: first, last, between, at the margin, a tab, CRLF (D224)") { t in
            let qa = "  qa:\n    wake: timer\n\n# margin\n    every: 120\n\t\n    permissions: skip\n"
            let lead = "  lead:\n    tokens: 5\n"
            let between = "  # about lead, at the roles' depth\n\n# and at the margin\n"
            let shapes: [(String, String, String)] = [
                ("QA first", "roles:\n" + qa + between + lead, "roles:\n" + between + lead),
                ("QA last, then the margin's end", "roles:\n" + lead + between + qa + "# the end\n\n", "roles:\n" + lead + between + "# the end\n\n"),
                ("QA alone in the middle", "roles:\n" + lead + qa + "  writer:\n    runs: tmux\n", "roles:\n" + lead + "  writer:\n    runs: tmux\n"),
            ]
            for windows in [false, true] {
                for (name, roles, left) in shapes {
                    var f = files
                    let head = "schema: lampboard/v1\nmode: org\ndirector: lead\naccount: studio\n"
                    f[".lampboard.yaml"] = head + roles
                    if name.contains("middle") {
                        f["agents/writer/AGENTS.md"] = "---\nname: Writer\nreportsTo: lead\n---\n\nYou write.\n"
                        f["TEAM.md"] = entry.replacingOccurrences(of: "  - skills/till/SKILL.md\n", with: "  - skills/till/SKILL.md\n  - agents/writer/AGENTS.md\n")
                    }
                    if windows { f = f.mapValues { $0.replacingOccurrences(of: "\n", with: "\r\n") } }
                    guard let team = TeamFormat.check(files: f, folder: "shop").team, var d = draft(f) else {
                        return t.fail("\(name): \(TeamFormat.check(files: f, folder: "shop").problems)")
                    }
                    d.roles[d.roles.firstIndex { $0.slug == "qa" }!].on = false
                    let out = d.files(slug: "shop")[".lampboard.yaml"]
                    let want = head + left
                    t.expectEqual(out, windows ? want.replacingOccurrences(of: "\n", with: "\r\n") : want, "\(name), CRLF \(windows)")
                    t.expectEqual(TeamFormat.check(files: d.files(slug: "shop"), folder: "shop").team?.role("lead")?.settings, team.role("lead")?.settings, name)
                    t.expectNil(d.refusal(slug: "shop"), "\(name), CRLF \(windows)")
                }
            }
        },

        TestCase("TEAM.md's own keys keep their blocks: a block scalar with a blank line, anchors, a tab; another manager writes only its lines") { t in
            var f = files
            f["TEAM.md"] = entry.replacingOccurrences(of: "license: MIT\n", with: "license: MIT\nnotes: |\n  one\n\n  manager: two\nmeta: &m shared\nagain: *m\n#\tby hand\n")
            guard var d = draft(f) else { return t.fail("\(TeamFormat.check(files: f, folder: "shop").problems)") }
            d.director = "qa"
            let out = d.files(slug: "shop")["TEAM.md"] ?? ""
            t.expectEqual(out, f["TEAM.md"]!.replacingOccurrences(of: "manager: ./agents/lead/AGENTS.md\n", with: "manager: agents/qa/AGENTS.md\n")
                .replacingOccurrences(of: "  - agents/qa/AGENTS.md   \n", with: "").replacingOccurrences(of: "  - skills/till/SKILL.md\n", with: "  - skills/till/SKILL.md\n  - agents/lead/AGENTS.md\n"),
                          "the old manager is in the includes, the new one is not")
            t.expectNil(d.refusal(slug: "shop"))
        },

        TestCase("The second wall: what would read otherwise, in the sheet's words, a whole sentence each (D224)") { t in
            guard let d = draft() else { return t.fail("no draft") }
            let team = d.package(slug: "shop")
            func refused(_ edit: (inout [String: String]) -> Void) -> String? {
                var out = d.files(slug: "shop")
                edit(&out)
                return TeamMerge.refusal(out, says: team, folder: "shop")
            }
            func sidecar(_ from: String, with to: String) -> (inout [String: String]) -> Void { { $0[".lampboard.yaml"] = Self.sidecar.replacingOccurrences(of: from, with: to) } }
            t.expectNil(refused { _ in })
            t.expectEqual(refused(sidecar("    permissions: deny\n", with: "    permissions: skip\n")),
                          "Saved this way, Lead's Permissions would read Skip permissions, not Settings' mode, deny instead of asking."
                          + " Change it back on the sheet, or edit .lampboard.yaml by hand.")
            t.expectEqual(refused(sidecar("    tokens: 400000\n", with: "    tokens: 4242\n    host: mac\n    agent: opencode\n")),
                          "Saved this way, Lead's Agent would read opencode, not Claude Code; its Cap would read 4242 tokens a week, not 400000 tokens a week;"
                          + " it would run on the Mac, not on its machine. Change it back on the sheet, or edit .lampboard.yaml by hand.")
            t.expectEqual(refused(sidecar("    every: 120\n", with: "    every: 60\n")),
                          "Saved this way, QA's When would read Every hour, not Every 2 hours. Change it back on the sheet, or edit .lampboard.yaml by hand.")
            t.expectEqual(refused(sidecar("budget: 3000000\n", with: "budget: 4242\n")),
                          "Saved this way, the team's Weekly budget would read 4242 tokens, not 3000000 tokens. Change it back on the sheet, or edit .lampboard.yaml by hand.")
            t.expectEqual(refused(sidecar("mode: org\ndirector: lead\n", with: "mode: flat\n")),
                          "Saved this way, the team's Shape would read Flat, not Org chart. Change it back on the sheet, or edit .lampboard.yaml by hand.")
            t.expectEqual(refused { $0["agents/qa/AGENTS.md"] = Self.qa.replacingOccurrences(of: "reportsTo: lead", with: "reportsTo: null") }?.hasPrefix("Saved this way, the team's files would not read: agents/qa/AGENTS.md: reports to nobody"), true)
            // QA's file under another name: as many roles, not the same ones.
            t.expectEqual(refused {
                $0["agents/tester/AGENTS.md"] = Self.qa.replacingOccurrences(of: "name: QA", with: "name: Tester")
                $0["agents/qa/AGENTS.md"] = nil
                $0["TEAM.md"] = Self.entry.replacingOccurrences(of: "agents/qa/AGENTS.md", with: "agents/tester/AGENTS.md")
                $0[".lampboard.yaml"] = Self.sidecar.replacingOccurrences(of: "  qa:\n", with: "  tester:\n")
                $0["projects/first/PROJECT.md"] = nil
            }, "Saved this way, the team would lose QA and would also have Tester, which the sheet does not say."
               + " Change it back on the sheet, or edit the team's agents folder by hand.")
            t.expectEqual(refused { $0["agents/qa/AGENTS.md"] = Self.qa + "More.\n" },
                          "Saved this way, QA's name, title, skills or instructions would not be the sheet's. Change it back on the sheet, or edit agents/qa/AGENTS.md by hand.")
            var writer = d
            writer.addRole(name: "Writer")
            let three = writer.package(slug: "shop")
            var out = writer.files(slug: "shop")
            out["agents/writer/AGENTS.md"] = out["agents/writer/AGENTS.md"]?.replacingOccurrences(of: "reportsTo: lead", with: "reportsTo: qa")
            t.expectEqual(TeamMerge.refusal(out, says: three, folder: "shop"),
                          "Saved this way, Writer would report to QA, not Lead. Change it back on the sheet, or edit agents/writer/AGENTS.md by hand.")
        },

        TestCase("The wall runs for a draft over files, and the sheet shows it; only a press adds that nothing was written (D224)") { t in
            // Files changed under the sheet since it read them: Lead, whom nobody edited, would read otherwise.
            guard var d = draft() else { return t.fail("no draft") }
            d.source[".lampboard.yaml"] = sidecar.replacingOccurrences(of: "    permissions: deny\n", with: "    permissions: skip\n")
            let why = "Saved this way, Lead's Permissions would read Skip permissions, not Settings' mode, deny instead of asking."
                + " Change it back on the sheet, or edit .lampboard.yaml by hand."
            t.expectEqual(d.refusal(slug: "shop"), why)
            t.expectEqual(d.problems, [why], "the sheet's button stays off, and says why")
            t.expectNil(TeamDraft.blank(name: "shop").refusal(slug: "shop"), "a new team has nothing to read back against")
            t.expect(!why.contains("Nothing was written"), "the live list says nothing of a write that was never asked")
        },

        TestCase("A consult role has no permissions: asked for, they are not in the team, not written, and no refusal") { t in
            var f = files
            f[".lampboard.yaml"] = sidecar.replacingOccurrences(of: "  qa:\n    wake: timer\n", with: "  qa:\n    agent: consult\n    wake: timer\n")
            guard var d = draft(f) else { return t.fail("\(TeamFormat.check(files: f, folder: "shop").problems)") }
            d.roles[d.roles.firstIndex { $0.slug == "qa" }!].settings.permissions = .skip
            t.expectNil(d.refusal(slug: "shop"))
            t.expectEqual(d.package(slug: "shop").role("qa")?.settings.permissions, .deny)
            t.expect(d.files(slug: "shop")[".lampboard.yaml"]?.contains("skip") == false, "no permissions line for it")
        },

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
