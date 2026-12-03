@testable import LampBoardCore
import Foundation
import TestKit

/// What the Hub's team sheets and column stand on (§4.3, §4.7, §9): a team
/// written back as its folder, the templates, the draft a sheet edits, the diff
/// of «Change team…» with its heir, the agents offered, and the team as it runs.
enum TeamSheetsSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    static func temp() -> String {
        let path = NSTemporaryDirectory() + "teamsheets-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    static func write(_ files: [String: String], in folder: String) {
        for (path, text) in files {
            let url = URL(fileURLWithPath: folder).appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: url)
        }
    }

    static func item(_ id: String, _ kind: ItemKind, role: String?, proposal: RoleProposal? = nil, minutes: Double = 0) -> RegistroItem {
        RegistroItem(id: id, kind: kind, title: "Title of \(id)", owner: ItemOwner(project: "shop", role: role), account: "default",
                     author: role ?? "agent", source: ItemSource(text: id, via: "lampd item"), createdAt: at(minutes),
                     proposal: proposal)
    }

    static let suite = TestSuite("Team sheets", [

        TestCase("The writer: each of the five templates, written back, checks to the same team") { t in
            t.expectEqual(TeamCatalog.templates.count, 5)
            for template in TeamCatalog.templates {
                guard let team = template.team else { t.fail("\(template.slug) does not check"); continue }
                let written = TeamWriter.files(team)
                let again = TeamFormat.check(files: written, folder: template.slug)
                t.expect(again.isValid, "\(template.slug): \(again.problems)")
                var a = team, b = again.team
                // Skills and tasks are the template's own files, not the writer's.
                a.localSkills = []; a.tasks = 0; a.recurring = 0
                t.expectEqual(b?.roles, a.roles, template.slug)
                b?.localSkills = []; b?.tasks = 0; b?.recurring = 0
                t.expectEqual(b, a, template.slug)
            }
        },

        TestCase("The catalog is Tests/teams, file for file") { t in
            for template in TeamCatalog.templates {
                t.expectEqual(template.files, TeamsSuite.files(template.slug), template.slug)
            }
            t.expectEqual(TeamCatalog.templates.map(\.slug), TeamsSuite.fixtures)
        },

        // J3: the account could not be chosen anywhere in the app.
        TestCase("J3: the accounts a machine registered, chosen by name; one not registered or with its week spent is said plainly") { t in
            let json = #"{"accounts":[{"name":"default"},{"name":"work","folder":"/srv/acct/.claude-work","week":{"percent":42}},{"name":"spent","folder":"/srv/acct/.claude-spent","week":{"percent":100,"resetsAt":"2026-12-07T09:00:00Z"}}]}"#
            guard let read = TeamAccounts.read(json + "\nexit 0") else { return t.fail("not read") }
            t.expectEqual(read.names, ["default", "work", "spent"])
            t.expectNil(TeamAccounts.read("lampd is not on this machine\nexit 127"), "no answer is no list")
            t.expectNil(TeamAccounts.read(nil))
            let zone = TimeZone(identifier: "UTC")!
            let work = read.status("work", host: "node", zone: zone)
            t.expectEqual(work.bad, false)
            t.expect(work.text.contains("/srv/acct/.claude-work") && work.text.contains("42%"), work.text)
            let missing = read.status("studio", host: "node", zone: zone)
            t.expectEqual(missing.bad, true)
            t.expect(missing.text.contains("studio is not registered on node") && missing.text.contains("lampd team account --name studio --folder"), missing.text)
            let spent = read.status("spent", host: "node", zone: zone)
            t.expectEqual(spent.bad, true)
            t.expect(spent.text.contains("week is spent") && spent.text.contains("Monday 09:00"), spent.text)
            t.expect(read.status("default", host: "node", zone: zone).text.contains("own sign-in"), "the default")
            t.expect(TeamAccounts.script.contains("team account --json"), TeamAccounts.script)
            // Chosen, it is the team's: in the files New project writes.
            var p = NewProject(name: "shop", parent: "/srv", team: TeamDraft.blank(name: "shop"))
            p.account = "work"
            t.expect(p.teamFiles?[".lampboard.yaml"]?.contains("account: work") == true, p.teamFiles?[".lampboard.yaml"] ?? "")
            t.expect(TeamInstallLine(team: "core-exec-team", folder: "/srv/shop", account: "work").words(install: true).joined(separator: " ").contains("--account work"), "and in a ready-made team's install")
            t.expect(!TeamInstallLine(team: "core-exec-team", folder: "/srv/shop").words(install: true).contains("--account"), "none said, none asked")
        },

        // J6: the new role's cap field said «300k tokens» and took 300 as 300 tokens.
        TestCase("J6: a cap is typed with its unit: 300k is 300,000, 2M two million, a bare 300 is refused and said") { t in
            t.expectEqual(TokenCap.read("300k"), .tokens(300_000))
            t.expectEqual(TokenCap.read("300 K tokens"), .tokens(300_000))
            t.expectEqual(TokenCap.read("2M"), .tokens(2_000_000))
            t.expectEqual(TokenCap.read("1.5 m"), .tokens(1_500_000))
            t.expectEqual(TokenCap.read("300,000"), .tokens(300_000))
            t.expectEqual(TokenCap.read("300000 tokens"), .tokens(300_000))
            t.expectEqual(TokenCap.read(""), .none)
            t.expectEqual(TokenCap.read("  "), .none)
            guard case .wrong(let why) = TokenCap.read("300") else { return t.fail("a bare 300 is not 300 tokens") }
            t.expect(why.contains("300k") && why.contains("300,000"), why)
            guard case .wrong = TokenCap.read("lots") else { return t.fail("words are not a cap") }
            guard case .wrong = TokenCap.read("0k") else { return t.fail("nothing is not a cap") }
            t.expectEqual(TokenCap.said(300_000), "300,000 tokens a week")
            t.expectEqual(TokenCap.label, "Cap a week (300k, 2M)")
        },

        // J6, J5: the labels said a cap was «not enforced yet»; lampd holds a role at it.
        TestCase("J6: where a lampd holds the team its caps are said enforced; on this Mac, that nothing runs them") { t in
            t.expectEqual(TeamStanding.cap(400_000, place: .lampd), "cap 400k tokens a week")
            t.expect(TeamStanding.cap(400_000, place: .thisMac).contains("nothing runs it on this Mac"), TeamStanding.cap(400_000, place: .thisMac))
            let lampd = TeamStanding.Inactive.cap.sentence(.lampd)
            t.expect(!lampd.contains(TeamStanding.notActive) && !lampd.contains("nothing compares"), lampd)
            t.expect(lampd.contains("lampd holds"), lampd)
            t.expect(TeamStanding.Inactive.cap.sentence(.thisMac).hasPrefix(TeamStanding.notActive), "on this Mac it is not")
            t.expect(!TeamStanding.roles(.lampd).contains("and its cap"), TeamStanding.roles(.lampd))
            for place in TeamStanding.Place.allCases { t.expect(!TeamStanding.cap(1, place: place).contains("not enforced yet"), "\(place)") }
        },

        // J3: the catalog wrote `runs: tmux`, `permissions: skip`, a terminal and the Mac.
        TestCase("J3: a team from the catalog runs as lampd's tasks on the machine, permissions denied: no tmux, terminal, Mac or skip") { t in
            for template in TeamCatalog.templates {
                guard let team = template.team else { t.fail("\(template.slug) does not check"); continue }
                for role in team.roles {
                    let s = role.settings
                    t.expectEqual(s.runs, .task, "\(template.slug)/\(role.slug) runs")
                    t.expectEqual(s.host, .node, "\(template.slug)/\(role.slug) host")
                    t.expectEqual(s.permissions, .deny, "\(template.slug)/\(role.slug) permissions")
                }
                let sidecar = template.files[".lampboard.yaml"] ?? ""
                for word in ["runs:", "host:", "permissions: skip", "permissions: ask"] { t.expect(!sidecar.contains(word), "\(template.slug): \(word)") }
            }
        },

        TestCase("The writer: quotes, line breaks and a budget come back as they went") { t in
            var settings = RoleSettings()
            settings.agent = .opencode
            settings.wake = .timer
            settings.every = 30
            settings.tokens = 250_000
            let team = TeamPackage(slug: "shop", name: "The \"Shop\" team", description: "Sells: things\\more", summary: "# Shop\n\nWhat it is.",
                                   manager: "lead", roles: [TeamRole(slug: "lead", name: "Lead: one", instructions: "Line one.\n\nLine two.", settings: settings)],
                                   mode: .flat, director: nil, account: "work@example.com", budget: 3_000_000)
            let back = TeamFormat.check(files: TeamWriter.files(team), folder: "shop")
            t.expect(back.isValid, "\(back.problems)")
            t.expectEqual(back.team, team)
            t.expect(TeamWriter.sidecar(team).contains("budget: 3000000"), "the budget is in the sidecar")
        },

        TestCase("The sidecar's budget: a whole number of tokens, or refused") { t in
            var f = TeamsSuite.files("front-desk")
            f[".lampboard.yaml"] = f[".lampboard.yaml"]! + "budget: lots\n"
            t.expectEqual(TeamsSuite.said(TeamFormat.check(files: f, folder: "front-desk")),
                          [".lampboard.yaml: budget must be a whole number of tokens a week"])
        },

        TestCase("A folder whose name is no slug says its slug in TEAM.md") { t in
            let team = TeamDraft.blank(name: "Shop").package(slug: TeamDraft.slug(folder: "My Shop"))
            t.expectEqual(team.slug, "my-shop")
            t.expect(TeamFormat.check(files: TeamWriter.files(team), folder: "My Shop").isValid, "My Shop carries my-shop")
            t.expect(!TeamFormat.check(files: TeamWriter.files(team), folder: "shop").isValid, "a slug folder must match")
        },

        TestCase("slugify: words joined by -, accents dropped, nothing for a name of signs") { t in
            t.expectEqual(TeamFormat.slugify("Clip Editor"), "clip-editor")
            t.expectEqual(TeamFormat.slugify("  Città  2 "), "citta-2")
            t.expectEqual(TeamFormat.slugify("--"), "")
        },

        TestCase("The draft: flat clears the chart; org hangs every role on the director") { t in
            var draft = TeamCatalog.template("core-exec-team")!.draft()!
            draft.account = "work"
            t.expectEqual(draft.roles.first?.slug, "ceo", "the manager first")
            t.expectEqual(draft.mode, .org)
            draft.mode = .flat
            let flat = draft.package(slug: "shop")
            t.expect(flat.roles.allSatisfy { $0.reportsTo == nil }, "flat: nobody reports")
            t.expectEqual(flat.director, nil)
            t.expectEqual(flat.account, "work")
            t.expect(draft.check(folder: "shop").isValid, "\(draft.check(folder: "shop").problems)")
            draft.mode = .org
            draft.director = "cto"
            let org = draft.package(slug: "shop")
            t.expectEqual(org.manager, "cto")
            t.expectEqual(org.role("ceo")?.reportsTo, "cto", "a role with nobody above it reports to the director")
            t.expectEqual(org.role("cto")?.reportsTo, nil)
            t.expect(draft.check(folder: "shop").isValid, "\(draft.check(folder: "shop").problems)")
        },

        TestCase("The draft: a role off is not written, and its starter task passes to the manager") { t in
            var draft = TeamCatalog.template("core-exec-team")!.draft()!
            draft.director = "cto"
            draft.roles[draft.roles.firstIndex { $0.slug == "ceo" }!].on = false
            let files = draft.files(slug: "core-exec-team")
            t.expect(files["agents/ceo/AGENTS.md"] == nil, "ceo is off")
            let task = files.first { $0.key.hasSuffix("first-review/TASK.md") }?.value ?? ""
            t.expect(task.contains("assignee: cto\n"), task)
            t.expect(TeamFormat.check(files: files, folder: "core-exec-team").isValid,
                     "\(TeamFormat.check(files: files, folder: "core-exec-team").problems)")
        },

        TestCase("The draft: blank is one lead; a role added by its name gets a slug of its own") { t in
            var draft = TeamDraft.blank(name: "shop")
            t.expectEqual(draft.roles.map(\.slug), ["lead"])
            t.expectEqual(draft.addRole(name: "Lead"), "lead-2")
            t.expectEqual(draft.addRole(name: "Clip editor"), "clip-editor")
            t.expectEqual(draft.addRole(name: "!!"), nil)
            t.expect(draft.problems.isEmpty, "\(draft.problems)")
        },

        TestCase("The draft refuses what means nothing (I11) and an org chart with no manager") { t in
            var draft = TeamDraft.blank(name: "shop")
            draft.roles[0].settings.permissions = .ask
            t.expectEqual(draft.problems, ["roles.lead.permissions: ask is only for a role in a session open in front of the person; skip or deny"])
            draft.roles[0].settings.permissions = .skip
            draft.mode = .org
            t.expectEqual(draft.problems.first, "An org chart needs its manager: choose one of the roles on.")
            draft.director = "lead"
            t.expect(draft.problems.isEmpty, "\(draft.problems)")
            draft.roles[0].on = false
            t.expectEqual(draft.problems.first, "The team has no role: turn one on, or add one.")
        },

        TestCase("Change team: the diff in words, and a leaving role's items go to the director, or to you") { t in
            let old = TeamCatalog.template("core-exec-team")!.team!
            var draft = TeamDraft(old)
            draft.roles[draft.roles.firstIndex { $0.slug == "qa" }!].on = false
            draft.roles[draft.roles.firstIndex { $0.slug == "cto" }!].settings.tokens = 2_000_000
            draft.addRole(name: "Growth")
            let change = TeamChange(project: "shop", from: old, to: draft.package(slug: "core-exec-team"))
            t.expectEqual(change.diff.entering, ["growth"])
            t.expectEqual(change.diff.leaving, ["qa"])
            t.expectEqual(change.heir, "ceo")
            t.expectEqual(change.gone, ["shop/qa"])
            t.expectEqual(change.lines, [
                "+ Growth joins",
                "− QA leaves: its open items go to CEO",
                "~ CTO: cap 1.5 M → 2 M",
            ])
            draft.mode = .flat
            let flat = TeamChange(project: "shop", from: old, to: draft.package(slug: "core-exec-team"))
            t.expectEqual(flat.heir, "you")
            t.expectEqual(flat.lines.first, "~ Shape: Org chart → Flat")
            t.expect(flat.lines.contains("− QA leaves: its open items go to you"), "\(flat.lines)")
        },

        TestCase("The agents: Claude Code and the person's command always; Codex only when installed") { t in
            t.expectEqual(AgentChoice.offered(installed: ["claude", "agy", "opencode"]), [.claude, .antigravity, .opencode, .command])
            t.expectEqual(AgentChoice.offered(installed: ["claude", "codex"]), [.claude, .command, .codex])
            t.expectEqual(AgentChoice.offered(installed: ["claude"], current: .opencode), [.claude, .opencode, .command])
            t.expectEqual(AgentChoice.allCases.map(\.label), ["Claude Code", "Antigravity", "opencode", "Your command", "Codex", "Gemini CLI", NousNames.label])
            // Chosen once and taken away since: it stays in the list and says so (E-P4).
            t.expectEqual(AgentChoice.opencode.title(installed: ["claude"]), "opencode (not installed)")
            t.expectEqual([AgentChoice.opencode.title(installed: ["opencode"]), AgentChoice.opencode.title(installed: []), AgentChoice.command.title(installed: ["claude"])],
                          ["opencode", "opencode", "Your command"])
            // The same agents as New session's list, by its ids.
            t.expectEqual(AgentChoice.allCases.compactMap(\.session?.id), ["claude", "agy", "opencode", "codex"])
            t.expectEqual(AgentChoice.allCases.compactMap(\.session?.name), ["Claude Code", "Antigravity", "opencode", "Codex"])
            var f = TeamsSuite.files("front-desk")
            f[".lampboard.yaml"] = f[".lampboard.yaml"]!.replacingOccurrences(of: "  front-desk:\n", with: "  front-desk:\n    agent: antigravity\n")
            t.expectEqual(TeamFormat.check(files: f, folder: "front-desk").team?.role("front-desk")?.settings.agent, .antigravity)
        },

        TestCase("The folder: only the team's own files are read — a project's README, AGENTS.md and .claude skills are not") { t in
            let folder = temp() + "/shop"
            write(TeamWriter.files(TeamDraft.blank(name: "Shop").package(slug: "shop")), in: folder)
            write(["README.md": "# Shop", "AGENTS.md": "Codex reads me.", ".claude/skills/x/SKILL.md": "no header",
                   "src/notes.md": "notes"], in: folder)
            let check = TeamFolder.check(folder: folder)
            t.expect(check.isValid, "\(check.problems)")
            t.expect(TeamFolder.hasTeam(folder), "TEAM.md is there")
            t.expect(!TeamFolder.hasTeam(folder + "/src"), "no TEAM.md in src")
            write(["agents/stray.md": "", "agents/x/AGENTS.md": "no header"], in: folder)
            t.expect(!TeamFolder.check(folder: folder).isValid, "what sits under agents/ is still judged")
        },

        TestCase("The folder written: files whole, a leaving role's folder kept aside, never deleted; nothing outside") { t in
            let base = temp()
            let folder = base + "/shop"
            var draft = TeamCatalog.template("product-engineering")!.draft()!
            try? TeamFolder.write(draft.files(slug: "shop"), to: folder)
            t.expect(TeamFolder.check(folder: folder).isValid, "\(TeamFolder.check(folder: folder).problems)")
            draft.roles[draft.roles.firstIndex { $0.slug == "qa" }!].on = false
            try? TeamFolder.write(draft.files(slug: "shop"), to: folder, removing: ["qa"], keep: base + "/kept", now: at(0))
            t.expect(!FileManager.default.fileExists(atPath: folder + "/agents/qa"), "qa left the folder")
            t.expect(FileManager.default.fileExists(atPath: base + "/kept/shop-qa-1800000000/AGENTS.md"), "kept aside")
            t.expectEqual(TeamFolder.check(folder: folder).team?.roles.map(\.slug), ["cto", "senior-coder"])
            do {
                try TeamFolder.write(["../evil.md": "x"], to: folder)
                t.fail("a path outside the folder was written")
            } catch {
                t.expectEqual("\(error)", "../evil.md is not a path inside the team folder")
            }
        },

        TestCase("The team as it runs: chart order, states from the brake and the Registro, proposals, the log, absences") { t in
            let template = TeamCatalog.template("core-exec-team")!
            let check = TeamFormat.check(files: template.files)
            let growth = RoleProposal(role: "growth", name: "Growth", why: "Nobody follows up.", instructions: "Follow up.",
                                      tokens: 300_000, reportsTo: "ceo")
            let events = [
                item("b1", .blocked, role: "qa"),
                item("q1", .question, role: "cto"),
                item("p1", .roleProposal, role: "ceo", proposal: growth),
                item("w1", .problem, role: "qa", minutes: 1),
            ].map { RegistroEvent(at: $0.createdAt, .created($0)) }
            var ceo = WakeBrake.Ledger()
            ceo.running = WakeBrake.Run(startedAt: at(5), fingerprint: "f")
            ceo.skips = [WakeBrake.Skip(at: at(3), reason: "skip same_digest", wakes: 2), WakeBrake.Skip(at: at(1), reason: "hold gathering", wakes: 1)]
            let live = TeamLive.make(folder: "/srv/shop", check: check, state: RegistroState(events: events),
                                     ledgers: ["shop/ceo": ceo, "other/ceo": ceo], work: .init(now: at(10), director: "ceo", directed: true), now: at(10))
            t.expectEqual(live.project, "shop")
            t.expectEqual(live.roles.map(\.slug), ["ceo", "cto", "qa"])
            t.expectEqual(live.roles.map(\.state), [.working, .needsYou, .waiting])
            t.expectEqual(live.roles.map { live.level($0) }, [0, 1, 2])
            guard live.roles.count == 3 else { return t.fail("no chart: \(live.problems)") }
            t.expectEqual(live.roles[1].doing, "Title of q1")
            t.expectEqual(live.roles[1].how, "wakes by task · per task, then ends")
            t.expectEqual(live.roles[1].tokens, 1_500_000)
            t.expectEqual(live.proposals.map(\.item), ["p1"])
            t.expectEqual(live.proposals.first?.by, "ceo")
            t.expectEqual(live.brake.count, 2, "only this project's ledgers")
            t.expect(live.brake.first?.hasSuffix("· ceo · skip same_digest") == true, "\(live.brake)")
            t.expectEqual(live.absences.count, 1, "a problem nothing picks up; the block with no reason is its running director's: \(live.absences)")
            // What the lanes read of the director (RecoveryDesk.directed, D207) is in the facts.
            let alone = TeamLive.make(folder: "/srv/shop", check: check, state: RegistroState(events: events), ledgers: [:], work: .init(now: at(10), director: "ceo"), now: at(10))
            t.expectEqual(alone.absences.count, 2, "with no director woken here, the block too: \(alone.absences)")
            let wire = try? JSONEncoder().encode(TeamsWire([live]))
            let back = wire.flatMap { try? JSONDecoder().decode(TeamsWire.self, from: $0) }
            t.expectEqual(back?.teams.first, live)
        },

        TestCase("A timer in a role's file silences no absence: no timer starts it yet (D220)") { t in
            // product-engineering's QA asks for a wake every two hours.
            let check = TeamFormat.check(files: TeamCatalog.template("product-engineering")!.files)
            t.expectEqual(check.team?.role("qa")?.settings.wake, .timer)
            let problem = item("w1", .problem, role: "qa", minutes: 1)
            let live = TeamLive.make(folder: "/srv/shop", check: check, state: RegistroState(events: [RegistroEvent(at: problem.createdAt, .created(problem))]),
                                     ledgers: [:], work: .init(now: at(60)), now: at(60))
            t.expectEqual(live.absences.count, 1, "nobody will pick it up, and it is said: \(live.absences)")
            t.expectEqual(live.roles.first { $0.slug == "qa" }?.how, "suggested every 2 hours · per task, then ends", "what its file keeps stays on the wire, as a suggestion (G4)")
        },

        TestCase("What a role's file keeps is shown not active, every setting with its reason, and no value is lost (D220)") { t in
            let team = TeamCatalog.template("front-desk")!.team!
            var settings = team.roles[0].settings
            settings.permissions = .deny
            settings.host = .mac
            let kept = TeamStanding.kept(settings)
            t.expectEqual(kept.map(\.label), ["Agent", "When", "Runs", "Permissions", "Cap, tokens a week", "Where"])
            t.expectEqual(kept.map(\.value), ["Claude Code", "every 30 min", "Per task, then ends",
                                              "Settings' mode, deny instead of asking", "200k", "on the Mac"])
            settings.agent = .consult
            t.expectEqual(TeamStanding.kept(settings).map(\.value), ["Claude Code, no tools", "every 30 min", "Per task, then ends", "200k", "on the Mac"],
                          "a consult role runs no tools: no permissions shown (D224)")
            t.expect(TeamStanding.Inactive.allCases.allSatisfy { s in
                TeamStanding.Place.allCases.allSatisfy { s.sentence($0).hasPrefix(s.acts($0) ? "Enforced: " : "Not active yet: ") && s.reason($0).hasSuffix(".") }
            }, "a reason each; a cap lampd holds is said enforced (J5)")
            // The sheet's own round: read, shown, written again, read back the same.
            let template = TeamCatalog.template("product-engineering")!
            let back = TeamFormat.check(files: template.draft()!.files(slug: "product-engineering"), folder: "product-engineering").team
            t.expectEqual(back?.roles.map(\.settings), template.team?.roles.map(\.settings))
            t.expectEqual(back?.account, template.team?.account)
        },

        TestCase("A team of this Mac, which no lampd holds, is promised nothing a lampd does (D220)") { t in
            let place = TeamStanding.Place.of(host: nil)
            t.expectEqual(place, .thisMac)
            t.expectEqual(TeamStanding.Place.of(host: "devmachine"), .lampd)
            // What acts with a lampd says so there, and says here that nothing follows.
            let said = [RegistroRouting.Mode.org, .flat].map { TeamStanding.shape($0, place) }
                + [TeamStanding.roles(place), TeamStanding.conversation(place), TeamStanding.manager(place)]
                + TeamStanding.Inactive.allCases.map { $0.sentence(place) } + [NewProject.alwaysYoursHow(place)]
            for line in said + TeamStanding.how(place) + TeamStanding.ThisMac.allCases.map(\.sentence) {
                for promise in ["lampd runs", "lampd wakes", "lampd looks", "lampd's", "`executor`", "`teams`", "goes to the manager first", "go to the manager first",
                                "you are told", "your Inbox, ", "Run now"] {
                    t.expect(!line.contains(promise), "«\(promise)» on this Mac: \(line)")
                }
            }
            t.expect(TeamStanding.shape(.org, .lampd).contains("go to the manager first") && TeamStanding.conversation(.lampd).contains("items go to the conversation"), "and with a lampd it is said")
            t.expect(TeamStanding.Rule.allCases.allSatisfy { !$0.isSo(place) && $0.note(place) == "not here: no lampd holds this team" }, "no rule is ticked here")
            t.expectEqual(TeamStanding.Rule.allCases.filter { $0.isSo(.lampd) }, [.blocked, .reads, .propose], "and with a lampd, these")
            // A leaving role leaves nothing to anyone here.
            let old = TeamCatalog.template("core-exec-team")!.team!
            var draft = TeamDraft(old)
            draft.roles[draft.roles.firstIndex { $0.slug == "qa" }!].on = false
            let here = TeamChange(project: "shop", from: old, to: draft.package(slug: "core-exec-team"), items: false)
            t.expectEqual(here.lines, ["− QA leaves"])
            t.expectEqual(here.gone, [])
        },

        TestCase("A template says what of it has no effect: skills nobody has, skills nothing loads, tasks nothing starts") { t in
            func notes(_ slug: String) -> [String] { TeamStanding.templateNotes(TeamCatalog.template(slug)!.team!) }
            t.expectEqual(notes("core-exec-team"), [
                "Skills its roles name and nobody has: github-pr-workflow, issue-triage, qa-acceptance, task-planning. The names are written; no role gets them.",
                "1 starter task, 1 marked recurring: written as a file. Nothing starts it.",
            ])
            t.expectEqual(notes("content-machine"), [
                "Its own skill, written as a file: content-calendar. Nothing loads it into a role.",
                "1 starter task, 1 marked recurring: written as a file. Nothing starts it.",
            ])
            t.expectEqual(notes("front-desk"), [])
        },

        TestCase("The manager's badge: an agent lampd does not run is not said as if it did") { t in
            var live = TeamLive(project: "p", folder: "/p", name: "P", mode: .org, director: "lead", account: "default",
                                roles: [.init(slug: "lead", name: "Lead", agent: "opencode", how: ""), .init(slug: "qa", name: "QA", agent: "opencode", how: "")], at: at(0))
            t.expectEqual(live.roles.map { TeamStanding.badge($0, in: live) }, ["manager · opencode, not active yet", "opencode"])
            live.roles[0].agent = "claude"
            t.expectEqual(TeamStanding.badge(live.roles[0], in: live), "manager · Claude Code")
        },

        TestCase("The team as it runs: a folder that does not check says so, with no chart") { t in
            var f = TeamsSuite.files("front-desk")
            f[".lampboard.yaml"] = nil
            let live = TeamLive.make(folder: "/srv/front-desk", check: TeamFormat.check(files: f, folder: "front-desk"),
                                     state: RegistroState(), ledgers: [:], now: at(0))
            t.expect(live.roles.isEmpty, "no chart")
            t.expectEqual(live.problems, [".lampboard.yaml: is missing: it says the mode (flat or org), the director, and the account"])
        },

        TestCase("New project: CLAUDE.md's three lines and its rules; what stops Create") { t in
            var p = NewProject(name: "Shop Front", parent: "/srv/work/", purpose: "The shop's site", origin: "A client's brief",
                               audience: "The shop's customers", account: "work", budget: 2_000_000)
            t.expectEqual(p.folder, "/srv/work/shop-front")
            t.expect(p.problems.isEmpty, "\(p.problems)")
            let md = p.claudeMD
            t.expect(md.hasPrefix("# Shop Front\n\n- What it is: The shop's site\n- Where it comes from: A client's brief\n- Who it is for: The shop's customers\n"), md)
            t.expect(md.contains("- Agents decide alone: merge to main after green checks and the reviewer's pass; deploy previews.\n"), md)
            t.expect(md.hasSuffix("- Account: work.\n- Budget: 2 M tokens a week.\n"), "names and figures, no promise: \(md)")
            t.expect(!md.contains("- Goal:"), "no goal, no line")
            p.goal = "20 paying shops\nby March"
            t.expect(p.claudeMD.contains("- Who it is for: The shop's customers\n- Goal: 20 paying shops by March\n\n"), p.claudeMD)
            t.expectEqual(ProjectPage.charter(claudeMD: p.claudeMD).goal, "20 paying shops by March", "what the project's page shows")
            p.name = "!!"
            p.parent = "srv"
            p.fallback = "work"
            t.expectEqual(p.problems, ["The project needs a name with letters or digits.",
                                       "The folder goes in an absolute path, on this Mac or on the machine.",
                                       "The fallback is another account, or none."])
        },

        TestCase("New project: the team takes the sheet's account and budget, and its folder's slug") { t in
            var p = NewProject(name: "Shop", parent: "/srv", account: "work", budget: 900_000,
                               team: TeamCatalog.template("front-desk")!.draft())
            let files = p.teamFiles ?? [:]
            let team = TeamFormat.check(files: files, folder: "shop").team
            t.expectEqual(team?.account, "work")
            t.expectEqual(team?.budget, 900_000)
            t.expectEqual(team?.slug, "shop")
            p.team = nil
            t.expect(p.teamFiles == nil, "no team, no files")
            t.expect(p.plan.contains("No team: your conversations only. Add a team later from the project."), "\(p.plan)")
        },

        TestCase("New project: the machine's script makes the folder and its files, never over one that is there") { t in
            let base = temp()
            let p = NewProject(name: "shop", parent: base, purpose: "it's \"quoted\" and $HOME", git: false)
            try? FileManager.default.createDirectory(atPath: base + "/shop", withIntermediateDirectories: true)
            try? Data("mine".utf8).write(to: URL(fileURLWithPath: base + "/shop/.gitignore"))
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", p.script]
            let out = Pipe()
            process.standardOutput = out
            try? process.run()
            process.waitUntilExit()
            t.expectEqual(process.terminationStatus, 0)
            t.expectEqual(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self), "made\n")
            t.expectEqual(try? String(contentsOfFile: base + "/shop/CLAUDE.md", encoding: .utf8), p.claudeMD)
            t.expectEqual(try? String(contentsOfFile: base + "/shop/.gitignore", encoding: .utf8), "mine", "not overwritten")
            var g = p
            g.git = true
            g.remote = "example/shop"
            t.expect(g.script.contains("[ -d .git ] || git init -q"), g.script)
            t.expect(g.script.contains("git remote add origin 'git@github.com:example/shop.git'"), g.script)
            // The folder reaches lampd as one word, whatever it holds.
            let home = temp()
            try? FileManager.default.createDirectory(atPath: home + "/.local/bin", withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: home + "/.local/bin/lampd", contents: Data("#!/bin/sh\nprintf '%s|' \"$@\"\n".utf8),
                                           attributes: [.posixPermissions: 0o755])
            let run = Process()
            run.executableURL = URL(fileURLWithPath: "/bin/sh")
            run.arguments = ["-c", TeamFolder.applyScript(folder: "/srv/it's here")]
            run.environment = ["HOME": home, "PATH": "/usr/bin:/bin"]
            let said = Pipe()
            run.standardOutput = said
            try? run.run()
            run.waitUntilExit()
            t.expectEqual(String(decoding: said.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
                          "team|apply|--folder|/srv/it's here|--files|-|exit 0\n")
            t.expect(TeamFolder.applied("✓ Shop (shop): 1 role, flat, account default\nexit 0\n") == (true, "✓ Shop (shop): 1 role, flat, account default"), "passed")
            t.expect(TeamFolder.applied("✗ TEAM.md: is missing\nexit 1\n") == (false, "✗ TEAM.md: is missing"), "failed, said")
            t.expect(TeamFolder.applied("") == (false, "No answer from lampd."), "no answer is no pass")
        },

        TestCase("Attach: what was found in a folder, read only — git and its remote, CLAUDE.md, a team, a tracked .env") { t in
            let found = AttachFindings.parse("folder=1\ngit=1\nremote=git@example.com:me/shop.git\nbranch=main\nenvTracked=1\nteam=1\nagents=1\n",
                                             conversations: 2)
            t.expectEqual(found.map(\.text), [
                "Git repository · remote git@example.com:me/shop.git · branch main",
                "A .env file is tracked by git: keys may be in its history",
                "No CLAUDE.md: agents work here without the project's brief",
                "2 past conversations: each can be resumed from the project",
                "A team: TEAM.md is there; Attach registers it as its files say, and nothing starts",
                "An AGENTS.md of the project's own: not a team role, left alone",
                "The folder stays where it is: LampBoard never moves or renames it",
            ])
            t.expectEqual(found.map(\.mark), [.ok, .warn, .warn, .ok, .ok, .info, .info])
            t.expectEqual(AttachFindings.parse("folder=0\n", conversations: 0).map(\.mark), [.warn])
            // The script itself, on a folder with CLAUDE.md and no git.
            let folder = temp()
            try? Data("x".utf8).write(to: URL(fileURLWithPath: folder + "/CLAUDE.md"))
            let run = Process()
            run.executableURL = URL(fileURLWithPath: "/bin/sh")
            run.arguments = ["-c", AttachFindings.script(folder: folder)]
            let out = Pipe()
            run.standardOutput = out
            run.standardError = FileHandle.nullDevice
            try? run.run()
            run.waitUntilExit()
            let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            t.expect(said.contains("folder=1\n") && said.contains("claude=1\n") && !said.contains("team=1"), said)
        },

        TestCase("A role's pickers have one vocabulary, the mock's, in both forms (P41)") { t in
            t.expectEqual(TeamPickers.whens.map(\.label), ["When you ask", "Every 10 min", "Every hour", "Every 2 hours", "Every night"])
            t.expectEqual(TeamPickers.runs.map(\.label), ["Per task, then ends", "Keeps running in tmux", "Ends when its terminal closes"])
            t.expectEqual(TeamPickers.permissions(attended: false).map(\.label), ["Skip permissions", "Settings' mode, deny instead of asking"])
            t.expectEqual(TeamPickers.permissions(attended: true).map(\.label), ["Skip permissions", "Settings' mode", "Ask every time"])
            t.expectEqual(TeamPickers.permissions(attended: true).map(\.value), [.skip, .deny, .ask])
            t.expectEqual(TeamChange.runs(.tmux), "kept in tmux", "a sentence keeps its own words")
        },
    ])
}
