import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// `lampd team`: a folder checked from the disk, and the brake on a director's
/// wakes kept in its ledger; `lampd item` refusing a role proposal with a default.
enum TeamSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Tests/teams").path

    static func home() -> LampDPaths {
        let path = NSTemporaryDirectory() + "team-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: path + "/config", withIntermediateDirectories: true)
        return LampDPaths(home: path, stateDirectory: path + "/state", configDirectory: path + "/config", runtimeDirectory: path + "/run")
    }

    static func teams(_ p: LampDPaths, _ json: String) {
        _ = FileManager.default.createFile(atPath: p.teamsFile, contents: Data(json.utf8))
    }

    static func write(_ p: LampDPaths, _ args: [String], at: Date) {
        if case .wrote(let events, _) = RegistroCommand.voce(args, now: at, teams: TeamsConfig.load(p.teamsFile)) {
            try? RegistroStore(paths: p).append(events)
        }
    }

    static let suite = TestSuite("lampd: teams", [

        TestCase("team check: the five example folders pass, said in one line each with their roles") { t in
            for name in ["content-machine", "core-exec-team", "front-desk", "product-design", "product-engineering"] {
                let out = TeamCommand.check(folder: fixtures + "/" + name)
                t.expectEqual(out.code, 0, "\(name): \(out.text)")
            }
            let exec = TeamCommand.check(folder: fixtures + "/core-exec-team/")
            t.expectEqual(exec.text.split(separator: "\n").first.map(String.init),
                          "✓ Core Exec Team (core-exec-team): 3 roles, org chart, director ceo, account default")
            t.expect(exec.text.contains("  qa → cto: claude, wakes by task, runs as task, permissions deny, 600000 tokens a week"), exec.text)
        },

        TestCase("team check: a link, a missing sidecar and a bad role are each said, and the exit is 1") { t in
            let p = home()
            let team = p.home + "/my-team"
            try? FileManager.default.createDirectory(atPath: team + "/agents/lead", withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: team + "/TEAM.md", contents: Data(
                "---\nname: Mine\ndescription: d\nschema: agentcompanies/v1\nmanager: agents/lead/AGENTS.md\n---\n".utf8))
            _ = FileManager.default.createFile(atPath: team + "/agents/lead/AGENTS.md", contents: Data("---\nname: Lead\n---\n".utf8))
            try? FileManager.default.createSymbolicLink(atPath: team + "/agents/notes.md", withDestinationPath: "/etc/hostname")
            // The project's own files are not the team's: a link there is not judged.
            try? FileManager.default.createSymbolicLink(atPath: team + "/notes.md", withDestinationPath: "/etc/hostname")
            let out = TeamCommand.check(folder: team)
            t.expectEqual(out.code, 1)
            t.expectEqual(out.text.split(separator: "\n").map(String.init), [
                "✗ agents/notes.md: is a link: copy the file into the team folder",
                "✗ agents/lead/AGENTS.md: has no instructions: the text under the header is what the role reads",
                "✗ .lampboard.yaml: is missing: it says the mode (flat or org), the director, and the account",
                "3 problems in \(team)",
            ])
            t.expectEqual(TeamCommand.check(folder: p.home + "/nowhere").code, 1)
        },

        TestCase("team wake: nothing to do is skipped; a blocked item is gathered, then runs with its digest; a run holds the rest") { t in
            let p = home()
            teams(p, #"{"shop":{"mode":"org","director":"ceo","account":"default"}}"#)
            let first = TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: .timer, now: t0)
            t.expectEqual(first, .init(text: "skip no_work", code: 3))
            write(p, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", "Which staging?", "--id", "b1"], at: t0 + 10)
            let gathered = TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: .blocked, now: t0 + 20)
            t.expectEqual(gathered.code, 3)
            t.expect(gathered.text.hasPrefix("hold gathering until"), gathered.text)
            let run = TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: nil, now: t0 + 90)
            t.expectEqual(run.code, 0)
            let lines = run.text.split(separator: "\n").map(String.init)
            t.expectEqual(lines.first, "run digest")
            t.expect(lines.contains("- b1 qa: Which staging? [question]"), run.text)
            t.expect(TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: .digest, now: t0 + 100).text.hasPrefix("hold running"),
                     "a run is going")
        },

        TestCase("team done: the run's end; the same digest after it is no wake; every skip is in the log") { t in
            let p = home()
            teams(p, #"{"shop":{"mode":"org","director":"ceo","account":"default"}}"#)
            write(p, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", "Which staging?", "--id", "b1"], at: t0)
            _ = TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: .message, now: t0 + 5)
            t.expectEqual(TeamCommand.done(paths: p, project: "shop", role: nil, failed: false, progress: nil, now: t0 + 60),
                          .init(text: "ended, it moved nothing", code: 0))
            t.expectEqual(TeamCommand.done(paths: p, project: "shop", role: nil, failed: false, progress: nil, now: t0 + 61).code, 1,
                          "no run is going")
            t.expectEqual(TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: .timer, now: t0 + 600).text, "skip same_digest")
            let log = TeamCommand.log(paths: p, project: "shop", role: nil).text
            t.expect(log.contains("skip same_digest  (1 wake)"), log)
            t.expect(Self.ledgerFileIsPrivate(p), "the ledger is the owner's alone")
        },

        TestCase("team wake: a flat team has no director to wake, unless a role is named") { t in
            let p = home()
            teams(p, #"{"blog":{"mode":"flat","account":"default"}}"#)
            let out = TeamCommand.wake(paths: p, project: "blog", role: nil, trigger: .timer, now: t0)
            t.expectEqual(out, .init(text: "blog is a flat team: it has no director to wake (say --role)", code: 2))
            t.expectEqual(TeamCommand.wake(paths: p, project: "blog", role: "content-lead", trigger: .timer, now: t0).code, 3)
        },

        TestCase("item new: a role proposal never has a default; its payload is checked and kept (P13)") { t in
            let defaulted = RegistroCommand.voce(["new", "--kind", "role_proposal", "--project", "shop", "--title", "Add growth",
                                                  "--option", "add=Add", "--recommended", "add"], now: t0)
            t.expectEqual(defaulted, .failed("a role proposal has no default: nothing is recommended"))
            let json = #"{"role":"growth","name":"Growth","why":"Nobody follows up.","instructions":"Follow up.","tokens":300000}"#
            guard case .wrote(let events, _) = RegistroCommand.voce(["new", "--kind", "role_proposal", "--project", "shop",
                                                                     "--title", "Add growth", "--proposal", json], now: t0),
                  case .created(let item)? = events.first?.change else { return t.fail("not written") }
            t.expectEqual(item.proposal?.role, "growth")
            t.expectEqual(item.options.map(\.id), ["add", "not_now"])
            t.expect(item.recommended == nil, "no default")
            let bad = RegistroCommand.voce(["new", "--kind", "role_proposal", "--project", "shop", "--title", "Add",
                                            "--proposal", #"{"role":"Growth Team","name":"G","why":"w","instructions":"i","tokens":0}"#], now: t0)
            t.expectEqual(bad, .failed("--proposal: role \"Growth Team\" is not a lowercase slug (words joined by -); the budget is a number of tokens a week, above zero"))
        },

        // MARK: the Hub's sheets (§4.7): apply, and the team as it runs

        TestCase("team apply: a template written into a new folder, checked, and registered with its folder and roles") { t in
            let p = home()
            let folder = p.home + "/projects/shop"
            let draft = TeamCatalog.template("core-exec-team")!.draft()!
            let out = TeamCommand.apply(paths: p, folder: folder, change: .init(files: draft.files(slug: "shop")), now: t0)
            t.expectEqual(out.code, 0, out.text)
            t.expectEqual(out.text.split(separator: "\n").first.map(String.init),
                          "✓ Core Exec Team (shop): 3 roles, org chart, director ceo, account default")
            let entry = TeamsConfig.load(p.teamsFile).projects["shop"]
            t.expectEqual(entry?.folder, folder)
            t.expectEqual(entry?.roles, ["ceo", "cto", "qa"])
            t.expectEqual(entry?.director, "ceo")
            t.expectEqual(TeamCommand.check(folder: folder).code, 0, "lampd team check agrees")
            let files = TeamCommand.files(folder: folder)
            let read = try? JSONDecoder().decode([String: String].self, from: Data(files.text.utf8))
            t.expectEqual(read, draft.files(slug: "shop"), "team files gives back what apply wrote")
        },

        TestCase("team apply: a role that leaves passes its open items to the director, and its folder is kept aside") { t in
            let p = home()
            let folder = p.home + "/projects/shop"
            var draft = TeamCatalog.template("core-exec-team")!.draft()!
            _ = TeamCommand.apply(paths: p, folder: folder, change: .init(files: draft.files(slug: "shop")), now: t0)
            write(p, ["new", "--kind", "blocked", "--project", "shop", "--role", "qa", "--title", "Which staging?", "--waiting", "question"], at: t0)
            draft.roles[draft.roles.firstIndex { $0.slug == "qa" }!].on = false
            let out = TeamCommand.apply(paths: p, folder: folder, change: .init(files: draft.files(slug: "shop"), remove: ["qa"]),
                                        now: t0.addingTimeInterval(60))
            t.expectEqual(out.code, 0, out.text)
            t.expect(out.text.contains("passed on: shop/qa → ceo"), out.text)
            t.expectEqual(TeamsConfig.load(p.teamsFile).projects["shop"]?.roles, ["ceo", "cto"])
            t.expectEqual(RegistroStore(paths: p).state().all.first?.ownerGoneTo, "ceo")
            t.expect(!FileManager.default.fileExists(atPath: folder + "/agents/qa"), "qa left the folder")
            let kept = (try? FileManager.default.contentsOfDirectory(atPath: p.stateDirectory + "/removed-roles")) ?? []
            t.expectEqual(kept, ["shop-qa-\(Int(t0.timeIntervalSince1970) + 60)"])
            // Flat: the person inherits.
            draft.mode = .flat
            draft.roles[draft.roles.firstIndex { $0.slug == "cto" }!].on = false
            write(p, ["new", "--kind", "blocked", "--project", "shop", "--role", "cto", "--title", "Which host?", "--waiting", "question"], at: t0)
            let flat = TeamCommand.apply(paths: p, folder: folder, change: .init(files: draft.files(slug: "shop"), remove: ["cto"]), now: t0)
            t.expect(flat.text.contains("passed on: shop/cto → you"), flat.text)
        },

        TestCase("team apply: files that do not check write nothing; a relative folder is refused") { t in
            let p = home()
            let folder = p.home + "/projects/shop"
            var files = TeamDraft.blank(name: "shop").files(slug: "shop")
            files[".lampboard.yaml"] = "mode: tree\naccount: default\n"
            let out = TeamCommand.apply(paths: p, folder: folder, change: .init(files: files), now: t0)
            t.expectEqual(out.code, 1)
            t.expect(out.text.hasSuffix("nothing written in \(folder)"), out.text)
            t.expect(!FileManager.default.fileExists(atPath: folder), "no folder made")
            t.expect(!FileManager.default.fileExists(atPath: p.teamsFile), "no teams.json")
            t.expectEqual(TeamCommand.apply(paths: p, folder: "shop", change: nil, now: t0).code, 2)
        },

        TestCase("team check reads only the team's files: a project's README, AGENTS.md and .claude skills are its own") { t in
            let p = home()
            let folder = p.home + "/projects/shop"
            _ = TeamCommand.apply(paths: p, folder: folder, change: .init(files: TeamDraft.blank(name: "shop").files(slug: "shop")), now: t0)
            for (path, text) in ["AGENTS.md": "Codex reads me.", "README.md": "# shop", ".claude/skills/x/SKILL.md": "no header"] {
                let url = URL(fileURLWithPath: folder + "/" + path)
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Data(text.utf8).write(to: url)
            }
            t.expectEqual(TeamCommand.check(folder: folder).code, 0, TeamCommand.check(folder: folder).text)
        },

        TestCase("team live: each team with its folder, its proposals and its brake's log; the mac-link sends it when it changes") { t in
            let p = home()
            let folder = p.home + "/projects/shop"
            _ = TeamCommand.apply(paths: p, folder: folder, change: .init(files: TeamCatalog.template("core-exec-team")!.draft()!.files(slug: "shop")), now: t0)
            let json = #"{"role":"growth","name":"Growth","why":"Nobody follows up.","instructions":"Follow up.","tokens":300000,"reportsTo":"ceo"}"#
            write(p, ["new", "--kind", "role_proposal", "--project", "shop", "--role", "ceo", "--title", "Add growth", "--proposal", json], at: t0)
            _ = TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: .timer, now: t0)
            let live = TeamCommand.live(paths: p, now: t0)
            t.expectEqual(live.map(\.project), ["shop"])
            t.expectEqual(live.first?.folder, folder)
            t.expectEqual(live.first?.roles.map(\.slug), ["ceo", "cto", "qa"])
            t.expectEqual(live.first?.proposals.map(\.role), ["growth"])
            t.expectEqual(live.first?.brake.count, 1, "\(live.first?.brake ?? [])")
            t.expectEqual(TeamCommand.liveJSON(paths: p, now: t0).code, 0)
            var lines: [String] = []
            let client = MacLinkClient(paths: p) { lines.append($0); return true }
            let first = client.teamsDue(at: t0)
            t.expectEqual(first?.teams.count, 1)
            t.expect(client.teamsDue(at: t0.addingTimeInterval(5)) == nil, "unchanged: not sent again")
            t.expect(client.teamsDue(at: t0.addingTimeInterval(61)) != nil, "a minute on: sent again")
            let line = MacNodeLink.encode(NodeToMac(teams: first, at: t0)).flatMap { MacNodeLink.decode(NodeToMac.self, $0) }
            t.expectEqual(line?.teams, first)
        },

        TestCase("stop --project holds one team: its wakes and its guard; the others go on; the global STOP still wins") { t in
            let p = home()
            let shop = p.home + "/projects/shop", blog = p.home + "/projects/blog"
            for folder in [shop, blog] {
                _ = TeamCommand.apply(paths: p, folder: folder, change: .init(files: TeamCatalog.template("core-exec-team")!.draft()!.files(slug: (folder as NSString).lastPathComponent)), now: t0)
            }
            let switches = RegistroSwitches(paths: p)
            t.expectEqual(TeamCommand.act(paths: p, TeamAction(verb: .stop, project: "shop"), now: t0).code, 0)
            t.expect(switches.stopped(project: "shop"), "shop is stopped")
            t.expect(!switches.stopped(project: "blog"), "blog goes on")
            t.expect(!switches.stopped, "no global STOP")
            t.expect(switches.stopped(cwd: shop + "/src"), "the guard reads shop's STOP from inside its folder")
            t.expect(!switches.stopped(cwd: blog), "and not in blog")
            t.expect(TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: .message, now: t0).code != 0, "a wake of shop is held")
            t.expect(TeamCommand.act(paths: p, TeamAction(verb: .wake, project: "shop"), now: t0).code != 0, "Run now is held by shop's STOP")
            t.expectEqual(TeamCommand.act(paths: p, TeamAction(verb: .wake, project: "blog"), now: t0).code, 0, "blog's director wakes")
            let blogLedger = TeamCommand.Ledgers(paths: p).load().first { $0.key.hasPrefix("blog/") }?.value
            t.expectEqual(blogLedger?.pending.count, 1, "a wake waits for the round")
            t.expect(blogLedger?.running == nil, "never a run marked with no process behind it")
            t.expectEqual(TeamCommand.live(paths: p, now: t0).first { $0.project == "shop" }?.projectStopped, true, "the Mac is told")
            try? switches.setStopped(true)
            t.expect(switches.stopped(project: "blog"), "the global STOP wins")
            try? switches.setStopped(false)
            t.expectEqual(TeamCommand.act(paths: p, TeamAction(verb: .resume, project: "shop"), now: t0).code, 0)
            t.expect(!switches.stopped(project: "shop"), "resumed")
            t.expect(TeamAction(verb: .stop, project: "../x").problem != nil, "a path is not a project")
            t.expect(MacToNode(team: TeamAction(verb: .stop, project: "shop", role: "qa"), at: t0).problem != nil, "only a wake names a role")
            t.expect(MacToNode(team: TeamAction(verb: .wake, project: "shop", role: "qa"), at: t0).problem == nil, "a wake names its role")
        },

        TestCase("team live carries the director's conversation, so the project page puts it first") { t in
            let p = home()
            let folder = p.home + "/projects/shop"
            let files = TeamCatalog.template("core-exec-team")!.draft()!.files(slug: "shop")
            _ = TeamCommand.apply(paths: p, folder: folder, change: .init(files: files, directorSession: "conversation-7"), now: t0)
            t.expectEqual(TeamCommand.live(paths: p, now: t0).first?.directorSession, "conversation-7")
            let wire = (try? JSONEncoder().encode(TeamsWire(TeamCommand.live(paths: p, now: t0))))
                .flatMap { try? JSONDecoder().decode(TeamsWire.self, from: $0) }
            t.expectEqual(wire?.teams.first?.directorSession, "conversation-7", "it travels on the link")
            let old = #"{"teams":[{"project":"shop","folder":"/x","name":"Shop","mode":"org","account":"default","roles":[],"proposals":[],"brake":[],"absences":[],"problems":[],"at":0}]}"#
            t.expect((try? JSONDecoder().decode(TeamsWire.self, from: Data(old.utf8))) != nil, "a lampd without it still decodes")
        },
    ])

    static func ledgerFileIsPrivate(_ p: LampDPaths) -> Bool {
        let path = p.stateDirectory + "/team-wakes.json"
        guard let mode = (try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions] as? NSNumber else { return false }
        return mode.intValue & 0o077 == 0
    }
}
