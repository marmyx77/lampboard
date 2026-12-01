// Ported from Paperclip (github.com/paperclipai/paperclip),
// cli/src/commands/client/teams.ts and server/src/services/teams-catalog.ts,
// `previewCatalogTeamImport` and `installCatalogTeam`, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a folder in place of a company; applied only when the person says so.
// See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// `lampd team catalog`, `inspect`, `preview` and `install`: a team chosen, what it
/// would do, and done.
enum TeamInstallCommand {

    typealias Output = TeamCommand.Output

    static let values: Set<String> = ["folder", "conflict", "role", "under", "name", "agent", "account", "zone", "files"]
    static let repeated: Set<String> = ["role", "name", "agent"]
    static let flags: Set<String> = ["json", "no-projects", "paused", "external", "unpinned"]
    static let usage = "[--role r]… [--no-projects] [--under r] [--conflict rename|skip] [--name r=n]… [--agent r=a]… [--account a] [--zone z] [--paused] [--external] [--unpinned] [--files n] [--json]"

    struct Package {
        var files: [String: String]
        var skills: [String: Data]
        var from: String
        var origin: CatalogOrigin?
    }

    // MARK: where it comes from

    static func package(_ word: String, _ g: SkillCommand.Given, git: GitSource) throws -> Package {
        let bytes: [String: Data], from: String
        if word.hasSuffix(".zip"), word.hasPrefix("/") {
            guard let data = FileManager.default.contents(atPath: word) else { throw SkillShelf.Problem("\(word) could not be read") }
            (bytes, from) = (try ZipArchive.read(data).files, word)
        } else if word.hasPrefix("https://") {
            let tree = try git.team(try RepositoryAddress.parse(word))
            (bytes, from) = (tree.files, "\(tree.locator) at \(tree.commit)")
        } else {
            let team = try carried(word)
            let files = CarriedTeams.files(team)
            return Package(files: files, skills: files.filter { $0.key.hasPrefix("skills/") }.mapValues { Data($0.utf8) }, from: team.key, origin: CatalogOrigin(id: team.id, key: team.key, hash: team.contentHash))
        }
        let expected = try g.one("files").map { raw -> Int in
            guard let n = Int(raw) else { throw SkillCommand.Usage(text: "--files is a number") }
            return n
        }
        let taken = TeamPackageFiles.take(bytes, expected: expected)
        guard taken.problems.isEmpty else { throw SkillShelf.Problem((taken.problems.map { "refused: \($0)" } + ["nothing written"]).joined(separator: "\n")) }
        let audited = SkillAudit.team(taken.skills)
        guard audited.isEmpty else { throw SkillShelf.Problem((audited.map { "refused: \($0)" } + ["nothing written"]).joined(separator: "\n")) }
        return Package(files: taken.files, skills: taken.skills, from: from, origin: nil)
    }

    static func carried(_ ref: String) throws -> CatalogTeam {
        switch CatalogLookup.look(ref, CarriedTeams.teams) {
        case .one(let team): return team
        case .ambiguous(let keys): throw SkillShelf.Problem("\(ref) is more than one, say which: \(keys.joined(separator: ", "))")
        case .none: throw SkillShelf.Problem("\(ref) is no carried team, zip or address")
        }
    }

    // MARK: the plan

    static func options(_ g: SkillCommand.Given, carried: Bool) throws -> TeamInstallPlan.Options {
        var o = TeamInstallPlan.Options()
        o.carried = carried
        if let raw = g.one("conflict") {
            guard let c = TeamInstallPlan.OnConflict(rawValue: raw) else { throw SkillCommand.Usage(text: "--conflict is rename or skip") }
            o.onConflict = c
        }
        if let roles = g.options["role"] { o.roles = Set(roles.filter { !$0.isEmpty }) }
        o.withProjects = g.options["no-projects"] == nil
        (o.under, o.account, o.zone) = (g.one("under"), g.one("account"), g.one("zone"))
        o.paused = g.options["paused"] != nil
        o.policy = SkillNeed.Policy(external: g.options["external"] != nil, unpinnedOptional: g.options["unpinned"] != nil)
        func pairs(_ name: String) throws -> [(String, String)] {
            try (g.options[name] ?? []).map { raw in
                guard let equals = raw.firstIndex(of: "="), equals != raw.startIndex, raw.index(after: equals) != raw.endIndex else { throw SkillCommand.Usage(text: "--\(name) is role=value") }
                return (String(raw[..<equals]), String(raw[raw.index(after: equals)...]))
            }
        }
        o.names = Dictionary(try pairs("name"), uniquingKeysWith: { $1 })
        for (role, raw) in try pairs("agent") {
            guard let agent = RoleSettings.Agent(rawValue: raw) else { throw SkillCommand.Usage(text: "--agent is role=\(RoleSettings.Agent.allCases.map(\.rawValue).joined(separator: "|"))") }
            o.agents[role] = agent
        }
        return o
    }

