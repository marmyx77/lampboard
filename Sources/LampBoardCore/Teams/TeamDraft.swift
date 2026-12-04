import Foundation

/// A team as a sheet edits it (§4.7): New project's fourth part, «Add a team…»
/// and «Change team…». Every role of the template stays in the list, on or off;
/// writing it gives the team's files, which `TeamFormat.check` judges as it
/// judges a folder.
public struct TeamDraft: Sendable, Equatable {

    public struct Role: Sendable, Equatable, Identifiable {
        public var slug: String
        public var name: String
        public var title: String?
        public var instructions: String
        public var reportsTo: String?
        public var skills: [String]
        /// As the file had them: carried, never set (`RoleSettings`).
        public internal(set) var settings: RoleSettings
        /// In the team: a role off is not written.
        public var on: Bool
        public var id: String { slug }

        public init(slug: String, name: String, instructions: String, reportsTo: String? = nil) {
            self.init(slug: slug, name: name, title: nil, instructions: instructions, reportsTo: reportsTo)
        }

        init(slug: String, name: String, title: String?, instructions: String, reportsTo: String? = nil,
             skills: [String] = [], settings: RoleSettings = RoleSettings(), on: Bool = true) {
            self.slug = slug
            self.name = name
            self.title = title
            self.instructions = instructions
            self.reportsTo = reportsTo
            self.skills = skills
            self.settings = settings
            self.on = on
        }
    }

    public var name: String
    public var description: String
    public var summary: String
    public var mode: RegistroRouting.Mode
    /// In Org chart, the role at the top: the manager, who filters for the person.
    public var director: String?
    /// The account its roles run on, by its name on the machine (T-H15, J3).
    public var account: String
    /// Tokens a week for the whole team: kept.
    public internal(set) var budget: Int?
    public var roles: [Role]
    /// The template's own skills and starter tasks, carried as they are.
    public var extra: [String: String]
    /// The files the team came from, and the team they said: written over, never again
    /// from nothing (`TeamMerge`).
    var source: [String: String] = [:]
    var before: TeamPackage?

    init(name: String, description: String, summary: String = "", mode: RegistroRouting.Mode = .flat,
         director: String? = nil, account: String = "default", budget: Int? = nil, roles: [Role],
         extra: [String: String] = [:]) {
        self.name = name
        self.description = description
        self.summary = summary
        self.mode = mode
        self.director = director
        self.account = account
        self.budget = budget
        self.roles = roles
        self.extra = extra
    }

    /// A team read from its folder, or a template's: every role on.
    public init(_ team: TeamPackage, files: [String: String] = [:]) {
        let extra = files.filter { ($0.key.hasPrefix("skills/") || $0.key.hasPrefix("projects/")) && TeamFolder.isText($0.key) }
        self.init(name: team.name, description: team.description, summary: team.summary, mode: team.mode,
                  director: team.mode == .org ? (team.director ?? team.manager) : nil, account: team.account, budget: team.budget,
                  roles: team.roles.map {
                      Role(slug: $0.slug, name: $0.name, title: $0.title, instructions: $0.instructions, reportsTo: $0.reportsTo,
                           skills: $0.skills, settings: $0.settings)
                  },
                  extra: extra)
        source = files
        before = files.isEmpty ? nil : team
        // The manager first: the chart reads from the top.
        if let i = roles.firstIndex(where: { $0.slug == team.manager }), i > 0 { roles.insert(roles.remove(at: i), at: 0) }
    }

    /// Blank: one lead role, for the person to add to.
    /// A team added to a project that has none (J3): it runs on the account the project was made
    /// with, as its CLAUDE.md says it, never on the machine's default.
    public func taking(_ charter: ProjectPage.Charter) -> TeamDraft {
        guard account == "default", let theirs = charter.account, !theirs.isEmpty else { return self }
        var out = self
        out.account = theirs
        return out
    }

    public static func blank(name: String) -> TeamDraft {
        TeamDraft(name: name, description: "The team of \(name).", mode: .flat,
                  roles: [Role(slug: "lead", name: "Lead", instructions: "You lead the work of \(name): you take each task, do it, and say what you did.")])
    }

    /// A new project's first agent (T-O10): one lead role, its chief of staff, whose entry
    /// file is the chief-of-staff persona; it leads the first conversation.
    /// The person may name it and give it a role (T-O15): its slug is its name's.
    public static func chief(name: String, agent: String = FirstTaskBrief.defaultName) -> TeamDraft {
        let named = agent.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = named.isEmpty ? FirstTaskBrief.defaultName : named
        let slug = label == FirstTaskBrief.defaultName ? "chief" : (TeamFormat.slugify(label).isEmpty ? "chief" : TeamFormat.slugify(label))
        let persona = (InterviewText.persona(agent: label == FirstTaskBrief.defaultName ? nil : label, organization: name)["AGENTS.md"] ?? "")
            + "\n\nAt every wake, run the checklist in HEARTBEAT.md beside this file. SOUL.md is how you think and speak; TOOLS.md is where you keep notes on your tools."
        return TeamDraft(name: name, description: "The team of \(name).", mode: .flat,
                         roles: [Role(slug: slug, name: label, instructions: persona)], extra: ChiefTemplates.files(role: slug))
    }

