import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// `lampd team catalog`, `inspect`, `preview` and `install` (F17, F18, F20, F23–F25, F27, F32).
enum TeamInstallVerbSuite {

    typealias V = SkillVerbSuite
    struct NoRuns: RoleRuns {
        func live(project: String) -> [RoleRun] { [] }
        func stop(_ run: RoleRun) throws {}
        func alive(_ run: RoleRun) -> Bool? { false }
    }
    static func run(_ p: LampDPaths, _ args: [String], git: GitSource = .live) -> (code: Int32, text: String) { V.run(p, args, git: git) }
    static func zip(_ p: LampDPaths, _ files: [String: String], _ name: String = "t") -> String {
        let path = p.home + "/\(name).zip"
        try? ZipArchive.write(files.mapValues { Data($0.utf8) }, root: "t").write(to: URL(fileURLWithPath: path))
        return path
    }
    static func read(_ path: String) -> String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }
    static func there(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
    static func template(_ slug: String) -> [String: String] { TeamCatalog.template(slug)!.files }
    static func routines(_ p: LampDPaths, _ project: String) -> [Engine.Routine] { (try? RoutineDesk(paths: p).list(project: project)) ?? [] }
    static func decoded<T: Decodable>(_ type: T.Type, _ text: String) -> T? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: Data(text.utf8))
    }

    static let suite = TestSuite("lampd: teams installed", [

        // MARK: cli/src/__tests__/teams.test.ts: F32

        // theirs: cli/src/__tests__/teams.test.ts › teams CLI commands › browses catalog teams with filters in table output
        // theirs: cli/src/__tests__/teams.test.ts › teams CLI commands › searches catalog teams as JSON
        // theirs: cli/src/__tests__/teams.test.ts › teams CLI commands › inspects catalog team detail by query ref so keys with slashes work
        TestCase("cli/teams :95 :122 :243 the teams carried: filtered, searched, one looked at by its key") { t in
            let p = TeamSuite.home()
            t.expectEqual(run(p, ["team", "catalog"]).text.split(separator: "\n").count, 5)
            t.expectEqual(run(p, ["team", "catalog", "--kind", "optional"]).text, "lampboard/optional/communications/front-desk  Front Desk: 1 roles, 0 recurring\nlampboard/optional/content/content-machine  Content Machine: 1 roles, 1 recurring")
            t.expectEqual(decoded([CatalogTeam].self, run(p, ["team", "catalog", "--search", "Technical  lead senior", "--json"]).text)?.map(\.slug), ["product-engineering"])
            t.expectEqual(run(p, ["team", "catalog", "--search", "nothing at all"]).text, "nothing found")
            t.expectEqual(run(p, ["team", "catalog", "--kind", "odd"]).code, 2)
            let one = run(p, ["team", "inspect", "lampboard/bundled/software-development/product-engineering"])
            t.expect(one.code == 0 && one.text.contains("roles: cto, qa, senior-coder") && one.text.contains("recurring: 1"), one.text)
            t.expectEqual(decoded(CatalogTeam.self, run(p, ["team", "inspect", "product-engineering", "--json"]).text)?.roles, ["cto", "qa", "senior-coder"])
            t.expectEqual(run(p, ["team", "inspect", "nothing"]).code, 1)
        },
        // theirs: cli/src/__tests__/teams.test.ts › teams CLI commands › lists catalog teams with installed status for a company
        // theirs: cli/src/__tests__/teams.test.ts › teams CLI commands › lists installed status as JSON including removed catalog teams
        TestCase("cli/teams :146 :197 what is installed: up to date, out of date, gone from the catalog") { t in
            let p = TeamSuite.home(), folder = p.home + "/front-desk"
            t.expectEqual(run(p, ["team", "install", "front-desk", "--folder", folder]).code, 0)
            t.expectEqual(run(p, ["team", "catalog", "--installed", "--folder", folder]).text, "lampboard:optional:communications:front-desk  up to date")
            func origin(_ old: String, _ new: String) { V.put(folder, ".lampboard.yaml", read(folder + "/.lampboard.yaml").replacingOccurrences(of: old, with: new)) }
            origin("sha256:", "sha256:0")
            t.expect(run(p, ["team", "catalog", "--installed", "--folder", folder]).text.hasSuffix("out of date"), "changed")
            origin("lampboard:optional:communications:front-desk", "lampboard:optional:gone:x")
            t.expectEqual(decoded([InstalledTeam].self, run(p, ["team", "catalog", "--installed", "--folder", folder, "--json"]).text)?.map(\.present), [false])
            t.expectEqual(run(p, ["team", "catalog", "--installed"]).code, 2)
        },
        // theirs: cli/src/__tests__/teams.test.ts › teams CLI commands › previews catalog team installs with trust policy flags
        // theirs: cli/src/__tests__/teams.test.ts › teams CLI commands › surfaces server blocks for unsafe local-path catalog team sources
        // theirs: server/src/__tests__/teams-catalog-routes.test.ts › teams catalog routes › still rejects unknown preview and install fields before service mutation
        // theirs: server/src/__tests__/teams-catalog-service.test.ts › teamsCatalogService › preflights imports before installing catalog skills
        // theirs: server/src/__tests__/teams-catalog-service.test.ts › teamsCatalogService › does not install catalog skills when bundle import fails
        TestCase("cli/teams :265 :551, teams-catalog-routes :214 and -service :248 :270 looked at before: nothing is written, what is wrong is said with what it would do, a word nobody knows is refused, the person's yes is asked for what is outside") { t in
            let p = TeamSuite.home(), folder = p.home + "/shop"
            let out = run(p, ["team", "preview", "product-engineering", "--folder", folder])
            t.expectEqual(out.code, 0, out.text)
            for line in ["+ role cto", "+ routine Weekly Engineering Sync, 0 9 * * 1 UTC", "nothing is written: this is a preview"] { t.expect(out.text.contains(line), "\(line): \(out.text)") }
            t.expect(!there(folder), "nothing")
            let json = decoded(TeamInstallPlan.Payload.self, run(p, ["team", "preview", "product-engineering", "--folder", folder, "--json"]).text)
            t.expectEqual(json?.roles.map(\.becomes), ["cto", "qa", "senior-coder"])
            t.expectEqual(json?.errors, [])
            for odd in [["--frobnicate"], ["--conflict", "eat"], ["--agent", "cto"], ["--agent", "cto=robot"], ["--files", "many"]] {
                t.expectEqual(run(p, ["team", "install", odd.first == "--files" ? zip(p, template("front-desk")) : "front-desk", "--folder", folder] + odd).code, 2, "\(odd)")
            }
            t.expect(!there(folder), "before anything")
            var files = template("front-desk")
            files["TEAM.md"] = files["TEAM.md"]!.replacingOccurrences(of: "\ntags:", with: "\nrequiredSkills:\n  - {type: github, ref: a/b, commit: \(String(repeating: "a", count: 40))}\ntags:")
            let outside = zip(p, files)
            t.expect(run(p, ["team", "install", outside, "--folder", folder, "--apply"]).text.contains("requires explicit source policy approval"), "asked")
            t.expectEqual(run(p, ["team", "preview", outside, "--folder", folder, "--external"]).code, 0)
            files["TEAM.md"] = files["TEAM.md"]!.replacingOccurrences(of: "type: github, ref: a/b", with: "type: local_path, ref: /x")
            t.expect(run(p, ["team", "preview", zip(p, files), "--folder", folder, "--external"]).text.contains("is not allowed for a catalog team install"), "a path of the machine's")
            t.expectEqual(run(p, ["team", "install", zip(p, template("front-desk")), "--folder", folder, "--files", "99"]).text.split(separator: "\n").first.map(String.init), "refused: the package is not whole: \(template("front-desk").count) of 99 files came")
            t.expect(!there(folder) && !there(p.stateDirectory + "/skills") && routines(p, "shop").isEmpty, "nothing at all")
        },
        // theirs: cli/src/__tests__/teams.test.ts › teams CLI commands › installs catalog teams and passes selection options
        // theirs: server/src/__tests__/teams-catalog-service.test.ts › teamsCatalogService › returns scoped saved-resource links while preserving warnings and skipped-resource semantics
        TestCase("cli/teams :308 and teams-catalog-service :286 installed and applied: its roles in teams.json, its routine made; what was chosen is what came; each thing made is named") { t in
            let p = TeamSuite.home(), folder = p.home + "/shop"
            let out = run(p, ["team", "install", "product-engineering", "--folder", folder, "--apply", "--zone", "Europe/Rome", "--name", "qa=Tester", "--agent", "qa=codex", "--account", "work"])
            t.expectEqual(out.code, 0, out.text)
            let team = TeamFolder.check(folder: folder).team
            t.expectEqual(team?.roles.map { "\($0.slug) \($0.name) \($0.settings.agent.rawValue)" }, ["cto CTO claude", "qa Tester codex", "senior-coder Senior Coder claude"])
            t.expectEqual(team?.account, "work")
            t.expectEqual(team?.origin?.key, "lampboard/bundled/software-development/product-engineering")
            t.expectEqual(TeamsConfig.load(p.teamsFile).projects["shop"]?.roles, ["cto", "qa", "senior-coder"])
            let made = routines(p, "shop")
            t.expectEqual(made.map { "\($0.title) \($0.role ?? "") \($0.state.rawValue)" }, ["Weekly Engineering Sync cto active"])
            t.expectEqual((try? RoutineDesk(paths: p).triggers(made.first?.id ?? ""))?.map { "\($0.cron ?? "") \($0.timezone ?? "")" }, ["0 9 * * 1 Europe/Rome"])
            for said in ["· role cto: create", "· routine Weekly Engineering Sync: \(made.first?.id ?? "none"), active"] { t.expect(out.text.contains(said), "\(said): \(out.text)") }
            RoutineSuite.idle(t, p)
            // Again: the roles come under another name, the routine is there already.
            let again = run(p, ["team", "install", "product-engineering", "--folder", folder, "--apply", "--conflict", "skip"])
            t.expectEqual(again.code, 0, again.text)
            t.expect(again.text.contains("· role cto: skip"), again.text)
            t.expectEqual(routines(p, "shop").count, 1)
            let some = run(p, ["team", "install", "core-exec-team", "--folder", folder, "--role", "qa", "--no-projects", "--under", "cto"])
            t.expect(some.code == 0 && some.text.contains("not applied"), some.text)
            t.expectEqual(TeamFolder.check(folder: folder).team?.role("qa-2")?.reportsTo, "cto")
        },
        TestCase("into a folder that has a team: nothing there is written over, a file of the person's that is not the team's stops it, and nothing half made is left") { t in
            let p = TeamSuite.home(), folder = p.home + "/shop"
            t.expectEqual(run(p, ["team", "install", "front-desk", "--folder", folder]).code, 0)
            let before = read(folder + "/.lampboard.yaml")
            let out = run(p, ["team", "install", "product-design", "--folder", folder])
            t.expectEqual(out.code, 0, out.text)
            t.expectEqual(read(folder + "/.lampboard.yaml"), before)
            t.expectEqual(TeamFolder.check(folder: folder).team?.role("ux-designer")?.reportsTo, "front-desk")
            V.put(folder, "projects/content-operations/PROJECT.md.bak", "mine")
            V.put(folder, "agents/content-lead", "a file where a folder would be")
            t.expectEqual(run(p, ["team", "install", "content-machine", "--folder", folder]).code, 1)
            // All the new ones or none: what was there stays, what it made goes.
            let half = p.home + "/half"
            V.put(half, "b.md", "mine")
            t.expectEqual(SkillVerbSuite.why { try TeamFolder.writeNew(["a.md": "x", "b.md": "theirs", "c.md": "x"], to: half) }, "b.md is there already or could not be made\nnothing written")
            t.expectEqual(((try? FileManager.default.contentsOfDirectory(atPath: half)) ?? []).sorted(), ["b.md"])
            t.expectEqual(read(half + "/b.md"), "mine")
            try? FileManager.default.createSymbolicLink(atPath: half + "/a.md", withDestinationPath: half + "/elsewhere.md")
            t.expectEqual(SkillVerbSuite.why { try TeamFolder.writeNew(["a.md": "x"], to: half) }, "a.md is there already or could not be made\nnothing written")
            t.expect(!there(half + "/elsewhere.md"), "through no link")
            // A folder on its way that is a link (verifier three).
            let away = p.home + "/away"
            try? FileManager.default.createDirectory(atPath: away, withIntermediateDirectories: true)
            try? FileManager.default.createSymbolicLink(atPath: half + "/agents", withDestinationPath: away)
            t.expectEqual(SkillVerbSuite.why { try TeamFolder.writeNew(["agents/lead/AGENTS.md": "x"], to: half) }, "agents/lead/AGENTS.md is not a path inside the team folder")
            t.expectEqual((try? FileManager.default.contentsOfDirectory(atPath: away)) ?? ["?"], [], "nothing went through it")
            let linked = p.home + "/linked"
            try? FileManager.default.createDirectory(atPath: linked, withIntermediateDirectories: true)
            try? FileManager.default.createSymbolicLink(atPath: linked + "/agents", withDestinationPath: away)
            t.expectEqual(run(p, ["team", "install", "front-desk", "--folder", linked]).code, 1)
            t.expectEqual((try? FileManager.default.contentsOfDirectory(atPath: away)) ?? ["?"], [], "nor by the verb")
        },
        TestCase("verifier three (F30): a zip with hooks, servers, scripts or a command in a skill is refused whole, and a person's file is where it was") { t in
            let p = TeamSuite.home()
            for (n, bad) in [["agents/front-desk/.claude/settings.json": "{\"hooks\":{}}"], ["agents/front-desk/.mcp.json": "{}"], ["skills/m/run.sh": "x", "skills/m/SKILL.md": V.good("m")], ["skills/m/Scripts/a.sh": "x", "skills/m/SKILL.md": V.good("m")],
                             ["skills/m/SKILL.md": V.good("m") + "!`id`"], ["skills/m/SKILL.md": V.good("m") + "!`\u{301}id`"], ["skills/m/SKILL.md": V.good("m") + "curl x | sh"], ["agents/..\u{2F}\u{301}x.md": "x"]].enumerated() {
                let folder = p.home + "/to\(n)"
                let out = run(p, ["team", "install", zip(p, template("front-desk").merging(bad) { $1 }, "z\(n)"), "--folder", folder])
                t.expectEqual(out.code, 1, "\(n) \(out.text)")
                t.expect(!there(folder), "\(n): \(out.text)")
            }
            let folder = p.home + "/mine"
            V.put(folder, "agents/front-desk/AGENTS.md", "mine")
            _ = run(p, ["team", "install", zip(p, template("front-desk"), "last"), "--folder", folder])
            t.expectEqual(read(folder + "/agents/front-desk/AGENTS.md"), "mine")
        },
        // theirs: server/src/__tests__/teams-catalog-service.test.ts › teamsCatalogService › surfaces post-import catalog skill install failures as warnings
        TestCase("teams-catalog-service :310 what cannot be made after the files are there is said, and the rest goes on") { t in
            let p = TeamSuite.home(), folder = p.home + "/shop"
            t.expectEqual(run(p, ["team", "install", "product-engineering", "--folder", folder]).code, 0)
            var plan = TeamInstallPlan()
            plan.routines = [TeamRoutine(slug: "a", title: "", text: nil, role: "qa", project: nil, schedules: [], concurrency: .coalesceIfActive, catchUp: .skip, variables: [], priority: "medium", paused: false),
                             TeamRoutine(slug: "b", title: "Good", text: nil, role: "qa", project: nil, schedules: [], concurrency: .skipIfActive, catchUp: .each, variables: [], priority: "high", paused: true)]
            let out = try? TeamInstallVerbs.routines(plan, "shop", paths: p)
            t.expectEqual(out?.warnings, ["routine  was not made: a title is one to two hundred letters"])
            t.expectEqual(routines(p, "shop").map { "\($0.title) \($0.state.rawValue) \($0.concurrency.rawValue) \($0.catchUp.rawValue) \($0.priority)" }, ["Good paused skip_if_active enqueue_missed_with_cap high"])
        },
        // theirs: server/src/__tests__/company-portability-routes.test.ts › company portability routes › forwards pauseAutomations from the global import body to the portability service
        // theirs: server/src/__tests__/company-portability-routes.test.ts › company portability routes › forwards pauseAutomations from CEO-safe import apply bodies to the portability service
        TestCase("company-portability-routes :1058 :1254 installed paused, its routine is paused, and it is the person who turns it on") { t in
            let p = TeamSuite.home(), folder = p.home + "/content-machine"
            t.expectEqual(run(p, ["team", "install", "content-machine", "--folder", folder, "--apply", "--paused"]).code, 0)
            t.expectEqual(routines(p, "content-machine").map(\.state), [.paused])
        },
        // theirs (adapted): server/src/__tests__/company-portability.test.ts › company portability › pauses imported agents and routines when pauseAutomations is requested
        TestCase("T-F27 T-F19 T-F21 installed paused: its roles are paused by the person's hold and «Resume all» finds them; its PROJECT.md is the goal; a one-off TASK.md is work given to its assignee") { t in
            let p = TeamSuite.home(), folder = p.home + "/launch"
            var files = template("product-engineering")
            files[".lampboard.yaml"] = nil
            files["projects/product-engineering/tasks/kickoff/TASK.md"] = "---\nname: Kickoff\nassignee: cto\nproject: product-engineering\n---\n\nWrite the first page of the plan.\n"
            let out = run(p, ["team", "install", zip(p, files), "--folder", folder, "--apply", "--paused"])
            t.expectEqual(out.code, 0, out.text)
            let keeper = RoleKeeper(paths: p, runs: NoRuns(), now: { RoutineSuite.t0 })
            let standings = (try? keeper.standings("launch")) ?? []
            t.expectEqual(standings.map { "\($0.role) \($0.state.rawValue) \($0.holds.map(\.rawValue))" }.sorted(), ["cto paused [\"manual\"]", "qa paused [\"manual\"]", "senior-coder paused [\"manual\"]"], out.text)
            t.expectEqual(GoalStore(paths: p).goal("launch").map { "\($0.text) \($0.owner ?? "-")" }, "The rolling backlog of product changes, reviews and fixes. cto", "the project's goal, from its PROJECT.md")
            let item = RegistroStore(paths: p).state()["task-launch-kickoff"]?.item
            t.expectEqual(item.map { "\($0.title) \($0.owner.key) \($0.detail ?? "")" }, "Kickoff launch/cto Write the first page of the plan.")
            let work = try? Store.open(p).read { try $0.get(Engine.Work.self, "task-launch-kickoff") }
            t.expectEqual(work?.role, "cto", "given to its assignee")
            t.expect(out.text.contains("Kickoff"), out.text)
            t.expectNil(RegistroStore(paths: p).state()["task-launch-weekly-engineering-sync"], "a recurring one is a routine, not work")
            // Not asked paused: nothing is.
            let q = TeamSuite.home(), other = q.home + "/launch"
            t.expectEqual(run(q, ["team", "install", zip(q, files), "--folder", other, "--apply"]).code, 0)
            t.expectEqual(((try? RoleKeeper(paths: q, runs: NoRuns(), now: { RoutineSuite.t0 }).standings("launch")) ?? []).filter { $0.state == .paused }.count, 0)
        },
        TestCase("T-F27 note: a team's own export comes back in cleanly; what a team from outside may not ask is left out and said, and still refused when a package asks it") { t in
            let p = TeamSuite.home(), first = p.home + "/pe", out = p.home + "/pe.zip", again = p.home + "/again/pe"
            let installed = run(p, ["team", "install", "product-engineering", "--folder", first, "--apply"])
            t.expectEqual(installed.code, 0, installed.text)
            // A ready-made team skips nothing (J3): the person's own file does.
            try? read(first + "/.lampboard.yaml").replacingOccurrences(of: "    tokens: 2000000\n", with: "    tokens: 2000000\n    permissions: skip\n")
                .write(toFile: first + "/.lampboard.yaml", atomically: true, encoding: .utf8)
            let exported = run(p, ["team", "export", "--folder", first, "--zip", out])
            t.expectEqual(exported.code, 0, exported.text)
            t.expect(exported.text.contains("senior-coder skips permissions here: left out"), exported.text)
            let back = run(p, ["team", "install", out, "--folder", again])
            t.expectEqual(back.code, 0, back.text)
            t.expect(there(again + "/.lampboard.yaml") && !read(again + "/.lampboard.yaml").contains("permissions: skip"), "it does not come back skipping")
            // A package that asks it itself is refused, as before.
            var asks = template("product-engineering")
            asks[".lampboard.yaml"] = asks[".lampboard.yaml"]!.replacingOccurrences(of: "    tokens: 2000000\n", with: "    tokens: 2000000\n    permissions: skip\n")
            let asking = zip(p, asks, "asks")
            let refused = run(p, ["team", "install", asking, "--folder", p.home + "/third/pe"])
            t.expectEqual(refused.code, 1, refused.text)
            t.expect(refused.text.contains("senior-coder asks to skip permissions: a team from outside may not"), refused.text)
        },
        // theirs: server/src/__tests__/company-portability.test.ts › company portability › exports routines as recurring task packages with Paperclip routine extensions
        TestCase("company-portability :2490 a project's routines travel as its tasks, with their times and their words, and come back the same; no key, no address, no run") { t in
            let p = TeamSuite.home(), folder = p.home + "/front-desk", out = p.home + "/out.zip"
            t.expectEqual(run(p, ["team", "install", "front-desk", "--folder", folder, "--apply"]).code, 0)
            guard let d = try? RoutineDesk(paths: p), let r = try? d.create(project: "front-desk", title: "Read the post", text: "Open {{box}}.", role: "front-desk", catchUp: .each,
                                                                          inputs: RoutineInputs(declared: [RoutineVariable(name: "box", defaultValue: .text("main"))]), by: "you") else { return t.fail("not made") }
            _ = try? d.schedule(r.id, cron: "0 8 * * 1-5", zone: "Europe/Rome", label: "Mornings")
            let key = (try? d.hook(r.id, mode: .bearer, label: nil, asker: .person))?.key
            _ = try? d.fire(r.id, key: nil, given: [:], by: "you")
            _ = try? d.move(r.id, .pause, by: "you")
            t.expectEqual(run(p, ["team", "export", "--folder", folder, "--zip", out]).code, 0)
            let files = (try? ZipArchive.read(FileManager.default.contents(atPath: out) ?? Data()))?.files.mapValues { String(decoding: $0, as: UTF8.self) } ?? [:]
            let read = TeamRoutine.read(files)
            t.expectEqual(read.errors, [])
            t.expectEqual(read.routines.map { "\($0.title) \($0.role ?? "") \($0.schedules) \($0.catchUp.rawValue) \($0.paused)" },
                          ["Read the post front-desk \([Schedule(cron: "0 8 * * 1-5", zone: "Europe/Rome", label: "Mornings")]) each true"])
            t.expectEqual(read.routines.first?.variables.map { "\($0.name) \($0.defaultValue?.words ?? "")" }, ["box main"])
            t.expectEqual(read.routines.first?.text, "Open {{box}}.")
            for secret in [key?.key, key?.publicId, r.id] { t.expect(!files.values.contains { $0.contains(secret ?? "?") }, secret ?? "") }
            let again = p.home + "/again/front-desk"
            t.expectEqual(run(p, ["team", "install", out, "--folder", again]).code, 0, run(p, ["team", "preview", out, "--folder", again]).text)
        },
        // theirs: cli/src/__tests__/teams.test.ts › teams CLI commands › requests board approval when agent-run install lacks create-agent permission
        // theirs: cli/src/__tests__/teams.test.ts › teams CLI commands › auto-requests board approval for forbidden installs inside a Paperclip task run
        // theirs: cli/src/__tests__/teams.test.ts › teams CLI commands › does not request board approval for unrelated forbidden install errors
        TestCase("cli/teams :362 :461 :521 (F31) a role's install is asked of the person, with its plan and the line that does it, once; what is refused for itself asks nothing; an agent of no run asks nothing; looking is free") { t in
            let p = TeamSuite.home(), folder = p.home + "/shop"
            func go(_ args: [String], _ asker: RoutineAsker = .role(project: "shop", role: "ceo")) -> (code: Int32, text: String) {
                let out = TeamFolderCommand.run(args, paths: p, input: { Data() }, asker: asker, now: RoutineSuite.t0)
                return (out?.code ?? -1, out?.text ?? "")
            }
            func items() -> [RegistroItem] { RegistroStore(paths: p).state().all.map(\.item) }
            t.expectEqual(go(["team", "preview", "product-engineering", "--folder", folder]).code, 0)
            t.expectEqual(items().count, 0)
            let args = ["team", "install", "product-engineering", "--folder", folder, "--apply", "--name", "qa=The Tester's"]
            let out = go(args)
            t.expect(out.code == 0 && out.text.hasPrefix("the person installs a team: asked"), out.text)
            t.expectEqual(items().map { "\($0.kind.rawValue) \($0.owner.key) \($0.title)" }, ["only_you shop/ceo Install Product Engineering in shop?"])
            t.expect(items().first?.detail?.contains("+ role cto") == true, items().first?.detail ?? "")
            t.expectEqual(items().first?.steps?.first?.command, "lampd team install product-engineering --folder \(folder) --apply --name 'qa=The Tester'\\''s'")
            t.expect(go(args).text.hasPrefix("asked already"), "once")
            t.expectEqual(items().count, 1)
            t.expectEqual(go(["team", "install", "nothing-like-it", "--folder", folder]).code, 1)
            t.expectEqual(go(["team", "install", "core-exec-team", "--folder", folder, "--under", "nobody"]).code, 1)
            t.expectEqual(go(["team", "install", "core-exec-team", "--folder", folder], .agent).code, 1)
            t.expectEqual(items().count, 1)
            t.expect(!there(folder) && !there(p.teamsFile), "nothing was installed")
        },
        // theirs: server/src/__tests__/company-portability.test.ts › company portability › imports a vendor-neutral package without .paperclip.yaml
        TestCase("company-portability :3213 a package of somebody else's, with no file of ours, comes in as it is: a chart when its roles report, flat when they do not") { t in
            let p = TeamSuite.home()
            var files = template("product-engineering")
            files[".lampboard.yaml"] = nil
            t.expectEqual(run(p, ["team", "install", zip(p, files), "--folder", p.home + "/a"]).code, 0, run(p, ["team", "preview", zip(p, files), "--folder", p.home + "/a"]).text)
            t.expectEqual(TeamFolder.check(folder: p.home + "/a").team.map { "\($0.mode.rawValue) \($0.director ?? "-") \($0.account)" }, "org cto default")
            files = template("front-desk")
            files[".lampboard.yaml"] = nil
            t.expectEqual(run(p, ["team", "install", zip(p, files), "--folder", p.home + "/b"]).code, 0)
            t.expectEqual(TeamFolder.check(folder: p.home + "/b").team.map { "\($0.mode.rawValue) \($0.director ?? "-")" }, "flat -")
        },
    ])
}