    static func current(_ folder: String) throws -> [String: String] {
        guard FileManager.default.fileExists(atPath: folder) else { return [:] }
        let (files, problems) = TeamFolder.read(folder: folder)
        guard problems.isEmpty else { throw SkillShelf.Problem(problems.map { "✗ \($0)" }.joined(separator: "\n")) }
        return files
    }

    static func run(_ verb: String, _ g: SkillCommand.Given, _ folder: String, _ arguments: [String], paths: LampDPaths, git: GitSource, asker: RoutineAsker, now: Date) throws -> Output {
        let p = try package(g.words.first ?? "", g, git: git)
        let had = try current(folder)
        let env = FileManager.default.fileExists(atPath: folder) ? try TeamFolderCommand.env(folder) : ""
        var plan = TeamInstallPlan.make(p.files, into: had, folder: (folder as NSString).lastPathComponent, known: SkillStore(paths: paths).known(), env: env, options: try options(g, carried: p.origin != nil))
        if had[TeamFormat.entry] == nil, let origin = p.origin, let sidecar = plan.files[TeamFormat.sidecar] { plan.files[TeamFormat.sidecar] = stamped(sidecar, origin) }
        let json = g.options["json"] != nil
        if verb == "preview" || !plan.errors.isEmpty {
            let text = json ? try RoutineCommand.encoded(plan.payload).text : (["\(plan.name) from \(p.from)"] + plan.lines + [plan.errors.isEmpty ? "nothing is written: this is a preview" : "nothing written in \(folder)"]).joined(separator: "\n")
            return Output(text: text, code: plan.errors.isEmpty ? 0 : 1)
        }
        guard asker.isPerson else { return try request(plan, p, arguments, folder, paths: paths, asker: asker, now: now) }
        try TeamFolderCommand.clear(plan.files.keys.sorted(), in: folder)
        try TeamFolder.writeNew(plan.files, to: folder)
        return try finish(plan, p, g, folder, paths: paths, now: now, json: json)
    }

    static func stamped(_ sidecar: String, _ origin: CatalogOrigin) -> String {
        var fields = Frontmatter.yaml(sidecar)
        fields["origin"] = .map(["id": .string(origin.id), "key": origin.key.map(Frontmatter.Value.string) ?? .null, "hash": origin.hash.map(Frontmatter.Value.string) ?? .null])
        return YamlWriter.text(.map(fields), first: ["schema", "mode", "director", "account", "budget", "origin", "roles"])
    }

    // MARK: asked for (F31)

