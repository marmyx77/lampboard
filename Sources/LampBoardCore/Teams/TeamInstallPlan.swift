// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/company-portability.ts, the plan of `previewImport` (`uniqueSlug`,
// `uniqueNameBySlug`, the collisions and the selection), and
// server/src/services/teams-catalog.ts, `prepareCatalogTeamSource`, at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: files in, files out; a team's folder in place of a company. See Ported/PAPERCLIP.md.
import Foundation

/// What installing a team into a folder comes to, worked out whole before a file
/// is written (F17, F18, F23–F25).
public struct TeamInstallPlan: Sendable, Equatable {

    public enum OnConflict: String, Codable, Sendable, CaseIterable { case rename, skip, replace }
    public enum Action: String, Codable, Sendable { case create, rename, skip, replace, reuse }

    public struct Step: Codable, Sendable, Equatable {
        public var slug: String
        public var name: String
        public var action: Action
        /// What it is called here.
        public var becomes: String
    }

    public struct Options: Sendable {
        public var onConflict: OnConflict = .rename
        /// The roles wanted; nil is all of them, empty none.
        public var roles: Set<String>?
        public var withProjects = true
        /// The role there already that the team's own root ones report to.
        public var under: String?
        public var names: [String: String] = [:]
        /// A role's agent, said by the person.
        public var agents: [String: RoleSettings.Agent] = [:]
        public var account: String?
        /// Its roles and its routines start paused (F27).
        public var paused = false
        /// Carried by the program itself: what it asks for is the program's.
        public var carried = false
        public var zone: String?
        public var policy = SkillNeed.Policy()
        public init() {}
    }

    public init() {}

    public var name = ""
    public var roles: [Step] = []
    public var projects: [Step] = []
    public var tasks: [Step] = []
    public var skills: [SkillNeed] = []
    public var routines: [TeamRoutine] = []
    public var inputs: [TeamNeeds.Need] = []
    public var warnings: [String] = []
    public var errors: [String] = []
    /// The files to write, under the folder; what is there and stays is not among them.
    public var files: [String: String] = [:]
    /// The files there already that the plan writes over: none, and kept in what is shown.
    public var replaced: [String] = []

    // MARK: names

    /// `cto`, `cto-2`: the first that nobody has.
    // theirs: server/src/services/company-portability.ts#uniqueSlug at dadbc495
    public static func unique(_ base: String, _ taken: Set<String>) -> String {
        var n = 2, out = base
        while taken.contains(out) { (out, n) = ("\(base)-\(n)", n + 1) }
        return out
    }

