// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/teams-catalog/src/catalog-builder.ts at dadbc495, the team checks of
// `buildCatalogTeam`, `validateLocalReferences`, `resolveTeamReference`, `readSlug`.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: files handed in, no disk; a role is the folder it sits in; no skill catalog;
// external includes refused; the reporting chain checked for loops and depth; the
// sidecar is `.lampboard.yaml`, with its own rules. See Ported/PAPERCLIP.md.
import Foundation

/// A team, as a folder (§4.7, §9): `TEAM.md` names it and its manager,
/// `agents/<role>/AGENTS.md` is each role with its instructions, and
/// `.lampboard.yaml` says how the team runs — Flat or Org chart, the director,
/// the account, and each role's settings. The format is the Agent Companies one
/// (`agentcompanies/v1`); the sidecar is LampBoard's.
public struct TeamPackage: Sendable, Equatable {
    public var slug: String
    public var name: String
    public var description: String
    /// TEAM.md's body: what the team is for.
    public var summary: String
    /// The root of the chart: TEAM.md's `manager`.
    public var manager: String
    /// By slug.
    public var roles: [TeamRole]
    public var mode: RegistroRouting.Mode
    /// In Org chart, the role that filters what reaches the person (Q8).
    public var director: String?
    /// The account every role runs on: a role inherits it (D187).
    public internal(set) var account: String
    /// Skills that ship inside the folder, `skills/<slug>/SKILL.md`.
    public var localSkills: [String]
    /// Starter tasks, `TASK.md` files, and how many recur.
    public var tasks: Int
    public var recurring: Int
    /// The team's budget, in tokens a week, when the sidecar says one.
    public internal(set) var budget: Int? = nil
    /// Where it came from, when it says so: a catalog's entry, as it was then.
    public var origin: CatalogOrigin? = nil

    public func role(_ slug: String) -> TeamRole? { roles.first { $0.slug == slug } }
}

public struct TeamRole: Sendable, Equatable {
    public var slug: String
    public var name: String
    public var title: String?
    public var reportsTo: String?
    public var skills: [String]
    /// AGENTS.md's body: the role's instructions.
    public var instructions: String
    public internal(set) var settings: RoleSettings

    init(slug: String, name: String, title: String? = nil, reportsTo: String? = nil, skills: [String] = [],
         instructions: String, settings: RoleSettings = RoleSettings()) {
        self.slug = slug
        self.name = name
        self.title = title
        self.reportsTo = reportsTo
        self.skills = skills
        self.instructions = instructions
        self.settings = settings
    }
}

/// How a role runs (§9). Every field has a default, so a role the sidecar does
/// not name runs as a task with permissions denied, never asked. Read from a file and
/// written back by the Core alone: nothing acts on them yet, so no app may set one
/// (D222). The compiler holds it, whatever the control and the file.
public struct RoleSettings: Sendable, Equatable {
    /// The program a role runs (§9, §21): `AgentChoice` says which a sheet offers.
    /// `command` is one of the person's own commands; `consult` runs no tools.
    /// `nous` is Nous Research's agent: its word in a file is its own files' (`NousNames`).
    public enum Agent: Sendable, CaseIterable, Hashable, RawRepresentable, Codable {
        case claude, codex, gemini, consult, antigravity, opencode, command, nous