    public var on: [Role] { roles.filter(\.on) }

    /// The role at the top of the chart: the director in Org chart, else the first role on.
    public var manager: String? {
        if mode == .org, let director, on.contains(where: { $0.slug == director }) { return director }
        return on.first?.slug
    }

    /// Adds a role by its name; the slug made from it, kept apart from the others'.
    @discardableResult
    public mutating func addRole(name: String, instructions: String? = nil) -> String? {
        let base = TeamFormat.slugify(name)
        guard !base.isEmpty else { return nil }
        var slug = base
        var n = 2
        while roles.contains(where: { $0.slug == slug }) { slug = "\(base)-\(n)"; n += 1 }
        let words = name.trimmingCharacters(in: .whitespacesAndNewlines)
        roles.append(Role(slug: slug, name: words, instructions: instructions ?? RoleTemplate.standard(name: words, project: self.name)))
        return slug
    }

    /// A proposed role as it was proposed, its agent and cap kept with it.
    public mutating func add(_ proposal: TeamLive.Proposal) {
        var settings = RoleSettings()
        settings.agent = RoleSettings.Agent(rawValue: proposal.agent) ?? .claude
        settings.tokens = proposal.tokens
        roles.append(Role(slug: proposal.role, name: proposal.name, title: nil, instructions: proposal.instructions,
                          reportsTo: proposal.reportsTo, settings: settings))
    }

    /// The team the draft makes. In Flat no role reports to anyone; in Org chart
    /// a role with nobody above it, or whose boss is off, reports to the director.
    public func package(slug: String) -> TeamPackage {
        let kept = on
        let slugs = Set(kept.map(\.slug))
        let top = manager ?? ""
        let roles = kept.map { role -> TeamRole in
            var boss: String?
            if mode == .org, role.slug != top {
                boss = role.reportsTo.flatMap { slugs.contains($0) && $0 != role.slug ? $0 : nil } ?? top
            }
            // A consult role runs no tools: it has no permissions, whatever was asked (D224).
            var settings = role.settings
            if settings.agent == .consult { settings.permissions = RoleSettings().permissions }
            return TeamRole(slug: role.slug, name: role.name, title: role.title, reportsTo: boss, skills: role.skills,
                            instructions: role.instructions, settings: settings)
        }
        return TeamPackage(slug: slug, name: name, description: description, summary: summary, manager: top, roles: roles,
                           mode: mode, director: mode == .org ? top : nil, account: account, budget: budget)
    }

    /// The folder's files: the team's, and the template's skills and tasks.
    public func files(slug: String) -> [String: String] {
        let team = package(slug: slug)
        let slugs = Set(team.roles.map(\.slug))
        var out = before.map { TeamMerge.files(team, old: $0, source: source) } ?? TeamWriter.files(team)
        // The template's skills and starter work, as they are; what a role that is off
        // owned passes to the manager, as its open items would (P14): the project's owner
        // and the task's assignee, the two that name a role. A file's own line
        // ends stay: Swift reads "\r\n" as one character, which a cut at "\n" never finds.
        for (path, text) in extra where path.hasPrefix("skills/") || path.hasPrefix("projects/") {
            let file = (path as NSString).lastPathComponent
            let keys = file == "PROJECT.md" ? ["owner", "leadAgent"] : file == "TASK.md" ? ["assignee"] : []
            let doc = Frontmatter.parse(text)
            let passed = keys.filter { key in doc.fields[key]?.text.map { !slugs.contains($0) } ?? false }
            out[path] = passed.isEmpty ? text : TeamMerge.lines(text) { lines in
                passed.reduce(lines) { lines, key in
                    guard let i = lines.firstIndex(where: { $0.hasPrefix(key + ":") }) else { return lines }
                    return Array(lines[..<i]) + ["\(key): \(team.manager)"] + Array(lines[(i + 1)...])
                }
            }
        }
        // A role's own files beside its entry, as they are, for a role that is in the team (T-O10).
        for (path, text) in extra where path.hasPrefix("agents/") && !path.hasSuffix("/" + RoleBundle.entry) {
            let parts = path.split(separator: "/")
            if parts.count >= 3, slugs.contains(String(parts[1])) { out[path] = text }
        }
        return out
    }

    /// Why its files may not be saved, or nil: written over the files it came from, they
    /// must read back as the draft, every role nobody edited included (D224).
    public func refusal(slug: String) -> String? {
        guard before != nil else { return nil }
        return TeamMerge.refusal(files(slug: slug), says: package(slug: slug), folder: slug)
    }

    /// What the format says of the draft, written into `folder`.
    public func check(folder: String) -> TeamCheck {
        TeamFormat.check(files: files(slug: Self.slug(folder: folder)), folder: folder)
    }