    /// `Paperclip (2)`: past every one taken, however it is written.
    // theirs: server/src/services/company-portability.ts#dedupeImportedCompanyName at dadbc495
    public static func uniqueName(_ base: String, _ taken: [String]) -> String {
        func flat(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let had = Set(taken.map(flat))
        var n = 2, out = base
        while had.contains(flat(out)) { (out, n) = ("\(base) (\(n))", n + 1) }
        return out
    }

    // MARK: the plan

    /// - Parameters:
    ///   - package: the team's files, read and judged already (`TeamPackageFiles`).
    ///   - current: the files of the team the folder has; empty when it has none.
    ///   - known: the skills there are, by slug.
    public static func make(_ given: [String: String], into current: [String: String], folder: String, known: Set<String>, env: String = "", options: Options = Options()) -> TeamInstallPlan {
        var plan = TeamInstallPlan()
        let package = withSidecar(given)
        let alone = TeamFormat.check(files: package, skills: known)
        plan.name = alone.team?.name ?? folder
        guard alone.isValid, let team = alone.team else {
            plan.errors = alone.problems.map(\.description)
            return plan
        }
        let wanted = options.roles ?? Set(team.roles.map(\.slug))
        for odd in wanted.subtracting(team.roles.map(\.slug)).sorted() { plan.errors.append("the team has no role \(odd)") }
        for odd in Set(options.agents.keys).union(options.names.keys).subtracting(wanted).sorted() { plan.errors.append("\(odd) is not among the roles taken") }
        plan.unsafe(team, options, wanted)
        var build = Build(package: package, current: current, folder: folder, team: team, wanted: wanted, options: options)
        build.run(&plan)
        plan.adapters(team, options, wanted)
        plan.prepare(package, team, known, wanted, options)
        guard plan.errors.isEmpty else { return plan }
        let merged = current.merging(plan.files) { $1 }
        let check = TeamFormat.check(files: merged, folder: folder, skills: known)
        plan.errors += check.problems.map(\.description)
        plan.inputs = TeamNeeds.of(merged, env: env).needs
        // New files only, and of a team's own kinds: whatever made the plan (D306).
        plan.files = plan.files.filter { current[$0.key] != $0.value }
        for path in plan.files.keys.sorted() {
            if current[path] != nil { plan.errors.append("\(path) is there already: an install writes over nothing") }
            if let why = TeamPackageFiles.refusal(path, plan.files[path]!) { plan.errors.append("\(path) \(why)") }
        }
        return plan
    }

    /// A package with no file of ours: a chart when its roles report to one, flat when they do not.
    static func withSidecar(_ package: [String: String]) -> [String: String] {
        guard package[TeamFormat.sidecar] == nil, let entry = package[TeamFormat.entry] else { return package }
        let reports = package.contains { path, text in
            path.hasSuffix("/AGENTS.md") && Frontmatter.parse(text).fields["reportsTo"]?.text.map { $0 != "null" } == true
        }
        let head = Frontmatter.parse(entry).fields["manager"]?.text.flatMap { $0.split(separator: "/").dropLast().last.map(String.init) }
        let mode = reports ? head.map { "mode: org\ndirector: \($0)\n" } ?? "mode: flat\n" : "mode: flat\n"
        return package.merging([TeamFormat.sidecar: "schema: \(TeamFormat.sidecarSchema)\n\(mode)account: default\n"]) { $1 }
    }

    /// What a team from outside may not ask for itself (F24).
    private mutating func unsafe(_ team: TeamPackage, _ options: Options, _ wanted: Set<String>) {
        if options.onConflict == .replace { errors.append("a role there already is not replaced by a team from outside: rename it, or skip it") }
        guard !options.carried else { return }
        for role in team.roles where wanted.contains(role.slug) {
            if role.settings.agent == .command, options.agents[role.slug] == nil { errors.append("\(role.slug) asks to run a command: a team from outside may not") }
            if role.settings.permissions == .skip { errors.append("\(role.slug) asks to skip permissions: a team from outside may not") }
        }
        for (slug, agent) in options.agents.sorted(by: { $0.key < $1.key }) where agent == .command { errors.append("\(slug): a command is not an agent to choose for a team from outside") }
    }

    /// Roles that say no agent run on Claude, and the plan says so (F25).
    // theirs: server/src/services/teams-catalog.ts#installCatalogTeam (the safe adapter defaults) at dadbc495
    private mutating func adapters(_ team: TeamPackage, _ options: Options, _ wanted: Set<String>) {
        let said = said(package: files[TeamFormat.sidecar] ?? "")
        let without = roles.filter { $0.action == .create || $0.action == .rename }.filter { options.agents[$0.slug] == nil && said[$0.becomes]?.map?["agent"] == nil }.map(\.becomes).sorted()
        if !without.isEmpty { warnings.append("No agent was said for \(without.joined(separator: ", ")): they run on Claude.") }
    }
    private func said(package sidecar: String) -> [String: Frontmatter.Value] { Frontmatter.yaml(sidecar)["roles"]?.map ?? [:] }

    private mutating func prepare(_ package: [String: String], _ team: TeamPackage, _ known: Set<String>, _ wanted: Set<String>, _ options: Options) {
        let doc = Frontmatter.parse(package[TeamFormat.entry] ?? "")
        let needs = SkillNeed.required(doc.fields, own: team.localSkills, roles: team.roles.map(\.slug), known: known).needs
        let prepared = SkillNeed.prepare(needs, kind: .optional, policy: options.policy)
        skills = needs
        warnings += prepared.warnings
        errors += prepared.problems
        guard options.withProjects else { return }
        let read = TeamRoutine.read(files.filter { $0.key.hasPrefix("projects/") })
        errors += read.errors
        warnings += read.warnings
        routines = read.routines.map { r in
            var r = r
            if options.paused { r.paused = true }
            if let zone = options.zone { r.schedules = r.schedules.map { s in s.zone == "UTC" ? Schedule(cron: s.cron, zone: zone, label: s.label) : s } }
            return r
        }
        if options.zone.map({ CronClock.zone($0) == nil }) == true { errors.append("\(options.zone!) is not a time zone") }
    }
}

extension TeamInstallPlan {

    /// The package's files under the names they have here.
    struct Build {
        let package: [String: String], current: [String: String], folder: String, team: TeamPackage, wanted: Set<String>, options: Options
        var roleNames: [String: String] = [:]
        var projectNames: [String: String] = [:]

        static func folders(_ files: [String: String], _ top: String, _ entry: String) -> Set<String> {
            Set(files.keys.compactMap { path in
                let parts = path.split(separator: "/").map(String.init)
                return parts.count == 3 && parts[0] == top && parts[2] == entry ? parts[1] : nil
            })
        }

