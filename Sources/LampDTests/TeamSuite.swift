import Foundation
@testable import LampBoardCore
@testable import LampDKit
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
            t.expect(exec.text.contains("Checked and kept, not active yet: agent, wake, every, runs, permissions, tokens, host, account and budget."), exec.text)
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
            t.expectEqual(lines.first, "run item_blocked (2 wakes in one)")
            t.expect(lines.contains("- b1 qa: Which staging? [question]"), run.text)
            t.expect(TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: .digest, now: t0 + 100).text.hasPrefix("hold running"),
                     "a run is going")
        },

        TestCase("team done: the run's end; what that run read is no wake again; every skip is in the log") { t in
            let p = home()
            teams(p, #"{"shop":{"mode":"org","director":"ceo","account":"default"}}"#)
            write(p, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", "Which staging?", "--id", "b1"], at: t0)
            t.expectEqual(TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: .message, now: t0 + 5).code, 0, "the person's passes at once")
            t.expectEqual(TeamCommand.done(paths: p, project: "shop", role: nil, failed: false, progress: nil, now: t0 + 60),
                          .init(text: "ended, it moved nothing", code: 0))
            t.expectEqual(TeamCommand.done(paths: p, project: "shop", role: nil, failed: false, progress: nil, now: t0 + 61).code, 1,
                          "no run is going")
            t.expectEqual(TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: .timer, now: t0 + 600).text, "skip no_work")
            let log = TeamCommand.log(paths: p, project: "shop", role: nil).text
            t.expect(log.contains("skip no_work  (1 wake)"), log)
            let mode = (try? FileManager.default.attributesOfItem(atPath: p.stateDirectory + "/engine.db"))?[.posixPermissions] as? NSNumber
            t.expectEqual(mode.map { $0.intValue & 0o077 }, 0, "the wakes are the owner's alone")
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

        TestCase("J3: team live says whether its roles start by themselves, as lampd runs them: the column reads it") { t in
            let p = home()
            let folder = p.home + "/projects/shop"
            _ = TeamCommand.apply(paths: p, folder: folder, change: .init(files: TeamCatalog.template("core-exec-team")!.draft()!.files(slug: "shop")), now: t0)
            ExecutorSuite.config(p, #"{"executor":true,"registro":true,"teams":["shop"]}"#)
            _ = TeamCommand.roles(paths: p, project: "shop", word: RoleSwitch.on, by: "person", now: t0)
            guard let on = TeamCommand.live(paths: p, now: t0).first else { return t.fail("no team") }
            t.expectEqual(on.startsByItself, true, "switched on, and the engine runs it")
            t.expect(ProjectPage.nodes(on).dropFirst().allSatisfy { $0.how.hasPrefix(TeamStanding.startsByItself) }, "\(ProjectPage.nodes(on).map(\.how))")
            _ = TeamCommand.roles(paths: p, project: "shop", word: RoleSwitch.off, by: "person", now: t0)
            t.expectEqual(TeamCommand.live(paths: p, now: t0).first?.startsByItself, false, "off")
            _ = TeamCommand.roles(paths: p, project: "shop", word: RoleSwitch.on, by: "person", now: t0)
            ExecutorSuite.config(p, #"{"executor":false,"registro":true,"teams":["shop"]}"#)
            t.expectEqual(TeamCommand.live(paths: p, now: t0).first?.startsByItself, false, "on, with nothing that runs it: nothing starts it")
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

        TestCase("team live measures each role from its runs and its transcripts, once; a cap is never a spend") { t in
            let p = ExecutorSuite.home()
            let shop = p.home + "/projects/shop"
            _ = TeamCommand.apply(paths: p, folder: shop, change: .init(files: TeamCatalog.template("core-exec-team")!.draft()!.files(slug: "shop"),
                                                                       directorSession: "dir-1"), now: t0)
            func stamp(_ d: Date) -> String {
                let f = ISO8601DateFormatter()
                f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                return f.string(from: d)
            }
            func line(_ id: String, at: Date, _ input: Int, _ write: Int, _ read: Int, _ output: Int, entry: String = "cli") -> String {
                #"{"type":"assistant","entrypoint":"\#(entry)","timestamp":"\#(stamp(at))","message":{"id":"\#(id)","model":"m","usage":{"input_tokens":\#(input),"#
                    + #""cache_creation_input_tokens":\#(write),"cache_read_input_tokens":\#(read),"output_tokens":\#(output)}}}"#
            }
            // Dated by the test's clock: a file not written in the week is not opened.
            func written(_ path: String, _ at: Date = t0) { try? FileManager.default.setAttributes([.modificationDate: at], ofItemAtPath: path) }
            func transcript(_ session: String, _ lines: [String]) {
                let folder = p.claudeDirectory + "/projects/-shop"
                try? FileManager.default.createDirectory(atPath: folder + "/\(session)/subagents", withIntermediateDirectories: true)
                try? Data((lines.joined(separator: "\n") + "\n").utf8).write(to: URL(fileURLWithPath: folder + "/\(session).jsonl"))
                written(folder + "/\(session).jsonl")
            }
            let week = t0.addingTimeInterval(-7 * 24 * 3600)
            let quoted = #"{"type":"user","timestamp":"\#(stamp(t0))","message":{"content":"a \"usage\" quoted, and a \"timestamp\":\"1999-01-01T00:00:00\" too"}}"#
            transcript("dir-1", [line("old", at: week - 3600, 1_000_000, 0, 0, 0), quoted, line("a", at: t0 - 7200, 10, 100, 900, 50),
                                 line("a", at: t0 - 7190, 10, 100, 900, 90), line("b", at: t0 - 60, 5, 0, 985, 10)])
            try? Data((line("side", at: t0 - 50, 1, 0, 0, 1) + "\n").utf8)
                .write(to: URL(fileURLWithPath: p.claudeDirectory + "/projects/-shop/dir-1/subagents/x.jsonl"))
            written(p.claudeDirectory + "/projects/-shop/dir-1/subagents/x.jsonl")
            transcript("cto-1", [line("c", at: t0 - 500, 100, 0, 300, 20, entry: "sdk-cli")])
            let ledger = TaskLedger(paths: p)
            func run(_ task: String, role: String, session: String?, _ tokens: TaskTokens?, at: Date) {
                try? ledger.write(tasks: [TaskRecord(id: task, spec: ExecutorSuite.spec(p, id: task), origin: .auto,
                                                     team: .init(project: "shop", role: role), status: .done, at: at)],
                                  runs: [TaskRunRecord(task: task, run: 1, unit: "u-\(task)", phase: .finished, at: at, account: "default",
                                                       outcome: .pass, session: session, tokens: tokens)])
            }
            // Its transcript is here: the run's own figure is in it already.
            run("k1", role: "cto", session: "cto-1", TaskTokens(input: 100, cacheRead: 300, output: 20, calls: 1), at: t0 - 400)
            // Another agent's: only its result says. One said nothing. One is older than the week.
            run("k2", role: "cto", session: "ses_x", TaskTokens(input: 7, cacheRead: 3, output: 5, calls: 2), at: t0 - 300)
            run("k3", role: "cto", session: nil, nil, at: t0 - 200)
            run("k4", role: "cto", session: "ses_y", TaskTokens(input: 9_000_000, calls: 1), at: week - 10)
            func counted() { _ = CostsCommand.round(paths: p, teams: TeamsConfig.load(p.teamsFile), now: t0) }
            counted()
            let live = TeamCommand.live(paths: p, now: t0).first
            let ceo = live?.roles.first { $0.slug == "ceo" }, cto = live?.roles.first { $0.slug == "cto" }, qa = live?.roles.first { $0.slug == "qa" }
            t.expectEqual(ceo?.measure, .init(tokens: 10 + 100 + 90 + 5 + 10 + 2, reRead: 1885, input: 2001, calls: 3), "a message once, at its last figure; the sub-agent's too; the 1,885 read again apart (row 37)")
            t.expectEqual(ceo?.weekTokens, 217)
            t.expectEqual(cto?.measure, .init(tokens: 120 + 12, reRead: 303, input: 410, calls: 3, runs: 3, uncounted: 1))
            t.expectEqual(cto?.session, "ses_x", "the last session it ran in that was said")
            t.expect(qa?.measure == nil, "never ran: nothing measured")
            t.expect(qa?.weekTokens == nil, "and no figure")
            t.expect(qa?.tokens != nil, "though it has a cap: \(String(describing: qa?.tokens))")
            t.expectEqual(live?.measuredSince, week)
            // Read each time: what the next round counts is there at once.
            run("k5", role: "qa", session: nil, TaskTokens(input: 4, calls: 1), at: t0 - 10)
            counted()
            t.expectEqual(TeamSpend.measures(paths: p, project: "shop", now: t0)["qa"], .init(tokens: 4, input: 4, calls: 1, runs: 1))
            // A director on another machine, never run here.
            t.expect(TeamSpend.measures(paths: home(), project: "shop", now: t0).isEmpty, "nothing counted here: not measured, not zero")
            // What was counted stays counted when its transcript goes.
            try? FileManager.default.removeItem(atPath: p.claudeDirectory + "/projects")
            t.expectEqual(TeamCommand.live(paths: p, now: t0).first?.roles.first { $0.slug == "ceo" }?.weekTokens, 217)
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
            let kept = TeamCommand.act(paths: p, TeamAction(verb: .wake, project: "shop"), now: t0)
            t.expectEqual(kept, .init(text: "shop is stopped: the wake of ceo is kept, and goes when it is resumed", code: 3))
            t.expectEqual(TeamCommand.act(paths: p, TeamAction(verb: .wake, project: "blog"), now: t0).code, 0, "blog's director wakes")
            let blogLedger = WakeDesk(paths: p).ledgers().first { $0.key.hasPrefix("blog/") }?.value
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
}