        public init?(rawValue: String) {
            guard let found = Self.allCases.first(where: { $0.rawValue == rawValue }) else { return nil }
            self = found
        }
        /// The case's own name, but for the one whose word is said elsewhere.
        public var rawValue: String {
            // A pattern, not ==: its equality is its raw value's.
            if case .nous = self { return NousNames.word }
            return "\(self)"
        }

        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            guard let found = Self(rawValue: raw) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no agent called \(raw)"))
            }
            self = found
        }
        public func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            try c.encode(rawValue)
        }
    }
    /// When it wakes: for a task, or on a timer.
    public enum Wake: String, Sendable, CaseIterable { case task, timer }
    /// How it lives: one task then closed, kept in tmux, or ended with its terminal.
    public enum Runs: String, Sendable, CaseIterable { case task, tmux, terminal }
    /// A role nobody watches skips, or denies instead of asking; asking is for a
    /// session open in front of the person.
    public enum Permissions: String, Sendable, CaseIterable { case skip, deny, ask }
    /// Where it runs: this machine (systemd) or the Mac (launchd), which sleeps.
    public enum Host: String, Sendable, CaseIterable { case node, mac }

    public internal(set) var agent: Agent = .claude
    public internal(set) var wake: Wake = .task
    /// Minutes between timer wakes.
    public internal(set) var every: Int?
    public internal(set) var runs: Runs = .task
    public internal(set) var permissions: Permissions = .deny
    /// The role's cap, in tokens a week.
    public internal(set) var tokens: Int?
    /// It only checks (E-M6, D380): it says and asks, and changes, gives and closes no work.
    public internal(set) var check = false
    public internal(set) var host: Host = .node

    public init() {}
}

/// One thing wrong, or worth saying, about a file of the team.
public struct TeamProblem: Sendable, Equatable, CustomStringConvertible {
    public var file: String
    public var message: String
    public init(_ file: String, _ message: String) {
        self.file = file
        self.message = message
    }
    public var description: String { "\(file): \(message)" }
}

public struct TeamCheck: Sendable, Equatable {
    /// The team, only when nothing is wrong.
    public var team: TeamPackage?
    public var problems: [TeamProblem]
    /// Allowed, but to be said: a timer on the Mac, which sleeps.
    public var notes: [TeamProblem]
    public var isValid: Bool { problems.isEmpty }
}

public enum TeamFormat {

    public static let schema = "agentcompanies/v1"
    public static let sidecarSchema = "lampboard/v1"
    public static let entry = "TEAM.md"
    public static let sidecar = ".lampboard.yaml"
    public static let maxFileBytes = 1024 * 1024
    /// How deep a chart may go: more is a mistake, or a loop.
    public static let maxLevels = 8

    static let slugPattern = #"^[a-z0-9]+(?:-[a-z0-9]+)*\z"#
    static let accountPattern = #"^[A-Za-z0-9][A-Za-z0-9._@+-]*\z"#

    public static func isSlug(_ s: String) -> Bool { s.range(of: slugPattern, options: .regularExpression) != nil }