        mutating func run(_ plan: inout TeamInstallPlan) {
            let isNew = current[TeamFormat.entry] == nil
            let here = Self.folders(current, "agents", "AGENTS.md")
            if let under = options.under, !here.contains(under) { plan.errors.append("there is no role \(under) here to report to") }
            if isNew, options.under != nil { plan.errors.append("a new team reports to nobody") }
            name(here, &plan)
            takeRoles(here, isNew, &plan)
            if options.withProjects { takeProjects(&plan) }
            takeSkills(&plan)
            takeTeam(isNew, &plan)
        }

        private mutating func name(_ here: Set<String>, _ plan: inout TeamInstallPlan) {
            var taken = here
            for role in team.roles.sorted(by: { $0.slug < $1.slug }) where wanted.contains(role.slug) {
                let collides = here.contains(role.slug)
                let action: Action = !collides ? .create : options.onConflict == .skip ? .skip : options.onConflict == .replace ? .replace : .rename
                let becomes = action == .rename ? TeamInstallPlan.unique(role.slug, taken) : role.slug
                taken.insert(becomes)
                roleNames[role.slug] = becomes
                plan.roles.append(Step(slug: role.slug, name: options.names[role.slug] ?? role.name, action: action, becomes: becomes))
            }
            // Whoever is not taken but is here already is that one; else nobody.
            for role in team.roles where !wanted.contains(role.slug) && here.contains(role.slug) { roleNames[role.slug] = role.slug }
        }

        /// Who a role of the package is here: its nearest boss that came, or is here.
        private func boss(of slug: String) -> String? {
            var at = team.role(slug)?.reportsTo, seen: Set<String> = []
            while let name = at, seen.insert(name).inserted {
                if let here = roleNames[name] { return here }
                at = team.role(name)?.reportsTo
            }
            return nil
        }

        private mutating func takeRoles(_ here: Set<String>, _ isNew: Bool, _ plan: inout TeamInstallPlan) {
            let root = isNew ? nil : options.under ?? headOfCurrent
            for step in plan.roles where step.action != .skip {
                for (path, text) in package where path.hasPrefix("agents/\(step.slug)/") {
                    let to = "agents/\(step.becomes)/" + path.dropFirst("agents/\(step.slug)/".count)
                    guard path == "agents/\(step.slug)/AGENTS.md" else {
                        plan.files[to] = text
                        continue
                    }
                    var fields: [String: Frontmatter.Value] = ["name": .string(step.name), "reportsTo": (boss(of: step.slug) ?? root).map(Frontmatter.Value.string) ?? .null]
                    if Frontmatter.parse(text).fields["slug"] != nil || step.action == .rename { fields["slug"] = .string(step.becomes) }
                    plan.files[to] = Self.rewritten(text, fields)
                }
            }
        }

        private var headOfCurrent: String? {
            let sidecar = Frontmatter.yaml(current[TeamFormat.sidecar] ?? "")
            if let director = sidecar["director"]?.text { return director }
            return Frontmatter.parse(current[TeamFormat.entry] ?? "").fields["manager"]?.text.flatMap { ref in
                let parts = ref.split(separator: "/").map(String.init)
                return parts.count >= 2 && parts.last == "AGENTS.md" ? parts[parts.count - 2] : nil
            }
        }

        static func rewritten(_ text: String, _ set: [String: Frontmatter.Value]) -> String {
            let doc = Frontmatter.parse(text)
            if set.allSatisfy({ doc.fields[$0.key] == $0.value || ($0.value == .null && doc.fields[$0.key] == nil) }) { return text }
            var fields = doc.fields
            for (key, value) in set { fields[key] = value == .null && key != "reportsTo" ? nil : value }
            return YamlWriter.header(fields, first: ["name", "slug", "title", "reportsTo", "skills", "assignee", "project", "owner"]) + "\n\n" + doc.body + "\n"
        }

        private mutating func takeProjects(_ plan: inout TeamInstallPlan) {
            let here = Self.folders(current, "projects", "PROJECT.md")
            var taken = here
            for slug in Self.folders(package, "projects", "PROJECT.md").sorted() {
                let collides = here.contains(slug), becomes = collides && options.onConflict == .rename ? TeamInstallPlan.unique(slug, taken) : slug
                taken.insert(becomes)
                projectNames[slug] = becomes
                let action: Action = !collides ? .create : options.onConflict == .rename ? .rename : options.onConflict == .skip ? .reuse : .replace
                let fields = Frontmatter.parse(package["projects/\(slug)/PROJECT.md"]!).fields
                plan.projects.append(Step(slug: slug, name: fields["name"]?.text ?? slug, action: action, becomes: becomes))
                for (path, text) in package where path.hasPrefix("projects/\(slug)/") { take(path, text, slug, becomes, action, &plan) }
            }
            for path in plan.files.keys.sorted() where path.hasSuffix("/TASK.md") {
                let task = Frontmatter.parse(plan.files[path]!).fields
                plan.tasks.append(Step(slug: task["slug"]?.text ?? TeamFormat.slugOf(path), name: task["name"]?.text ?? path, action: .create, becomes: path))
            }
        }