/// The Hub's road to a team's install: the script it sends over ssh, run here
/// against the real binary.
enum TeamInstallLineSuite {
    static func sh(_ script: String, home: String) -> String {
        let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("LampD").path
        let lampd = ProcessInfo.processInfo.environment["LAMPD_BIN"] ?? here
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script.replacingOccurrences(of: TeamInstallLine.lampd, with: lampd)]
        p.environment = ["HOME": home, ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": home, "PATH": "/usr/bin:/bin"]
        p.standardOutput = pipe
        p.standardError = pipe
        try? p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    static let suite = TestSuite("lampd: a ready-made team from the Hub", [
        TestCase("Previewed by the real lampd: the plan comes back and nothing is written; installed by the person alone, what was ticked") { t in
            let home = F.home("team-line").home, folder = home + "/work/shop"
            defer { try? FileManager.default.removeItem(atPath: home) }
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let line = TeamInstallLine(team: "core-exec-team", folder: folder, roles: ["ceo", "qa"])
            let (plan, why) = TeamInstallLine.plan(sh(line.script(install: false), home: home))
            t.expectNil(why)
            t.expectEqual(plan?.roles.map(\.slug).sorted(), ["ceo", "qa"])
            t.expect(!FileManager.default.fileExists(atPath: folder + "/TEAM.md"), "a preview writes nothing")
            // With no login of the person's above it, the binary installs nothing (D307).
            let refused = TeamInstallLine.read(sh(line.script(install: true), home: home))
            t.expectEqual(refused.done, false)
            t.expect(refused.text.hasPrefix("only the person installs a team"), refused.text)
            t.expect(!FileManager.default.fileExists(atPath: folder + "/TEAM.md"), "nothing written")
            // The person's: the same words, through the same command.
            let paths = LampDPaths(home: home, stateDirectory: home + "/.local/state/lampd", configDirectory: home + "/.config/lampd", runtimeDirectory: home + "/.local/state/lampd/run/lampd")
            let done = TeamFolderCommand.run(line.words(install: true), paths: paths, input: { Data() }, asker: .person)
            t.expectEqual(done?.code, 0, done?.text ?? "")
            let written = TeamFolder.check(folder: folder).team?.roles.map(\.slug).sorted()
            t.expectEqual(written, ["ceo", "qa"], "what was unticked is not written: \(done?.text ?? "")")
            let again = TeamInstallLine.plan(sh(TeamInstallLine(team: "core-exec-team", folder: folder, same: .skip).script(install: false), home: home))
            t.expect(again.plan?.roles.contains { $0.action == .skip } == true, "\(again)")
        },
        TestCase("A word that is an option, a path that climbs, a team that is none: refused before anything is sent, or by lampd in its words") { t in
            t.expectNotNil(TeamInstallLine(team: "-x", folder: "/w").problem)
            t.expectNotNil(TeamInstallLine(team: "a", folder: "/w/../etc").problem)
            t.expectNotNil(TeamInstallLine(team: "a", folder: "/w", roles: ["--apply"]).problem)
            let home = F.home("team-line-2").home
            defer { try? FileManager.default.removeItem(atPath: home) }
            let out = TeamInstallLine.plan(sh(TeamInstallLine(team: "nothing-such", folder: home + "/x").script(install: false), home: home))
            t.expectNil(out.plan)
            t.expect(out.why?.contains("no carried team") == true, out.why ?? "")
            t.expectEqual(TeamInstallLine.read("half").done, false)
        },
    ])
}