    /// Checks a team folder.
    /// - Parameters:
    ///   - files: each file's path inside the folder (`agents/qa/AGENTS.md`) and its text.
    ///   - folder: the folder's own name, which is the team's slug unless TEAM.md says one.
    ///   - skills: the skills there are, besides the team's own; nil when that is not known here.
    ///   - audited: the bytes of the team's own skills, where they are at hand; what the audit stops is a problem.
    public static func check(files given: [String: String], folder: String? = nil, skills known: Set<String>? = nil, audited: [String: Data] = [:]) -> TeamCheck {
        // What is too large is said, and is not read.
        let files = given.mapValues { $0.utf8.count > maxFileBytes ? "" : $0 }
        var problems: [TeamProblem] = []
        var notes: [TeamProblem] = []
        func problem(_ file: String, _ message: String) { problems.append(TeamProblem(file, message)) }

        for path in given.keys.sorted() {
            if path.hasPrefix("/") || path.split(separator: "/").contains("..") {
                problem(path, "is not a path inside the team folder")
            }
            if given[path]!.utf8.count > maxFileBytes { problem(path, "is larger than \(maxFileBytes) bytes") }
        }

        problems += SkillAudit.team(audited)

        guard let teamText = files[entry] else {
            problem(entry, "is missing: a team folder starts with TEAM.md, naming the team and its manager")
            return TeamCheck(team: nil, problems: problems, notes: notes)
        }
        let team = Frontmatter.parse(teamText)
        if !team.hasFrontmatter { problem(entry, "must start with a YAML header between two --- lines") }
        let name = team.fields["name"]?.text
        if name == nil { problem(entry, "the header needs a name") }
        let description = team.fields["description"]?.text
        if description == nil { problem(entry, "the header needs a description") }
        if team.fields["schema"]?.text != schema { problem(entry, "schema must be \(schema)") }
        let slug = team.fields["slug"]?.text ?? folder ?? ""
        if !isSlug(slug) { problem(entry, "the team's slug \"\(slug)\" is not a lowercase slug (words joined by -)") }
        // A folder whose name is no slug (a project called `Shop`) says its slug in TEAM.md.
        if let folder, isSlug(folder), let explicit = team.fields["slug"]?.text, explicit != folder {
            problem(entry, "slug \"\(explicit)\" does not match its folder \"\(folder)\"")
        }

        // The roles: one folder each under agents/.
        var roles: [String: (path: String, doc: Frontmatter.Document)] = [:]
        var skills: [String] = []
        var projects: [String: Frontmatter.Document] = [:]
        var tasks: [String: Frontmatter.Document] = [:]
        for path in files.keys.sorted() {
            let parts = path.split(separator: "/").map(String.init)
            let file = parts.last ?? ""
            switch file {
            case "AGENTS.md":
                guard parts.count == 3, parts[0] == "agents" else {
                    problem(path, "a role lives at agents/<role>/AGENTS.md, not here")
                    continue
                }
                roles[parts[1]] = (path, Frontmatter.parse(files[path]!))
            case "SKILL.md":
                guard parts.count == 3, parts[0] == "skills" else {
                    problem(path, "a skill lives at skills/<skill>/SKILL.md, not here")
                    continue
                }
                let doc = Frontmatter.parse(files[path]!)
                if !doc.hasFrontmatter { problem(path, "must start with a YAML header between two --- lines") }
                if doc.fields["name"]?.text == nil { problem(path, "the header needs a name") }
                if doc.fields["description"]?.text == nil { problem(path, "the header needs a description") }
                if !isSlug(parts[1]) { problem(path, "the skill's folder \"\(parts[1])\" is not a lowercase slug") }
                // Claude Code reads these from a skill: a line of a file an agent writes would be a permission (D226).
                let head = SkillAudit.header(files[path]!)
                for key in head.refused { problem(path, SkillAudit.isGrant(key) ? "a skill may not set \(key) for itself" : "\(key) is not a key a skill's header may have") }
                if doc.hasFrontmatter, !head.readable { problem(path, "the header must be plain keys, one a line: what cannot be read is refused") }
                skills.append(parts[1])
            case "PROJECT.md":
                let doc = Frontmatter.parse(files[path]!)
                if !doc.hasFrontmatter { problem(path, "must start with a YAML header between two --- lines") }
                let slug = doc.fields["slug"]?.text ?? slugOf(path)
                if !isSlug(slug) { problem(path, "the project's slug \"\(slug)\" is not a lowercase slug") }
                if projects[slug] != nil { problem(path, "another project of this team is called \"\(slug)\"") }
                projects[slug] = doc
            case "TASK.md":
                let doc = Frontmatter.parse(files[path]!)
                if !doc.hasFrontmatter { problem(path, "must start with a YAML header between two --- lines") }
                if let slug = doc.fields["slug"]?.text, !isSlug(slug) { problem(path, "the task's slug \"\(slug)\" is not a lowercase slug") }
                tasks[path] = doc
            default:
                break
            }
        }
        if roles.isEmpty { problem("agents/", "the team has no role: add agents/<role>/AGENTS.md") }

        var built: [TeamRole] = []
        for slug in roles.keys.sorted() {
            let (path, doc) = roles[slug]!
            if !doc.hasFrontmatter { problem(path, "must start with a YAML header between two --- lines") }
            if !isSlug(slug) { problem(path, "the role's folder \"\(slug)\" is not a lowercase slug (words joined by -)") }
            if let explicit = doc.fields["slug"]?.text, explicit != slug {
                problem(path, "slug \"\(explicit)\" does not match its folder \"\(slug)\"")
            }
            let roleName = doc.fields["name"]?.text
            if roleName == nil { problem(path, "the header needs a name") }
            if doc.body.isEmpty { problem(path, "has no instructions: the text under the header is what the role reads") }
            var roleSkills: [String] = []
            if let value = doc.fields["skills"] {
                if let list = value.texts { roleSkills = list } else { problem(path, "skills must be a list of names") }
            }
            for skill in roleSkills where !isSlug(skill) { problem(path, "skill \"\(skill)\" is not a lowercase slug") }
            if let known {
                for skill in roleSkills where isSlug(skill) && !known.contains(skill) && !skills.contains(skill) {
                    problem(path, "skill \"\(skill)\" exists nowhere: not in the team's skills/, not among those LampBoard carries or has kept")
                }
            }
            var inputs: [String] = []
            _ = EnvInput.read(doc.fields, role: slug, project: nil, file: path, &inputs)
            for said in inputs { problems.append(TeamProblem(path, String(said.dropFirst(path.count + 1)))) }
            var reportsTo: String?
            if let value = doc.fields["reportsTo"], !value.isNull {
                if let text = value.text, text != "null" { reportsTo = text } else if value.text == nil {
                    problem(path, "reportsTo must be a role's slug, or null")
                }
            }
            if doc.fields["account"] != nil {
                problem(path, "a role does not choose its account: it runs on the team's (.lampboard.yaml)")
            }
            built.append(TeamRole(slug: slug, name: roleName ?? slug, title: doc.fields["title"]?.text, reportsTo: reportsTo,
                                  skills: roleSkills, instructions: doc.body, settings: RoleSettings()))
        }
        let slugs = Set(built.map(\.slug))
        for said in SkillNeed.required(team.fields, own: skills, roles: built.map(\.slug), known: known).problems { problem(entry, said) }

        // The manager and the includes, relative to TEAM.md, inside the folder.
        var manager = ""
        if let ref = team.fields["manager"]?.text {
            if let resolved = resolve(ref, &problems) {
                let parts = resolved.split(separator: "/").map(String.init)
                if parts.count == 3, parts[0] == "agents", parts[2] == "AGENTS.md", slugs.contains(parts[1]) {
                    manager = parts[1]
                } else {
                    problem(entry, "manager must be a role's AGENTS.md inside the team folder: \(ref)")
                }
            }
        } else {
            problem(entry, "the header needs a manager: the path of the root role's AGENTS.md")
        }
        if let includes = team.fields["includes"] {
            if case .list(let items) = includes {
                for item in items {
                    guard let ref = item.text ?? item.map?["path"]?.text else { problem(entry, "an include must be a path"); continue }
                    if let resolved = resolve(ref, &problems), files[resolved] == nil {
                        problem(entry, "include does not exist: \(ref)")
                    }
                }
            } else {
                problem(entry, "includes must be a list of paths")
            }
        }
        if let tags = team.fields["tags"], tags.texts == nil { problem(entry, "tags must be a list of words") }

        for role in built {
            let path = roles[role.slug]!.path
            if let boss = role.reportsTo, !slugs.contains(boss) {
                problem(path, "reportsTo names \"\(boss)\", which is not a role of this team")
            }
        }
        problems += chainProblems(built, paths: roles.mapValues(\.path))

        for (slug, doc) in projects.sorted(by: { $0.key < $1.key }) {
            if let owner = doc.fields["owner"]?.text ?? doc.fields["leadAgent"]?.text, !slugs.contains(owner) {
                problem("projects/\(slug)/PROJECT.md", "owner names \"\(owner)\", which is not a role of this team")
            }
        }
        var recurring = 0
        for (path, doc) in tasks.sorted(by: { $0.key < $1.key }) {
            if let assignee = doc.fields["assignee"]?.text, !slugs.contains(assignee) {
                problem(path, "assignee names \"\(assignee)\", which is not a role of this team")
            }
            if let project = doc.fields["project"]?.text, projects[project] == nil {
                problem(path, "project names \"\(project)\", which is not a project of this team")
            }
            if doc.fields["recurring"]?.bool == true {
                recurring += 1
                if doc.fields["project"]?.text == nil { problem(path, "recurs, so it must name the project it belongs to") }
            }
        }

        // The sidecar: how the team runs.
        var mode = RegistroRouting.Mode.flat
        var director: String?
        var account = ""
        var budget: Int?
        var origin: CatalogOrigin?
        if let sidecarText = files[sidecar] {
            let fields = Frontmatter.yaml(sidecarText)
            for key in fields.keys.sorted() where !["schema", "mode", "director", "account", "budget", "origin", "roles"].contains(key) {
                problem(sidecar, "\(key) is not a setting here (schema, mode, director, account, budget, origin, roles)")
            }
            if let raw = fields["origin"] {
                origin = CatalogOrigin(raw)
                if origin == nil { problem(sidecar, "origin needs the id of what it came from") }
            }
            if let raw = fields["budget"] {
                if let n = raw.int, n > 0 { budget = n } else { problem(sidecar, "budget must be a whole number of tokens a week") }
            }
            if let value = fields["schema"], value.text != sidecarSchema { problem(sidecar, "schema must be \(sidecarSchema)") }
            if let text = fields["mode"]?.text, let m = RegistroRouting.Mode(rawValue: text) {
                mode = m
            } else {
                problem(sidecar, "mode must be flat or org")
            }
            director = fields["director"]?.text
            if let d = director {
                if mode == .flat {
                    problem(sidecar, "a flat team has no director: the roles wake by task (choose mode: org for a director)")
                } else if !slugs.contains(d) {
                    problem(sidecar, "director \"\(d)\" is not a role of this team")
                } else if !manager.isEmpty, d != manager {
                    problem(sidecar, "the director heads the chart: TEAM.md's manager is \"\(manager)\", not \"\(d)\"")
                }
            } else if mode == .org {
                problem(sidecar, "an org chart team needs its director: the role that filters what reaches the person")
            }
            if let a = fields["account"]?.text, a.range(of: accountPattern, options: .regularExpression) != nil {
                account = a
            } else {
                problem(sidecar, "account must name the account the roles run on: letters, digits, . _ @ + -")
            }
            if let value = fields["roles"] {
                if let table = value.map {
                    for key in table.keys.sorted() {
                        guard let index = built.firstIndex(where: { $0.slug == key }) else {
                            problem(sidecar, "roles.\(key) is not a role of this team")
                            continue
                        }
                        let (settings, found, said) = RoleSettings.read(table[key]!, role: key)
                        built[index].settings = settings
                        problems += found.map { TeamProblem(sidecar, $0) }
                        notes += said.map { TeamProblem(sidecar, $0) }
                    }
                } else {
                    problem(sidecar, "roles must be a map from a role to its settings")
                }
            }
            // A role that only checks gives no work and takes none from the team's files (D380).
            for role in built where role.settings.check {
                let home = roles[role.slug]!.path
                if role.slug == director || role.slug == manager { problem(home, "the director gives work: it cannot only check") }
                let under = built.filter { $0.reportsTo == role.slug }.map(\.slug)
                if !under.isEmpty { problem(home, "\(under.joined(separator: ", ")) \(under.count == 1 ? "reports" : "report") to it: a role that only checks gives no work") }
                for (path, doc) in tasks.sorted(by: { $0.key < $1.key }) where doc.fields["assignee"]?.text == role.slug {
                    problem(path, "\(role.slug) only checks: it is given no work")
                }
                for (slug, doc) in projects.sorted(by: { $0.key < $1.key }) where (doc.fields["owner"]?.text ?? doc.fields["leadAgent"]?.text) == role.slug {
                    problem("projects/\(slug)/PROJECT.md", "\(role.slug) only checks: it leads no project")
                }
            }
            if mode == .org, let d = director, d == manager {
                for role in built where role.slug != d && role.reportsTo == nil {
                    problem(roles[role.slug]!.path, "reports to nobody: in an org chart every role reports, up its chain, to the director")
                }
            }
        } else {
            problem(sidecar, "is missing: it says the mode (flat or org), the director, and the account")
        }

        guard problems.isEmpty else { return TeamCheck(team: nil, problems: problems, notes: notes) }
        let package = TeamPackage(slug: slug, name: name!, description: description!, summary: team.body, manager: manager,
                                  roles: built, mode: mode, director: director, account: account,
                                  localSkills: skills.sorted(), tasks: tasks.count, recurring: recurring, budget: budget, origin: origin)
        return TeamCheck(team: package, problems: [], notes: notes)
    }