    /// The team's slug for a folder: its name, made a slug when it is not one.
    public static func slug(folder: String) -> String {
        TeamFormat.isSlug(folder) ? folder : TeamFormat.slugify(folder)
    }

    /// The settings a sheet refuses before writing (I11), one sentence a role.
    public var problems: [String] {
        var out: [String] = []
        if on.isEmpty { out.append("The team has no role: turn one on, or add one.") }
        if mode == .org, !on.contains(where: { $0.slug == director }) { out.append("An org chart needs its manager: choose one of the roles on.") }
        guard !on.isEmpty else { return out }
        out += check(folder: "team").problems.map(\.message)
        if out.isEmpty, let before, let why = refusal(slug: before.slug) { out.append(why) }
        return out
    }
}

/// «Change team…»: what would change, said as the sheet shows it, and who
/// inherits the open items of a role that leaves (§4.7, P14).
public struct TeamChange: Sendable, Equatable {
    public var diff: TeamDiff
    /// Who a leaving role's items pass to: the director's slug, or `you`.
    public var heir: String
    /// `lampd item gone --owner project/role`, one per role that leaves.
    public var gone: [String]
    public var lines: [String]

    /// - Parameter items: whether the machine keeps a Registro whose items pass on; this
    ///   Mac keeps none, so a leaving role leaves nothing to anyone there (D220).
    public init(project: String, from old: TeamPackage, to new: TeamPackage, items: Bool = true) {
        diff = TeamDiff(from: old, to: new)
        heir = diff.heir(in: new)
        gone = items ? diff.leaving.map { "\(project)/\($0)" } : []
        var lines: [String] = []
        if old.mode != new.mode { lines.append("~ Shape: \(Self.shape(old.mode)) → \(Self.shape(new.mode))") }
        if old.director != new.director, new.mode == .org { lines.append("~ Manager: \(old.director ?? "none") → \(new.director ?? "none")") }
        if old.account != new.account { lines.append("~ Account: \(old.account) → \(new.account)") }
        for slug in diff.entering {
            let role = new.role(slug)!
            lines.append("+ \(role.name) joins")
        }
        for slug in diff.leaving {
            let name = old.role(slug)?.name ?? slug
            lines.append("− \(name) leaves" + (items ? ": its open items go to \(heir == "you" ? "you" : new.role(heir)?.name ?? heir)" : ""))
        }
        for slug in diff.changing {
            guard let a = old.role(slug), let b = new.role(slug) else { continue }
            var what: [String] = []
            if a.settings.agent != b.settings.agent { what.append("\(AgentChoice(a.settings.agent).label) → \(AgentChoice(b.settings.agent).label)") }
            if a.settings.wake != b.settings.wake || a.settings.every != b.settings.every { what.append("\(Self.wake(a.settings)) → \(Self.wake(b.settings))") }
            if a.settings.runs != b.settings.runs { what.append("\(Self.runs(a.settings.runs)) → \(Self.runs(b.settings.runs))") }
            if a.settings.permissions != b.settings.permissions { what.append("permissions \(a.settings.permissions.rawValue) → \(b.settings.permissions.rawValue)") }
            if a.settings.tokens != b.settings.tokens { what.append("cap \(Self.tokens(a.settings.tokens)) → \(Self.tokens(b.settings.tokens))") }
            if a.reportsTo != b.reportsTo { what.append("reports to \(a.reportsTo ?? "nobody") → \(b.reportsTo ?? "nobody")") }
            if a.instructions != b.instructions || a.name != b.name || a.skills != b.skills { what.append("instructions") }
            lines.append("~ \(b.name): " + what.joined(separator: ", "))
        }
        self.lines = lines
    }

    public static func shape(_ mode: RegistroRouting.Mode) -> String { mode == .org ? "Org chart" : "Flat" }

    public static func wake(_ s: RoleSettings) -> String { wake(s.wake, every: s.every) }

    public static func wake(_ wake: RoleSettings.Wake, every: Int?) -> String {
        guard wake == .timer, let every else { return "wakes by task" }
        if every % 1440 == 0 { return every == 1440 ? "every day" : "every \(every / 1440) days" }
        if every % 60 == 0 { return every == 60 ? "every hour" : "every \(every / 60) hours" }
        return "every \(every) min"
    }

    public static func runs(_ r: RoleSettings.Runs) -> String {
        switch r {
        case .task: return "per task, then ends"
        case .tmux: return "kept in tmux"
        case .terminal: return "ends with its terminal"
        }
    }

    public static func tokens(_ n: Int?) -> String {
        guard let n else { return "none" }
        if n >= 1_000_000_000 { return String(format: "%.1f", Double(n) / 1_000_000_000) + " bn" }
        if n >= 1_000_000 { return (n % 1_000_000 == 0 ? "\(n / 1_000_000)" : String(format: "%.1f", Double(n) / 1_000_000)) + " M" }
        if n >= 1000 { return "\(n / 1000)k" }
        return "\(n)"
    }
}
