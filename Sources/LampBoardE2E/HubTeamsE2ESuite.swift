import Foundation
import LampBoardCore
import TestKit

/// The teams in the Hub (§4.3, §4.7, §9) on an instance of their own, under a
/// fake home: the live team column, New project from a template, Add a team,
/// Change team with its diff and heir, and Attach with what it found. A
/// machine's `lampd` is stood in for by `.lampboard/test-teams.json`.
enum HubTeamsE2ESuite {

    static func suite(binaryURL: URL, port: UInt16) -> TestSuite {
        let app = AppUnderTest(binaryURL: binaryURL, port: port)
        app.headless = false
        let home = app.home.path
        let development = home + "/Development"
        // Outside the fake home's temporary folder, where conversations are not listed, as the Hub's own suite does.
        let shop = "/tmp/lbteams-e2e-\(app.home.lastPathComponent)/shop"
        let domain = "com.lampboard.app.test.\(app.home.lastPathComponent)"

        let growing = (shop as NSString).deletingLastPathComponent + "/grow"
        let sevenFolder = (shop as NSString).deletingLastPathComponent + "/seven"
        let sevenIds = (1...7).map { "7777777\($0)-4444-4444-8444-444444444444" }
        var sleepers: [Process] = []

        app.beforeLaunch = { _ in
            // Seven conversations of one project, alive and at rest: their files, no hook.
            try? FileManager.default.createDirectory(atPath: sevenFolder, withIntermediateDirectories: true)
            for (n, id) in sevenIds.enumerated() {
                let sleeper = Process()
                sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
                sleeper.arguments = ["600"]
                try? sleeper.run()
                sleepers.append(sleeper)
                app.writeTranscript(sessionId: id, cwd: sevenFolder, title: "Conversation \(n + 1)")
                app.writeLiveSession(sessionId: id, cwd: sevenFolder, entrypoint: "cli", pid: sleeper.processIdentifier)
            }
            try? FileManager.default.createDirectory(atPath: home + "/.lampboard", withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(atPath: development, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(atPath: shop, withIntermediateDirectories: true)
            try? TeamFolder.write(TeamDraft.blank(name: "grow").files(slug: "grow"), to: growing)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(TeamsWire([liveShop(folder: shop), seven(folder: (shop as NSString).deletingLastPathComponent + "/seven"), grow(folder: growing)])) {
                try? data.write(to: URL(fileURLWithPath: home + "/.lampboard/test-teams.json"))
            }
        }

        func ready() -> Bool {
            if app.isRunning { return true }
            let defaults = UserDefaults(suiteName: domain)
            defaults?.removePersistentDomain(forName: domain)
            // The conversations of a terminal shown, as the project page's case needs them.
            defaults?.set(true, forKey: "terminal.sessions")
            defaults?.synchronize()
            guard (try? app.start()) != nil else { return false }
            // The Hub, opened on its Inbox row: there is no session here.
            return wait(10) { app.raw(method: "POST", path: AppConfig.hubOpenPath, body: #"{"session":"inbox"}"#).status == 204 }
        }

        func wish(_ object: [String: Any]) -> Int {
            let body = (try? JSONSerialization.data(withJSONObject: object)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            return app.raw(method: "POST", path: AppConfig.hubFilesPath, body: body).status
        }

        func report() -> [String: Any] {
            let body = app.raw(method: "GET", path: AppConfig.hubPath).body
            return (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]) ?? [:]
        }

        func teams() -> [String: Any] { report()["teams"] as? [String: Any] ?? [:] }
        func column() -> [String: Any] { teams()["column"] as? [String: Any] ?? [:] }

        func entry(_ project: String) -> [String: Any] {
            let data = FileManager.default.contents(atPath: home + "/.lampboard/teams.json") ?? Data()
            return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?[project] as? [String: Any] ?? [:]
        }

        return TestSuite("E2E · the Hub's teams", [

            TestCase("the team column draws the team as it runs: the chart, each role's state, the proposals, the absences, the brake") { a in
                guard ready() else { return a.fail("the instance did not come up") }
                a.expectEqual(wish(["teamColumn": ["root": shop]]), 204)
                a.expect(wait(8) { (column()["roles"] as? [String])?.count == 3 }, "\(teams())")
                let c = column()
                a.expectEqual(report()["lastColumn"] as? String, "team")
                a.expectEqual(report()["lastShown"] as? Bool, true)
                a.expectEqual(c["from"] as? String, "test")
                a.expectEqual(c["header"] as? String, "Team · org chart · live")
                a.expectEqual(c["roles"] as? [String], [
                    "CEO [manager · Claude Code] working · Weekly priorities · lampd wakes it on a class change, if set to · cap 400k tokens a week",
                    "  CTO [opencode] needs you · Which staging host? · nothing starts it by itself yet · reports to CEO · 1.2 M tokens this week · cap 1.5 M tokens a week",
                    "    QA [Claude Code] resting · nothing starts it by itself yet · reports to CTO · cap 600k tokens a week",
                ])
                a.expectEqual(c["proposals"] as? [String], ["growth"])
                a.expectEqual(c["absences"] as? [String], ["Release notes (qa): blocked, and nothing says why"])
                a.expectEqual(c["brake"] as? [String], ["14:02 · ceo · skip same_digest", "13:40 · ceo · hold min_interval"])
            },

            TestCase("New project from a template, into the fake home: the folder, CLAUDE.md, git, the team checked, teams.json, Projects") { a in
                guard ready() else { return a.fail("no instance") }
                a.expectEqual(wish(["teamPage": "newProject"]), 204)
                a.expect(wait(4) { teams()["page"] as? String == "newProject" }, "the page is at the centre: \(teams())")
                a.expectEqual(wish(["createProject": ["name": "Atlas Shop", "parent": development, "purpose": "The shop's site",
                                                      "template": "product-engineering", "git": true, "goal": "Ten shops"]]), 204)
                let folder = development + "/atlas-shop"
                a.expect(wait(10) { (teams()["result"] as? String)?.hasPrefix("Created") == true }, "\(teams())")
                a.expect(teams()["page"] is NSNull, "the page closes")
                let check = TeamFolder.check(folder: folder)
                a.expect(check.isValid, "the folder checks: \(check.problems)")
                a.expectEqual(check.team?.roles.map(\.slug), ["cto", "qa", "senior-coder"])
                a.expectEqual(check.team?.budget, nil, "no control sets one")
                a.expect(FileManager.default.fileExists(atPath: folder + "/.git"), "a git repository")
                let md = (try? String(contentsOfFile: folder + "/CLAUDE.md", encoding: .utf8)) ?? ""
                a.expect(md.hasPrefix("# Atlas Shop\n\n- What it is: The shop's site\n"), md)
                a.expect(md.contains("\n- Goal: Ten shops\n"), md)
                // What a template asks for and nothing reads yet stays in its file, word for word (D220).
                a.expectEqual(check.team?.role("qa")?.settings.every, 120)
                // A ready-made team brings no skipped permissions (J3): its coder is denied, as a role with none said is.
                a.expectEqual(check.team?.role("senior-coder")?.settings.permissions, .deny)
                a.expectEqual(wish(["projectPage": ["root": folder]]), 204)
                a.expect(wait(6) { (teams()["project"] as? [String: Any])?["goal"] as? String == "Ten shops" }, "the page shows the goal: \(teams()["project"] ?? "")")
                a.expectEqual((teams()["project"] as? [String: Any])?["teamHeading"] as? String, "Team · org chart · from its files")
                a.expectEqual(wish(["teamColumn": ["root": folder]]), 204)
                a.expectEqual(entry("atlas-shop")["folder"] as? String, folder)
                a.expectEqual(entry("atlas-shop")["roles"] as? [String], ["cto", "qa", "senior-coder"])
                a.expect((report()["projects"] as? [String] ?? []).contains("+atlas-shop"), "in Projects: \(report()["projects"] ?? "")")
                a.expect(wait(6) { (column()["roles"] as? [String])?.count == 3 }, "its column shows its team: \(column())")
                // A team of this Mac, which no lampd holds: nothing a lampd does is promised.
                a.expectEqual(wish(["teamHow": ["root": folder]]), 204)
                a.expect(wait(4) { (teams()["how"] as? [String])?.isEmpty == false }, "\(teams())")
                let how = teams()["how"] as? [String] ?? []
                a.expectEqual(how.filter { $0.hasPrefix("[x]") }, [], "no rule is ticked")
                a.expect(how.first?.hasPrefix("No lampd holds this team") == true, "\(how)")
                a.expectEqual(wish(["projectPage": ["root": folder]]), 204)
                a.expect(wait(4) { (teams()["project"] as? [String: Any])?["rules"] != nil }, "\(teams())")
                let news = ((teams()["project"] as? [String: Any])?["rules"] as? [[String]])?.last ?? []
                a.expect(news.last?.contains("nothing of it comes to the Inbox") == true, "\(news)")
                a.expectEqual(column()["from"] as? String, "this Mac")
                a.expectEqual(wish(["teamPage": "none"]), 204)
            },

            TestCase("New project refuses what cannot be made, and writes nothing") { a in
                guard ready() else { return a.fail("no instance") }
                a.expectEqual(wish(["createProject": ["name": "!!", "parent": "relative", "template": "blank"]]), 204)
                a.expect(wait(6) { (teams()["result"] as? String)?.contains("needs a name") == true }, "\(teams())")
                a.expect(!FileManager.default.fileExists(atPath: home + "/relative"), "nothing made")
            },

            TestCase("Add a team to a project with none: blank, Org chart, a conversation made the manager") { a in
                guard ready() else { return a.fail("no instance") }
                let blog = development + "/blog"
                try? FileManager.default.createDirectory(atPath: blog, withIntermediateDirectories: true)
                a.expectEqual(wish(["addProject": ["path": blog]]), 204)
                a.expectEqual(wish(["teamPage": ["add": blog]]), 204)
                a.expect(wait(4) { teams()["page"] as? String == "addTeam:" + blog }, "\(teams())")
                a.expectEqual(wish(["applyTeam": ["root": blog, "template": "blank", "mode": "org", "director": "lead",
                                                  "add": ["Writer"], "directorSession": "conversation-1"]]), 204)
                a.expect(wait(8) { entry("blog")["mode"] as? String == "org" }, "teams.json: \(entry("blog"))")
                a.expectEqual(entry("blog")["director"] as? String, "lead")
                a.expectEqual(entry("blog")["directorSession"] as? String, "conversation-1", "the conversation the manager's items go to")
                let team = TeamFolder.check(folder: blog).team
                a.expectEqual(team?.role("writer")?.reportsTo, "lead")
            },

            TestCase("Change team: the diff, a leaving role's heir, its folder kept aside, teams.json told") { a in
                guard ready() else { return a.fail("no instance") }
                let folder = development + "/atlas-shop"
                guard TeamFolder.hasTeam(folder) else { return a.fail("needs the project New project made") }
                // Kept values a person wrote by hand: the sheet's write carries them.
                let sidecar = folder + "/.lampboard.yaml"
                let before = (try? String(contentsOfFile: sidecar, encoding: .utf8)) ?? ""
                let mine = "# mine, by hand\n" + before.replacingOccurrences(of: "account: default\n", with: "account: studio\nbudget: 3000000\n")
                try? mine.write(toFile: sidecar, atomically: true, encoding: .utf8)
                // A skill with a script to run and a picture, and keys and comments of the person's own (D223).
                let script = folder + "/skills/till/scripts/ring.sh", logo = folder + "/skills/till/assets/logo.png"
                for path in [script, logo] {
                    try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                }
                let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0xFF, 0xD8])
                try? png.write(to: URL(fileURLWithPath: logo))
                try? Data("#!/bin/sh\necho ring\n".utf8).write(to: URL(fileURLWithPath: script))
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script)
                try? "---\nname: till\ndescription: The till.\nauthor: alex\n---\n\nRing it.\n".write(toFile: folder + "/skills/till/SKILL.md", atomically: true, encoding: .utf8)
                a.expectEqual(wish(["teamPage": ["change": folder]]), 204)
                a.expect(wait(4) { teams()["page"] as? String == "changeTeam:" + folder }, "\(teams())")
                a.expectEqual(wish(["applyTeam": ["root": folder, "off": ["qa"], "add": ["Growth"]]]), 204)
                a.expect(wait(8) { (entry("atlas-shop")["roles"] as? [String]) == ["cto", "growth", "senior-coder"] }, "\(entry("atlas-shop"))")
                let t = teams()
                a.expectEqual(t["diff"] as? [String], ["+ Growth joins", "− QA leaves"], "this Mac keeps no items to pass on")
                a.expectEqual(t["heir"] as? String, "cto")
                a.expectEqual(t["gone"] as? [String], [])
                a.expectEqual(TeamFolder.check(folder: folder).team?.budget, 3_000_000, "kept")
                a.expectEqual(TeamFolder.check(folder: folder).team?.account, "studio", "kept")
                a.expectEqual(TeamFolder.check(folder: folder).team?.role("senior-coder")?.settings.tokens, 2_000_000, "kept")
                a.expect(!FileManager.default.fileExists(atPath: folder + "/agents/qa"), "qa left the folder")
                let kept = (try? FileManager.default.contentsOfDirectory(atPath: home + "/.lampboard/removed-roles")) ?? []
                a.expect(kept.contains { $0.hasPrefix("atlas-shop-qa-") }, "kept aside, not deleted: \(kept)")
                a.expect(TeamFolder.check(folder: folder).isValid, "\(TeamFolder.check(folder: folder).problems)")
                a.expectEqual(try? Data(contentsOf: URL(fileURLWithPath: logo)), png, "the picture, byte for byte")
                a.expectEqual(try? String(contentsOfFile: script, encoding: .utf8), "#!/bin/sh\necho ring\n", "the script")
                a.expectEqual((try? FileManager.default.attributesOfItem(atPath: script))?[.posixPermissions] as? Int, 0o755, "still one to run")
                a.expect((try? String(contentsOfFile: folder + "/skills/till/SKILL.md", encoding: .utf8))?.contains("author: alex\n") == true, "a skill's own key")
                a.expect((try? String(contentsOfFile: sidecar, encoding: .utf8))?.hasPrefix("# mine, by hand\n") == true, "a comment")
                a.expect((try? String(contentsOfFile: folder + "/TEAM.md", encoding: .utf8))?.contains("tags:\n") == true, "and the template's own tags")
            },

            TestCase("Attach: what LampBoard found in a folder that exists, then attached as it is") { a in
                guard ready() else { return a.fail("no instance") }
                let legacy = development + "/legacy"
                try? FileManager.default.createDirectory(atPath: legacy, withIntermediateDirectories: true)
                try? "# legacy\n".write(toFile: legacy + "/CLAUDE.md", atomically: true, encoding: .utf8)
                let git = Process()
                git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                git.arguments = ["-C", legacy, "init", "-q", "-b", "main"]
                try? git.run()
                git.waitUntilExit()
                a.expectEqual(wish(["teamPage": "attach"]), 204)
                a.expect(wait(4) { teams()["page"] as? String == "attach" }, "\(teams())")
                a.expectEqual(wish(["attachLook": ["path": legacy]]), 204)
                a.expect(wait(8) { teams()["found"] != nil }, "\(teams())")
                a.expectEqual(teams()["found"] as? [String], [
                    "ok Git repository · no remote · branch main",
                    "ok CLAUDE.md present",
                    "info No past conversations",
                    "info No team yet: no TEAM.md. Add one after attaching, or never",
                    "info The folder stays where it is: LampBoard never moves or renames it",
                ])
                a.expectEqual(wish(["addProject": ["path": legacy]]), 204)
                a.expect((report()["projects"] as? [String] ?? []).contains("+legacy"), "\(report()["projects"] ?? "")")
            },

            TestCase("a click on a project opens its page: the team as an org chart, the director on top and first among its conversations") { a in
                guard ready() else { return a.fail("no instance") }
                let director = "dddddddd-4444-4444-8444-444444444444", mine = "eeeeeeee-5555-4555-8555-555555555555"
                // The director's conversation first, the person's after it: the more recent one would come first.
                var sleepers: [Process] = []
                defer { sleepers.forEach { $0.terminate() } }
                for id in [director, mine] {
                    let sleeper = Process()
                    sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
                    sleeper.arguments = ["120"]
                    try? sleeper.run()
                    sleepers.append(sleeper)
                    app.writeLiveSession(sessionId: id, cwd: shop, entrypoint: "cli", pid: sleeper.processIdentifier)
                    let status = app.sendHook(HookPayloads.sessionStart(sessionId: id, cwd: shop)
                        .merging(["transcript_path": home + "/.claude/projects/e2e/\(id).jsonl"]) { _, new in new }, entrypoint: "cli")
                    a.expect(status < 300, "the hook went in: \(status)")
                    app.sendHook(HookPayloads.userPromptSubmit(sessionId: id, cwd: shop)
                        .merging(["transcript_path": home + "/.claude/projects/e2e/\(id).jsonl"]) { _, new in new }, entrypoint: "cli")
                    Thread.sleep(forTimeInterval: 0.4)
                }
                a.expect(wait(6) { (report()["projectRows"] as? [[String: Any]])?.contains { $0["name"] as? String == "shop" } == true },
                         "the project's row: \((report()["projectRows"] as? [[String: Any]])?.map { $0["name"] ?? "" } ?? []) · sessions \(app.sessions()?.sessions.count ?? -1) · \(String(describing: app.sessions()?.sessions.first))")
                a.expectEqual(wish(["projectPage": ["root": shop]]), 204)
                a.expect(wait(6) { teams()["page"] as? String == "project:" + shop }, "the page at the centre: \(teams())")
                let page = teams()["project"] as? [String: Any] ?? [:]
                a.expectEqual(page["teamHeading"] as? String, "Team · org chart · live")
                a.expectEqual((page["meta"] as? [String])?.prefix(3).map { $0 }, ["This Mac", "Org chart", "account default"])
                let tree = page["tree"] as? [String] ?? []
                a.expectEqual(tree.first, "You: nothing needs you here")
                a.expect(tree.contains("  shop [your conversation]"), "the person's conversation under You: \(tree)")
                let nodes = page["nodes"] as? [[String: Any]] ?? []
                a.expectEqual(nodes.map { $0["name"] as? String ?? "" }, ["CEO", "CTO", "QA"], "the director on top")
                a.expectEqual(nodes.map { $0["level"] as? Int ?? 0 }, [1, 2, 3])
                a.expectEqual(nodes.first?["badge"] as? String, "manager · Claude Code")
                a.expectEqual(nodes.first?["session"] as? String, director, "the director's node is its conversation")
                a.expectEqual(page["rules"].map { ($0 as? [[String]] ?? []).map(\.[0]) },
                              ["Account", "Agents decide alone", "Always yours", "Weekly budget", "Its news comes"])
                let rows = report()["projectRows"] as? [[String: Any]] ?? []
                a.expectEqual(rows.first { $0["name"] as? String == "shop" }?["selected"] as? Bool, true, "its row is the selected one")
                a.expectEqual(wish(["openProject": ["root": shop]]), 204)
                a.expect(wait(4) {
                    let shopRow = (report()["projectRows"] as? [[String: Any]])?.first { $0["name"] as? String == "shop" }
                    return (shopRow?["children"] as? [[String: Any]])?.map { $0["id"] as? String ?? "" } == [director, mine]
                }, "the director's conversation first: \(report()["projectRows"] ?? "")")
                // «How it works», a role at rest's last run, and the inline «+ Add role».
                a.expectEqual(wish(["teamHow": ["root": shop]]), 204)
                a.expect(wait(4) { teams()["page"] as? String == "teamHow:" + shop }, "\(teams())")
                a.expectEqual((teams()["how"] as? [String])?.filter { $0.hasPrefix("[x]") }.count, 3, "three rules are so with a lampd: \(teams()["how"] ?? "")")
                a.expect((teams()["measured"] as? String)?.contains("Measured on shop: nothing yet.") == true, "the measure, the team's own: \(teams()["measured"] ?? "")")
                a.expectEqual(wish(["roleRun": ["root": shop, "role": "qa"]]), 204)
                a.expect(wait(4) { teams()["page"] as? String == "roleRun:" + shop + "#qa" }, "\(teams())")
                // Stop this team and Run now go to the team's machine (here «test», not connected).
                a.expectEqual(wish(["teamAct": ["root": shop, "verb": "stop"]]), 204)
                a.expect(wait(4) { teams()["lastAction"] as? String == "stop shop" }, "\(teams())")
                a.expectEqual(wish(["teamAct": ["root": shop, "verb": "wake", "role": "qa"]]), 204)
                a.expect(wait(4) { teams()["lastAction"] as? String == "wake shop/qa" }, "\(teams())")
                a.expect((teams()["result"] as? String)?.contains("test") == true, "said where it went: \(teams())")
                // A team added paused: its page offers «Resume all», which sends roles_resume with no role, and goes.
                a.expectEqual(wish(["addedPaused": ["root": shop]]), 204)
                a.expect(wait(4) { (teams()["addedPaused"] as? [String])?.contains(shop) == true }, "\(teams())")
                a.expectEqual(wish(["resumeAll": ["root": shop]]), 204)
                a.expect(wait(4) { teams()["lastAction"] as? String == "roles_resume shop" }, "\(teams())")
                // Sent, the note goes; not sent (the machine away), it stays to be pressed again.
                let said = teams()["result"] as? String ?? ""
                if said.contains("is not connected") {
                    a.expectEqual(teams()["addedPaused"] as? [String], [shop], "not sent, the note stays")
                } else {
                    a.expectEqual(said, "Sent to test: resume every role you paused.")
                    a.expectEqual(teams()["addedPaused"] as? [String], [], "sent, the note goes")
                }
                a.expectEqual(wish(["teamPage": "none"]), 204)
                let atlas = development + "/atlas-shop"
                if TeamFolder.hasTeam(atlas) {
                    a.expectEqual(wish(["addRole": ["root": atlas, "name": "Clip editor"]]), 204)
                    a.expect(wait(8) { TeamFolder.check(folder: atlas).team?.role("clip-editor") != nil }, "\(teams())")
                    let added = TeamFolder.check(folder: atlas).team?.role("clip-editor")
                    let team = TeamFolder.check(folder: atlas).team
                    a.expectEqual(added?.reportsTo, team?.director ?? team?.manager, "under the director")
                    a.expectEqual(added?.settings, RoleSettings(), "with a team file's defaults")
                    a.expectEqual(team?.role("senior-coder")?.settings.permissions, .deny, "the others' settings as they were (J3)")
                }
                a.expectEqual(wish(["teamPage": "none"]), 204)
            },

            TestCase("a proposed role: the answer alone goes to its machine, which writes the role; the Mac writes none, and says what did not go (D234)") { a in
                guard ready() else { return a.fail("no instance") }
                func sent() -> [String] { (teams()["crew"] as? [String: Any])?["sent"] as? [String] ?? [] }
                a.expectEqual(wish(["answerProposal": ["root": growing, "item": "p2", "add": true]]), 204)
                a.expect(wait(6) { teams()["lastAnswer"] as? String == "p2 add" }, "\(teams())")
                // The answer alone leaves, whole, as it goes down `lampd mac-link` (the machine «test»
                // takes it under a fake home); the Mac writes no role.
                a.expect(wait(6) { sent().contains { $0.contains("\"p2\"") && $0.contains("\"add\"") && $0.contains("\"answer\"") } }, "\(sent())")
                a.expect(TeamFolder.check(folder: growing).team != nil && TeamFolder.check(folder: growing).team?.role("growth") == nil, "\(TeamFolder.check(folder: growing).problems)")
                // Its machine gone: what did not go is said, and still no role is in the folder.
                a.expectEqual(wish(["crew": ["offline": true]]), 204)
                let before = sent().count
                a.expectEqual(wish(["answerProposal": ["root": growing, "item": "p2", "add": true]]), 204)
                a.expect(wait(6) { (teams()["result"] as? String)?.hasPrefix("Not sent:") == true }, "\(teams())")
                a.expectEqual(sent().count, before, "nothing went")
                a.expect(TeamFolder.check(folder: growing).team?.role("growth") == nil, "the Mac wrote no role")
                a.expectEqual(wish(["crew": ["offline": false]]), 204)
                a.expectEqual(wish(["answerProposal": ["root": shop, "item": "p1", "add": false]]), 204)
                a.expect(wait(6) { teams()["lastAnswer"] as? String == "p1 not_now" }, "\(teams())")
            },

            TestCase("a project of seven conversations, six at rest: every one is under it, the director first, none behind a cap") { a in
                guard ready() else { return a.fail("no instance") }
                // Found at launch from their files alone, as conversations at rest are (`beforeLaunch`).
                // One works; the others, the director among them, rest.
                app.sendHook(HookPayloads.userPromptSubmit(sessionId: sevenIds[0], cwd: sevenFolder), entrypoint: "cli")
                func row() -> [String: Any]? { (report()["projectRows"] as? [[String: Any]])?.first { $0["name"] as? String == "seven" } }
                a.expect(wait(8) { row() != nil }, "\(report()["projectRows"] ?? "")")
                a.expectEqual(wish(["openProject": ["root": sevenFolder]]), 204)
                a.expect(wait(6) { (row()?["children"] as? [[String: Any]])?.count == 7 }, "\(row() ?? [:])")
                let children = (row()?["children"] as? [[String: Any]] ?? []).map { $0["id"] as? String ?? "" }
                a.expectEqual(Set(children), Set(sevenIds), "each of them")
                a.expectEqual(children.first, sevenIds[6], "the director, at rest and the last of them, is first")
                let resting = (row()?["children"] as? [[String: Any]] ?? []).filter { $0["lamp"] as? String == "idle" }.count
                a.expectEqual(resting, 6, "six at rest: what the panel's cap of six would cut")
            },

            TestCase("the column says on hover what the panel's rows say: each project's card, each conversation's, the list's own") { a in
                guard ready() else { return a.fail("no instance") }
                app.sendHook(HookPayloads.userPromptSubmit(sessionId: sevenIds[0], cwd: sevenFolder), entrypoint: "cli")
                func row() -> [String: Any]? { (report()["projectRows"] as? [[String: Any]])?.first { $0["name"] as? String == "seven" } }
                a.expect(wait(8) { row() != nil }, "\(report()["projectRows"] ?? "")")
                a.expectEqual(wish(["openProject": ["root": sevenFolder]]), 204)
                func tips() -> [String] { report()["tooltips"] as? [String] ?? [] }
                a.expect(wait(6) { tips().filter { $0.hasPrefix("Conversation ") }.count == 7 }, "a card for each conversation: \(tips())")
                let project = tips().first { $0.hasPrefix("seven\n") } ?? ""
                a.expect(project.contains("org chart, director Director") && project.contains("7 live: 1 working, 6 silent"), "the project's card: \(project)")
                a.expect(project.contains("Click: the project page") && project.contains("⌥ without reading it · ⇧ its folder"), "and its keys: \(project)")
                a.expect(tips().contains { $0.hasPrefix("New session, new project or attach a project") }, "«+ Add»: \(tips())")
                a.expect(tips().contains("Click to fold the projects"), "the list's label")
                a.expect(tips().contains { $0.hasPrefix("This Mac") }, "the machine's letter")
            },

            TestCase("closing the instance leaves nothing behind") { a in
                app.stop()
                sleepers.forEach { $0.terminate() }
                UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain)
                try? FileManager.default.removeItem(atPath: (shop as NSString).deletingLastPathComponent)
                a.expect(!app.isRunning, "stopped")
            },
        ])
    }