    /// A reference relative to TEAM.md, kept inside the folder.
    static func resolve(_ ref: String, _ problems: inout [TeamProblem]) -> String? {
        let normalized = ref.replacingOccurrences(of: "\\", with: "/")
        if normalized.range(of: #"^[a-z][a-z0-9+.-]*:"#, options: .regularExpression) != nil {
            problems.append(TeamProblem(entry, "\(ref) is outside the folder: nothing is fetched, copy the file into the team folder"))
            return nil
        }
        if normalized.hasPrefix("/") {
            problems.append(TeamProblem(entry, "a reference must be relative, not absolute: \(ref)"))
            return nil
        }
        var stack: [String] = []
        for part in normalized.split(separator: "/") {
            switch part {
            case ".", "": continue
            case "..":
                guard !stack.isEmpty else {
                    problems.append(TeamProblem(entry, "a reference leaves the team folder: \(ref)"))
                    return nil
                }
                stack.removeLast()
            default: stack.append(String(part))
            }
        }
        return stack.joined(separator: "/")
    }

    /// Each role's chain up to the top: no loop (a visited set) and no deeper
    /// than `maxLevels` (Paperclip walks the same chain to find a manager).
    static func chainProblems(_ roles: [TeamRole], paths: [String: String]) -> [TeamProblem] {
        let bosses = Dictionary(uniqueKeysWithValues: roles.map { ($0.slug, $0.reportsTo) })
        var out: [TeamProblem] = []
        var reported: Set<String> = []
        for role in roles {
            var seen: [String] = [role.slug]
            var current = role.reportsTo
            while let boss = current, bosses[boss] != nil {
                if let start = seen.firstIndex(of: boss) {
                    let loop = Array(seen[start...]) + [boss]
                    let key = Set(loop).sorted().joined(separator: ",")
                    if reported.insert(key).inserted {
                        out.append(TeamProblem(paths[role.slug] ?? role.slug, "reportsTo goes round in a loop: \(loop.joined(separator: " → "))"))
                    }
                    break
                }
                seen.append(boss)
                if seen.count > maxLevels + 1 {
                    out.append(TeamProblem(paths[role.slug] ?? role.slug, "is more than \(maxLevels) levels below the top of the chart"))
                    break
                }
                current = bosses[boss] ?? nil
            }
        }
        return out
    }