        private mutating func take(_ path: String, _ text: String, _ slug: String, _ becomes: String, _ action: Action, _ plan: inout TeamInstallPlan) {
            let to = "projects/\(becomes)/" + path.dropFirst("projects/\(slug)/".count)
            let fields = Frontmatter.parse(text).fields
            func role(_ key: String) -> [String: Frontmatter.Value] {
                guard let who = fields[key]?.text else { return [:] }
                return [key: roleNames[who].map(Frontmatter.Value.string) ?? .null]
            }
            if path == "projects/\(slug)/PROJECT.md" {
                guard action != .reuse else { return }
                var set = role("owner").merging(role("leadAgent")) { $1 }
                if fields["slug"] != nil || action == .rename { set["slug"] = .string(becomes) }
                plan.files[to] = Self.rewritten(text, set)
            } else if path.hasSuffix("/TASK.md") {
                // A task that is here already stays as it is.
                if action == .reuse, current[to] != nil { return }
                var set = role("assignee")
                if let project = fields["project"]?.text, project == slug { set["project"] = .string(becomes) }
                plan.files[to] = Self.rewritten(text, set)
            } else if action != .reuse || current[to] == nil {
                plan.files[to] = text
            }
        }

        private func takeSkills(_ plan: inout TeamInstallPlan) {
            for (path, text) in package.sorted(by: { $0.key < $1.key }) where path.hasPrefix("skills/") {
                if let had = current[path], had != text { plan.warnings.append("\(path) is here with other words: yours stays.") } else { plan.files[path] = text }
            }
        }

        private func takeTeam(_ isNew: Bool, _ plan: inout TeamInstallPlan) {
            var sidecar = isNew ? Frontmatter.yaml(package[TeamFormat.sidecar] ?? "") : Frontmatter.yaml(current[TeamFormat.sidecar] ?? "")
            let theirs = Frontmatter.yaml(package[TeamFormat.sidecar] ?? "")["roles"]?.map ?? [:]
            var settings = isNew ? [:] : sidecar["roles"]?.map ?? [:]
            for step in plan.roles where step.action != .skip {
                var one = theirs[step.slug]?.map ?? [:]
                if let agent = options.agents[step.slug] { one["agent"] = .string(agent.rawValue) }
                settings[step.becomes] = one.isEmpty ? nil : .map(one)
            }
            if !settings.isEmpty || sidecar["roles"] != nil { sidecar["roles"] = settings.isEmpty ? nil : .map(settings) }
            if isNew {
                sidecar["account"] = .string(options.account ?? "default")
                // It is called as its folder is.
                plan.files[TeamFormat.entry] = TeamFormat.isSlug(folder) && team.slug != folder ? Self.rewritten(package[TeamFormat.entry]!, ["slug": .string(folder)]) : package[TeamFormat.entry]
                if !wanted.isSuperset(of: team.roles.map(\.slug)) { trimmed(&plan, &sidecar) }
            }
            let text = YamlWriter.text(.map(sidecar), first: ["schema", "mode", "director", "account", "budget", "origin", "roles"])
            guard !isNew else { return plan.files[TeamFormat.sidecar] = text }
            // The team's settings are the person's file: what a role asked for is said, not written.
            let asked = plan.roles.filter { settings[$0.becomes] != nil && $0.action != .skip }
            for step in asked.sorted(by: { $0.becomes < $1.becomes }) {
                let words = (settings[step.becomes]?.map ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.text ?? "…")" }.joined(separator: ", ")
                plan.warnings.append("\(step.becomes) joins with the usual settings: \(words) is for you to write in \(TeamFormat.sidecar)")
            }
        }

        /// A team taken in part has for its manager the head of what was taken.
        private func trimmed(_ plan: inout TeamInstallPlan, _ sidecar: inout [String: Frontmatter.Value]) {
            let taken = plan.roles.map(\.slug)
            guard let head = taken.contains(team.manager) ? team.manager : taken.first(where: { boss(of: $0) == nil }) else { return plan.errors.append("no role was taken") }
            plan.files[TeamFormat.entry] = Self.rewritten(plan.files[TeamFormat.entry]!, ["manager": .string("agents/\(head)/AGENTS.md"), "includes": .null])
            if sidecar["director"] != nil { sidecar["director"] = .string(head) }
        }
    }
}
