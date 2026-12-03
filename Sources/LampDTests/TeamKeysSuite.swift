import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// Every key of a team, driven: written as the app writes it, read as lampd reads it, and
/// looked at in what the engine does. `Contracts/team-keys.json` says which keys act; here a
/// key that says it acts and changes nothing but a file is red, and so is one that says
/// nothing reads it and changes what the engine does (D222). What it looks at is below, in
/// `engine` and `sheet`: an effect seen in neither is not seen here.
enum TeamKeysSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    struct Key: Decodable { var effect: String; var kept: String?; var seen: [String]? }
    struct Registry: Decodable { var keys: [String: Key] }

    static let registry: Registry? = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return (try? Data(contentsOf: root.appendingPathComponent("Contracts/team-keys.json"))).flatMap { try? JSONDecoder().decode(Registry.self, from: $0) }
    }()

    /// The model a person's hands change: New project's sheet, its team, what teams.json holds.
    struct World {
        var project: NewProject
        var draft: TeamDraft
        var entry: TeamsConfig.Team?
        var session: String?
        /// A role taken out by the next «Change team…».
        var leaving: String?
    }

    static func world() -> World {
        var draft = TeamDraft.blank(name: "shop")
        draft.addRole(name: "QA", instructions: "You check.")
        draft.addRole(name: "Writer", instructions: "You write.")
        draft.mode = .org
        draft.director = "lead"
        return World(project: NewProject(name: "shop", parent: "/srv", purpose: "a", origin: "b", audience: "c"), draft: draft)
    }

    /// How each key is changed. A key with no line here is red: nobody drives it.
    static let turns: [String: (inout World) -> Void] = [
        "NewProject.name": { $0.project.name = "Other" },
        "NewProject.parent": { $0.project.parent = "/opt" },
        "NewProject.host": { $0.project.host = "devmachine" },
        "NewProject.purpose": { $0.project.purpose = "other" },
        "NewProject.origin": { $0.project.origin = "other" },
        "NewProject.audience": { $0.project.audience = "other" },
        "NewProject.goal": { $0.project.goal = "ten shops" },
        "NewProject.git": { $0.project.git = false },
        "NewProject.remote": { $0.project.remote = "example/shop" },
        "NewProject.account": { $0.project.account = "studio" },
        "NewProject.fallback": { $0.project.fallback = "other" },
        "NewProject.alone": { $0.project.alone.merge = false },
        "NewProject.budget": { $0.project.budget = 5 },
        "NewProject.team": { $0.project.team = TeamDraft.blank(name: "shop") },
        "Alone.merge": { $0.project.alone.merge = false },
        "Alone.previews": { $0.project.alone.previews = false },
        "Alone.production": { $0.project.alone.production = true },
        "TeamDraft.name": { $0.draft.name = "Other" },
        "TeamDraft.description": { $0.draft.description = "Other." },
        "TeamDraft.summary": { $0.draft.summary = "Other." },
        "TeamDraft.mode": { $0.draft.mode = .flat },
        "TeamDraft.director": { $0.draft.director = "qa" },
        "TeamDraft.account": { $0.draft.account = "studio" },
        "TeamDraft.budget": { $0.draft.budget = 5 },
        "TeamDraft.roles": { $0.leaving = "qa" },
        "TeamDraft.extra": { $0.draft.extra = ["skills/till/SKILL.md": "---\nname: till\ndescription: d\n---\n\nx\n"] },
        "Role.slug": { $0.draft.roles[2].slug = "scribe" },
        "Role.name": { $0.draft.roles[1].name = "Tester" },
        "Role.title": { $0.draft.roles[1].title = "Engineer" },
        "Role.instructions": { $0.draft.roles[1].instructions = "Other." },
        "Role.reportsTo": { $0.draft.roles[2].reportsTo = "qa" },
        "Role.skills": { $0.draft.roles[1].skills = ["till"] },
        "Role.settings": { $0.draft.roles[0].settings.tokens = 5 },
        "Role.on": { $0.draft.roles[2].on = false },
        "RoleSettings.agent": { w in all(&w) { $0.agent = .codex } },
        "RoleSettings.wake": { w in all(&w) { $0.wake = .timer; $0.every = 1 } },
        "RoleSettings.every": { w in all(&w) { $0.wake = .timer; $0.every = 1440 } },
        "RoleSettings.runs": { w in all(&w) { $0.runs = .tmux } },
        "RoleSettings.permissions": { w in all(&w) { $0.permissions = .skip } },
        "RoleSettings.tokens": { w in all(&w) { $0.tokens = 1 } },
        "RoleSettings.host": { w in all(&w) { $0.host = .mac } },
        // A role that only checks (E-M6, D380): qa, which nobody reports to.
        "RoleSettings.check": { $0.draft.roles[1].settings.check = true },
        "Team.mode": { $0.draft.mode = .flat },
        "Team.director": { $0.draft.director = "qa" },
        "Team.directorSession": { $0.session = "11111111-2222-4333-8444-555555555555" },
        "Team.account": { $0.draft.account = "studio" },
        "Team.folder": { turn(&$0) { $0.folder = nil } },
        "Team.roles": { $0.leaving = "qa" },
        "Team.adapter": { turn(&$0) { $0.adapter = .claude } },
        "Team.command": { turn(&$0) { $0.command = "/bin/false" } },
        "Team.configDir": { turn(&$0) { $0.configDir = "/srv/.claude-studio" } },
        "Team.maxTurns": { turn(&$0) { $0.maxTurns = 7 } },
        "Team.tokens": { turn(&$0) { $0.tokens = 9 } },
        // The program itself: a link is not taken for one (p-roles, the stricter of the two).
        "Team.onHired": { turn(&$0) { $0.onHired = URL(fileURLWithPath: "/bin/true").resolvingSymlinksInPath().path } },
        "Team.timeoutSeconds": { turn(&$0) { $0.timeoutSeconds = 11 } },
        "Team.inactivitySeconds": { turn(&$0) { $0.inactivitySeconds = 120 } },
        "Team.model": { turn(&$0) { $0.adapter = .claude; $0.model = "sonnet" } },
        "Team.effort": { turn(&$0) { $0.adapter = .claude; $0.effort = "low" } },
        "Team.settings": { turn(&$0) { $0.adapter = .codex; $0.settings = ["search": .bool(true)] } },
        // The person's choice of whom they talk to, and one that ended (T-O12).
        "Team.primary": { turn(&$0) { $0 = TeamsConfig.choosing(hand($0, director: "qa"), primary: "qa") ?? $0 } },
        "Team.primaryInitialized": { turn(&$0) { $0 = TeamsConfig.ending(TeamsConfig.choosing(hand($0, director: "qa"), primary: "qa") ?? $0, role: "qa") } },
    ]

    static func all(_ w: inout World, _ body: (inout RoleSettings) -> Void) {
        for i in w.draft.roles.indices { body(&w.draft.roles[i].settings) }
    }

    /// What the person sets by hand in teams.json.
    static func turn(_ w: inout World, _ body: (inout TeamsConfig.Team) -> Void) {
        var entry = w.entry ?? TeamsConfig.Team(mode: .org, director: "lead", folder: "keep", adapter: .command, command: "/bin/true")
        body(&entry)
        w.entry = entry
    }

    /// The hand's entry with another director, its other settings kept.
    static func hand(_ e: TeamsConfig.Team, director: String) -> TeamsConfig.Team {
        TeamsConfig.Team(mode: e.mode, director: director, folder: e.folder, adapter: e.adapter, command: e.command)
    }

    /// What the sheet makes: the new project's files and script, the team's files.
    static func sheet(_ w: World) -> String {
        var project = w.project
        project.team = project.team ?? nil
        return ([project.script, project.plan.joined(separator: "\n"), project.folder]
            + [project.baseFiles, project.teamFiles ?? [:], w.draft.files(slug: "shop")].map { $0.sorted { $0.key < $1.key }.map { "\($0.key)\n\($0.value)" }.joined(separator: "\n") })
            .joined(separator: "\n—\n")
    }

    /// What lampd does with it: where a role's question goes, whom a wake is for and what it
    /// runs, whom a gift reaches, where a leaving role's items go, who is told of silence,
    /// what nobody will pick up. Ids and folders of the run are taken out; an item's account
    /// is a label and is not an act.
    static func engine(_ w: World) -> String {
        let p = ExecutorSuite.home(), folder = ExecutorSuite.folder(p)
        var out: [String] = []
        let store = RegistroStore(paths: p)
        // An account the person registered here (T-H15, J3): a team put on it signs its runs in from its folder.
        let studio = p.home + "/.claude-studio"
        try? FileManager.default.createDirectory(atPath: studio, withIntermediateDirectories: true)
        _ = TeamAccount.set(paths: p, name: "studio", folder: studio, forget: false, caller: .person)
        let applied = TeamCommand.apply(paths: p, folder: folder, change: .init(files: w.draft.files(slug: "shop"), directorSession: w.session), now: t0)
        guard applied.code == 0 else { return "not applied: \(applied.text)" }
        var config = TeamsConfig.load(p.teamsFile)
        guard var entry = config.projects["shop"] else { return "not registered" }
        entry.adapter = w.entry?.adapter ?? .command
        entry.command = w.entry?.command ?? "/bin/true"
        // The folder of the team's account, as apply found it, unless the hand writes one.
        if let hand = w.entry { entry.configDir = hand.configDir }
        entry.maxTurns = w.entry?.maxTurns
        entry.tokens = w.entry?.tokens
        entry.onHired = w.entry?.onHired.map { _ in
            // A program of the person's own, a regular file: the hook refuses a link (an agent could repoint
            // one), and /bin/true is a link on many machines.
            let program = URL(fileURLWithPath: p.teamsFile).deletingLastPathComponent().appendingPathComponent("on-hired").path
            _ = FileManager.default.createFile(atPath: program, contents: Data("#!/bin/sh\nexit 0\n".utf8), attributes: [.posixPermissions: 0o755])
            return program
        }
        entry.timeoutSeconds = w.entry?.timeoutSeconds
        entry.inactivitySeconds = w.entry?.inactivitySeconds
        entry.model = w.entry?.model
        entry.effort = w.entry?.effort
        entry.settings = w.entry?.settings
        if let hand = w.entry, hand.folder == nil { entry.folder = nil }
        // The primary, as the hand left it: none said keeps what the team's apply crowned.
        if let hand = w.entry, hand.primaryInitialized != nil {
            let chosen = hand.primary.flatMap { TeamsConfig.choosing(entry, primary: $0) } ?? entry
            entry = hand.primary == nil ? TeamsConfig.ending(TeamsConfig.choosing(entry, primary: entry.primaryRole ?? "lead") ?? entry, role: entry.primaryRole ?? "lead") : chosen
        }
        config.projects["shop"] = entry
        try? config.encoded().write(to: URL(fileURLWithPath: p.teamsFile))
        ExecutorSuite.config(p, #"{"executor":true,"teams":["shop"]}"#)
        // Where the questions go.
        for (role, at) in [("qa", t0), ("lead", t0 + 1)] {
            TeamSuite.write(p, ["new", "--kind", "question", "--project", "shop", "--role", role, "--title", "From \(role)?", "--id", "q-\(role)"], at: at)
            let item = store.state()["q-\(role)"]?.item
            out.append("question of \(role): \(item?.kind.rawValue ?? "none")")
        }
        out.append("gift reaches \(ItemReach(paths: p, state: store.state()).conversation(of: "lead", project: "shop") ?? "nobody")")
        out.append("gift reaches \(ItemReach(paths: p, state: store.state()).conversation(of: "qa", project: "shop") ?? "nobody")")
        // Whom lampd wakes, and what it runs.
        let fake = ExecutorSuite.FakeLauncher(paths: p)
        let round = RegistroRound(paths: p, waker: TeamWaker(paths: p, executor: ExecutorSuite.executor(p, fake)))
        for at in [60.0, 180, 2400, 7200] { _ = try? round.run(now: t0 + at) }
        for task in TaskLedger(paths: p).snapshot().all {
            let s = task.spec
            out.append("run of \(task.team?.role ?? "?"): \(s.adapter.rawValue) folder \(s.folder == folder) turns \(s.maxTurns.map(String.init) ?? "-") "
                       + "tokens \(s.tokenBudget.map(String.init) ?? "-") config \(s.configDir ?? "-") "
                       + "timeout \(s.timeoutSeconds.map { "\($0)" } ?? "-") still \(s.inactivitySeconds.map { "\($0)" } ?? "-") model \(s.model ?? "-") effort \(s.effort ?? "-") command \(s.command ?? "-") session \(s.session ?? "-") settings \(s.settings.map { $0.keys.sorted().joined(separator: ",") } ?? "-")\n\(s.instructions)")
        }
        out.append("units \(fake.units.map { $0.command.joined(separator: " ") }.count)")
        // Whether a role only checks, as lampd reads it before its item verbs and its wakes (D381, D382).
        if RoleAssignDesk(paths: p).checks("shop/qa") { out.append("qa checks: true") }
        for entry in store.state().all where entry.item.author == "lampd" || entry.item.kind == .problem {
            out.append("told: \(entry.item.kind.rawValue) \(entry.item.title) · \(entry.item.detail ?? "")")
        }
        // A role ready by the person's yes: whom of theirs is told.
        let hire = RoleHireDesk.Hire(item: "q-lead", role: "lead", project: "shop", answeredAt: t0,
                                     proposal: RoleProposal(role: "lead", name: "Lead", why: "w", instructions: "i", tokens: 1), tries: 1, state: .ready, reason: nil, updatedAt: t0)
        RoleHiredHook(paths: p, now: { t0 + 7900 }).call(hire) { _ in }
        out.append("hired: \(store.state()["q-lead"]?.thread.last?.message.text ?? "nobody is told")")
        // Who leaves, and where what it held goes.
        if let slug = w.leaving {
            var next = w.draft
            if let i = next.roles.firstIndex(where: { $0.slug == slug }) { next.roles[i].on = false }
            _ = TeamCommand.apply(paths: p, folder: folder, change: .init(files: next.files(slug: "shop"), remove: [slug]), now: t0 + 8000)
            let held = store.state()["q-\(slug)"]
            out.append("left: \(held?.item.owner.role ?? "-") to \(held?.ownerGoneTo ?? "nobody")")
        }
        // Whom the person talks to there (T-O12): lampd's own words, and its chat.
        out.append("primary: " + (TeamFolderCommand.run(["team", "primary", "--project", "shop"], paths: p, input: { Data() }, asker: .person, now: t0)?.text ?? "-"))
        out.append("chat with " + ((try? ChatDesk(paths: p, now: { t0 }).open("shop").0.role) ?? "nobody"))
        return out.joined(separator: "\n").replacingOccurrences(of: p.home, with: "~")
    }

    static let suite = TestSuite("lampd: every key of a team", [

        TestCase("The list is the model: every stored key is in it, every key in it is driven") { t in
            guard let registry else { return t.fail("Contracts/team-keys.json was not read") }
            let w = world()
            // Where the draft came from is not a key of the team.
            let own: Set<String> = ["source", "before"]
            let models: [(String, Any)] = [("NewProject", w.project), ("Alone", w.project.alone), ("TeamDraft", w.draft), ("Role", w.draft.roles[0]),
                                           ("RoleSettings", w.draft.roles[0].settings), ("Team", TeamsConfig.Team(mode: .org, director: "lead"))]
            for (type, value) in models {
                let have = Set(Mirror(reflecting: value).children.compactMap(\.label)).subtracting(own)
                let said = Set(registry.keys.keys.filter { $0.hasPrefix(type + ".") }.map { String($0.dropFirst(type.count + 1)) })
                t.expectEqual(have, said, type)
            }
            t.expectEqual(Set(turns.keys), Set(registry.keys.keys), "each driven")
        },

        TestCase("A key that says it acts changes what the engine does; one that says nothing reads it changes nothing but the file") { t in
            guard let registry else { return t.fail("Contracts/team-keys.json was not read") }
            var base = world()
            base.draft = world().draft
            let still = engine(base), paper = sheet(base)
            t.expect(still.contains("run of lead: command") && still.contains("question of qa: blocked"), "the engine is running: \(still)")
            t.expectEqual(engine(base), still, "the same twice, or nothing here means anything")
            // A leaving role is seen against one that stays.
            for (key, spec) in registry.keys.sorted(by: { $0.key < $1.key }) {
                guard let turn = turns[key] else { continue }
                var changed = base
                turn(&changed)
                let after = engine(changed), acts = after != still, writes = sheet(changed) != paper
                switch spec.effect {
                case "engine":
                    t.expect(spec.seen?.isEmpty == false, "\(key): what the engine does with it is not said")
                    for line in spec.seen ?? [] {
                        t.expect(after.contains(line) && !still.contains(line), "\(key): changed, lampd is not seen to do «\(line)»:\n\(after)")
                    }
                    t.expect(acts, "\(key) says the engine reads it: changing it changes nothing lampd does")
                case "none":
                    t.expect(!acts || spec.kept != nil, "\(key) says nothing reads it, and the engine does something else: open it, with its reader")
                    t.expect(writes || key == "NewProject.fallback" , "\(key) is not even kept")
                default: t.expect(writes, "\(key) says it makes a file: changing it changes none")
                }
            }
        },

        TestCase("What nothing reads comes back as it was written, through lampd's own apply (no value is lost)") { t in
            let p = ExecutorSuite.home(), folder = ExecutorSuite.folder(p)
            var w = world()
            all(&w) { $0.agent = .opencode; $0.wake = .timer; $0.every = 30; $0.runs = .tmux; $0.permissions = .skip; $0.tokens = 7; $0.host = .mac }
            w.draft.account = "studio"
            w.draft.budget = 3_000_000
            t.expectEqual(TeamCommand.apply(paths: p, folder: folder, change: .init(files: w.draft.files(slug: "shop")), now: t0).code, 0)
            let read = TeamFolder.read(folder: folder).files
            guard let team = TeamFormat.check(files: read, folder: "shop").team else { return t.fail("not read") }
            for role in w.draft.roles { t.expectEqual(team.role(role.slug)?.settings, role.settings, role.slug) }
            var next = TeamDraft(team, files: read)
            next.addRole(name: "Growth")
            t.expectEqual(TeamCommand.apply(paths: p, folder: folder, change: .init(files: next.files(slug: "shop")), now: t0).code, 0)
            let again = TeamFolder.check(folder: folder).team
            for slug in ["lead", "qa", "writer"] { t.expectEqual(again?.role(slug)?.settings, team.role(slug)?.settings, slug) }
            t.expectEqual(again?.account, "studio")
            t.expectEqual(again?.budget, 3_000_000)
        },
    ])
}