    /// An agent's install is not done: the person is asked, with the plan, once for
    /// the same one, and what does it is a line they run.
    // theirs: cli/src/commands/client/teams.ts#requestInstallApproval at dadbc495
    private static func request(_ plan: TeamInstallPlan, _ p: Package, _ arguments: [String], _ folder: String, paths: LampDPaths, asker: RoutineAsker, now: Date) throws -> Output {
        guard case .role(let project, let role) = asker else { return Output(text: "only the person installs a team, or a role asks for it from its own run", code: 1) }
        let line = "lampd " + arguments.map { $0.range(of: #"^[A-Za-z0-9_./:=@%+,-]+\z"#, options: .regularExpression) != nil ? $0 : "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
        let key = "team-install:" + CatalogInventory.sha256(Data(line.utf8)), store = RegistroStore(paths: paths)
        if let had = store.state().all.first(where: { $0.item.idempotencyKey == key && $0.isOpen }) { return Output(text: "asked already: \(had.item.id)", code: 0) }
        var item = RegistroItem(id: "i-" + UUID().uuidString.lowercased().prefix(12), kind: .onlyYou, title: "Install \(plan.name) in \((folder as NSString).lastPathComponent)?", detail: plan.lines.joined(separator: "\n"),
                                owner: ItemOwner(project: project, role: role), account: "default", author: role, source: ItemSource(text: "\(role) asks for \(p.from)", via: "lampd team install"), createdAt: now)
        item.idempotencyKey = key
        item.steps = [ItemStep(text: "Install it", command: line)]
        try store.append(RegistroEvent(at: now, .created(item)))
        return Output(text: "the person installs a team: asked, with its plan (\(item.id)). Go on with other work", code: 0)
    }

    // MARK: done

    /// Applied, when it was asked; then its skills kept and its routines made. What
    /// fails after the files are there is a warning, and what was made is said.
    private static func finish(_ plan: TeamInstallPlan, _ p: Package, _ g: SkillCommand.Given, _ folder: String, paths: LampDPaths, now: Date, json: Bool) throws -> Output {
        var lines = ["\(plan.name) from \(p.from), written in \(folder)"] + plan.roles.map { "· role \($0.becomes): \($0.action.rawValue)" }
        var warnings = plan.warnings
        for need in plan.inputs where need.input.required && !need.isSet { warnings.append("it needs \(need.input.key): lampd team inputs") }
        if g.options["apply"] != nil {
            let applied = TeamCommand.apply(paths: paths, folder: folder, change: nil, now: now)
            guard applied.code == 0 else { return Output(text: (lines + [applied.text]).joined(separator: "\n"), code: applied.code) }
            lines += applied.text.split(separator: "\n").map { "· \($0)" }
            let made = try routines(plan, (folder as NSString).lastPathComponent, paths: paths, now: now)
            lines += made.lines
            warnings += made.warnings
            let arrived = arrive(plan, folder: folder, paths: paths, paused: g.options["paused"] != nil, now: now)
            lines += arrived.lines
            warnings += arrived.warnings
        } else {
            warnings.append("not applied: lampd team apply --folder \(folder)")
            if !plan.routines.isEmpty { warnings.append("\(plan.routines.count) recurring: made when it is applied, lampd team routines --folder \(folder)") }
        }
        return Output(text: (lines + warnings.map { "· \($0)" }).joined(separator: "\n"), code: 0)
    }

    /// A team's recurring tasks become routines: each once, by its slug; what cannot
    /// be made is said and the others go on.
    static func routines(_ plan: TeamInstallPlan, _ project: String, paths: LampDPaths, now: Date) throws -> (lines: [String], warnings: [String]) {
        guard !plan.routines.isEmpty else { return ([], []) }
        let desk = try RoutineDesk(paths: paths, now: { now })
        var lines: [String] = [], warnings: [String] = []
        let had = Set(try desk.list(project: project).filter { $0.state != .archived }.map(\.title))
        for r in plan.routines {
            guard !had.contains(r.title) else {
                warnings.append("routine \(r.title) is here already")
                continue
            }
            do {
                let made = try desk.bring(r, project: project, by: "team install")
                lines.append("· routine \(made.title): \(made.id), \(made.state.rawValue)")
            } catch { warnings.append("routine \(r.title) was not made: \(error)") }
        }
        return (lines, warnings)
    }

    // MARK: what the team brings besides its files

    /// After it is applied: its roles paused when asked (T-F27); its first PROJECT.md the
    /// project's goal when it has none (T-F19); each one-off TASK.md a work item given to
    /// its assignee (T-F21). What cannot be done is said, and the rest goes on.
    static func arrive(_ plan: TeamInstallPlan, folder: String, paths: LampDPaths, paused: Bool, now: Date) -> (lines: [String], warnings: [String]) {
        let project = (folder as NSString).lastPathComponent
        var lines: [String] = [], warnings: [String] = []
        if paused {
            let keeper = RoleKeeper(paths: paths, runs: SystemdRoleRuns(paths: paths, environment: ProcessInfo.processInfo.environment) ?? NoRoleRuns(), now: { now })
            for step in plan.roles where [.create, .rename, .replace].contains(step.action) {
                let out = RoleCommand.ask(.pause, project: project, role: step.becomes, caller: .person, keeper: keeper)
                if out.code == 0 || out.code == 3 { lines.append("· role \(step.becomes): paused, as asked (lampd role resume --project \(project) --all)") }
                else { warnings.append("\(step.becomes) was not paused: \(out.text)") }
            }
        }
        let team = TeamsConfig.load(paths.teamsFile).projects[project]
        let roles = Set((team?.roles ?? []) + [team?.director].compactMap { $0 })
        if let first = plan.projects.first(where: { $0.action != .reuse }),
           let text = try? String(contentsOfFile: folder + "/projects/\(first.becomes)/PROJECT.md", encoding: .utf8) {
            let fields = Frontmatter.parse(text).fields
            let words = (fields["description"]?.text ?? fields["name"]?.text ?? first.name).trimmingCharacters(in: .whitespacesAndNewlines)
            let owner = fields["owner"]?.text ?? fields["leadAgent"]?.text
            if GoalStore(paths: paths).goal(project) == nil, !words.isEmpty {
                let said = GoalCommand.set(paths: paths, project: project, edit: ProjectGoal.Edit(text: words, owner: owner.flatMap { roles.contains($0) ? $0 : nil }), caller: .person, now: now)
                if said.code == 0 { lines.append("· goal of \(project), from \(first.name): \(said.text)") } else { warnings.append("its goal was not set: \(said.text)") }
            } else if !words.isEmpty {
                lines.append("· \(first.name) is a part of \(project): its goal stays as you set it")
            }
        }
        for step in plan.tasks {
            guard let text = try? String(contentsOfFile: folder + "/" + step.becomes, encoding: .utf8) else { continue }
            let doc = Frontmatter.parse(text)
            guard !TeamRoutine.isRecurring(doc.fields) else { continue }
            guard let role = doc.fields["assignee"]?.text, roles.contains(role) else {
                warnings.append("task \(step.name) has nobody to do it: it stays a file (\(step.becomes))")
                continue
            }
            let id = "task-\(TaskExecutor.slug(project))-\(TaskExecutor.slug(step.slug))"
            let store = RegistroStore(paths: paths)
            if store.state()[id] == nil {
                let item = RegistroItem(id: id, kind: .question, title: step.name, detail: doc.body.trimmingCharacters(in: .whitespacesAndNewlines),
                                        owner: ItemOwner(project: project, role: role), account: team?.account ?? "default", author: "you",
                                        source: ItemSource(text: "A task the team brought: \(step.becomes)", via: "lampd team install"), createdAt: now)
                do { try store.append(RegistroEvent(at: now, .created(item))) } catch { warnings.append("task \(step.name) was not made: \(error)"); continue }
            }
            do {
                let given = try WorkCommand.assign(paths, id, to: role, backlog: false, priority: nil, .person, executor: { nil }, now: now)
                if given.code == 0 { lines.append("· task \(step.name): \(given.text)") } else { warnings.append("task \(step.name) was not given: \(given.text)") }
            } catch { warnings.append("task \(step.name) was not given: \(error)") }
        }
        return (lines, warnings)
    }

    // MARK: the catalog

    static func catalog(_ g: SkillCommand.Given) throws -> Output {
        let kind = try g.one("kind").map { raw -> CatalogKind in
            guard let k = CatalogKind(rawValue: raw) else { throw SkillCommand.Usage(text: "--kind is bundled or optional") }
            return k
        }
        if g.options["installed"] != nil {
            let folder = try TeamFolderCommand.folder(g)
            let origin = TeamFolder.check(folder: folder).team?.origin
            let rows = InstalledTeam.list([origin], catalog: CarriedTeams.teams)
            if g.options["json"] != nil { return try RoutineCommand.encoded(rows) }
            return Output(text: rows.isEmpty ? "nothing from the catalog is in \(folder)" : rows.map { "\($0.id)  \($0.present ? ($0.outOfDate ? "out of date" : "up to date") : "gone from the catalog")" }.joined(separator: "\n"), code: 0)
        }
        let teams = CatalogLookup.search(CarriedTeams.teams, g.one("search"), kind: kind, category: g.one("category"))
        if g.options["json"] != nil { return try RoutineCommand.encoded(teams) }
        return Output(text: teams.isEmpty ? "nothing found" : teams.map { "\($0.key)  \($0.name): \($0.counts.agents) roles, \($0.counts.routines) recurring" }.joined(separator: "\n"), code: 0)
    }

    static func inspect(_ g: SkillCommand.Given) throws -> Output {
        let team = try carried(g.words.first ?? "")
        if g.options["json"] != nil { return try RoutineCommand.encoded(team) }
        return Output(text: ["\(team.name) (\(team.key))", team.description, "roles: \(team.roles.joined(separator: ", "))", "projects: \(team.projects.joined(separator: ", "))",
                             "skills: \(team.skills.map(\.ref).joined(separator: ", "))", "recurring: \(team.counts.routines)", "trust: \(team.trust.rawValue)"].joined(separator: "\n"), code: 0)
    }
}

/// What another caller makes of a plan.
public enum TeamInstallVerbs {
    public static func routines(_ plan: TeamInstallPlan, _ project: String, paths: LampDPaths, now: Date = Date()) throws -> (lines: [String], warnings: [String]) {
        try TeamInstallCommand.routines(plan, project, paths: paths, now: now)
    }
}