    /// A flat team with a role proposed.
    static func grow(folder: String) -> TeamLive {
        TeamLive(project: "grow", folder: folder, name: "grow", mode: .flat, account: "default",
                 roles: [.init(slug: "lead", name: "Lead", agent: "claude", how: "wakes by task · per task, then ends")],
                 proposals: [.init(item: "p2", role: "growth", name: "Growth", why: "Nobody follows up.", tokens: 300_000,
                                   instructions: "You follow up.", agent: "claude")],
                 at: Date(timeIntervalSince1970: 1_900_000_000))
    }

    /// A team whose director's conversation is the last of seven.
    static func seven(folder: String) -> TeamLive {
        TeamLive(project: "seven", folder: folder, name: "Seven", mode: .org, director: "director", account: "default",
                 roles: [.init(slug: "director", name: "Director", agent: "claude", how: "wakes by task · kept in tmux")],
                 at: Date(timeIntervalSince1970: 1_900_000_000), directorSession: "77777777-4444-4444-8444-444444444444")
    }

    /// A team as a machine's `lampd` would send it: an org chart of three, one
    /// working, one waiting on the person, one resting; a role proposed; an
    /// absence; the brake's log.
    static func liveShop(folder: String) -> TeamLive {
        TeamLive(project: "shop", folder: folder, name: "Shop", mode: .org, director: "ceo", account: "default", roles: [
            .init(slug: "ceo", name: "CEO", agent: "claude", how: "wakes by task · per task, then ends", tokens: 400_000, state: .working,
                  doing: "Weekly priorities"),
            .init(slug: "cto", name: "CTO", reportsTo: "ceo", agent: "opencode", how: "wakes by task · kept in tmux", tokens: 1_500_000,
                  weekTokens: 1_200_000, state: .needsYou, doing: "Which staging host?"),
            .init(slug: "qa", name: "QA", reportsTo: "cto", agent: "claude", how: "every 2 hours · per task, then ends", tokens: 600_000),
        ], proposals: [
            .init(item: "p1", role: "growth", name: "Growth", why: "Nobody follows up on the trial sign-ups.", tokens: 300_000,
                  estimatedTokens: 120_000, reportsTo: "ceo", instructions: "You follow up on each sign-up within a day.", agent: "claude", by: "ceo"),
        ], brake: ["14:02 · ceo · skip same_digest", "13:40 · ceo · hold min_interval"],
        absences: ["Release notes (qa): blocked, and nothing says why"], at: Date(timeIntervalSince1970: 1_900_000_000),
        directorSession: "dddddddd-4444-4444-8444-444444444444")
    }

    private static func wait(_ seconds: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return condition()
    }
}