    public static func slugOf(_ path: String) -> String {
        let parts = path.split(separator: "/")
        return parts.count >= 2 ? String(parts[parts.count - 2]) : path
    }
}

extension RoleSettings {

    static let keys = ["agent", "wake", "every", "runs", "permissions", "tokens", "host", "check"]

    /// A role's settings from the sidecar, with what is wrong (I11: the sheet
    /// refuses the combinations that mean nothing) and what is worth saying.
    static func read(_ value: Frontmatter.Value, role: String) -> (RoleSettings, [String], [String]) {
        var s = RoleSettings()
        var problems: [String] = []
        var notes: [String] = []
        guard let table = value.map else { return (s, ["roles.\(role) must be a map of settings"], []) }
        for key in table.keys.sorted() where !keys.contains(key) {
            problems.append(key == "account"
                ? "roles.\(role).account: a role runs on the team's account, never its own"
                : "roles.\(role).\(key) is not a setting (\(keys.joined(separator: ", ")))")
        }
        func pick<E: RawRepresentable & CaseIterable>(_ key: String, _ type: E.Type) -> E? where E.RawValue == String {
            guard let raw = table[key] else { return nil }
            if let text = raw.text, let v = E(rawValue: text) { return v }
            problems.append("roles.\(role).\(key) must be one of \(E.allCases.map(\.rawValue).joined(separator: ", "))")
            return nil
        }
        if let v = pick("agent", Agent.self) { s.agent = v }
        if let v = pick("wake", Wake.self) { s.wake = v }
        if let v = pick("runs", Runs.self) { s.runs = v }
        if let v = pick("permissions", Permissions.self) { s.permissions = v }
        if let v = pick("host", Host.self) { s.host = v }
        if let raw = table["every"] {
            if let n = raw.int, n > 0 { s.every = n } else { problems.append("roles.\(role).every must be a whole number of minutes") }
        }
        if let raw = table["tokens"] {
            if let n = raw.int, n > 0 { s.tokens = n } else { problems.append("roles.\(role).tokens must be a whole number of tokens a week") }
        }
        if let raw = table["check"] {
            if let b = raw.bool { s.check = b } else { problems.append("roles.\(role).check is true or false") }
        }
        if s.check, s.wake == .timer {
            problems.append("roles.\(role) only checks: it is woken by the person, or by a wake asked of it, never by a timer")
        }
        if s.wake == .timer, s.every == nil { problems.append("roles.\(role): a timer role says how often (every: minutes)") }
        if s.wake != .timer, s.every != nil { problems.append("roles.\(role).every: only a timer role wakes every so often") }
        if s.runs == .terminal, s.wake == .timer {
            problems.append("roles.\(role): a role that ends with its terminal cannot wake on a timer")
        }
        if s.permissions == .ask, s.runs != .terminal {
            problems.append("roles.\(role).permissions: ask is only for a role in a session open in front of the person; skip or deny")
        }
        if s.agent == .consult, table["permissions"] != nil {
            problems.append("roles.\(role).permissions: a consult role runs no tools, so it has no permissions")
        }
        if s.host == .mac, s.wake == .timer {
            notes.append("roles.\(role) asks for a timer on the Mac, which sleeps: kept, and nothing starts it yet")
        }
        return (s, problems, notes)
    }
}

/// What «Change team…» shows before it applies (§4.7): who enters, who
/// leaves, who changes. A role that leaves leaves its items to the director,
/// or to the person (`lampd item gone --owner project/role`).
public struct TeamDiff: Sendable, Equatable {
    public var entering: [String]
    public var leaving: [String]
    /// A role kept whose instructions, chart place, skills or settings changed.
    public var changing: [String]
    /// The mode, the director or the account changed.
    public var teamChanged: Bool

    public var isEmpty: Bool { entering.isEmpty && leaving.isEmpty && changing.isEmpty && !teamChanged }

    public init(from old: TeamPackage, to new: TeamPackage) {
        let before = Set(old.roles.map(\.slug))
        let after = Set(new.roles.map(\.slug))
        entering = after.subtracting(before).sorted()
        leaving = before.subtracting(after).sorted()
        changing = before.intersection(after).sorted().filter { old.role($0) != new.role($0) }
        teamChanged = old.mode != new.mode || old.director != new.director || old.account != new.account
    }

    /// Where a leaving role's open items go.
    public func heir(in new: TeamPackage) -> String {
        new.mode == .org ? (new.director ?? "you") : "you"
    }
}
