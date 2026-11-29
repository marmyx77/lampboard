// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/teams-catalog/src/catalog-builder.ts, `readTeamPackageGraph`, `validateLocalReferences`,
// `collectRequiredSkills`, `collectSourceRefs`, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: files handed in; a recurring task needs its project; an unpinned outside source
// of a bundled team is a problem where it is read. See Ported/PAPERCLIP.md.
import Foundation

/// One team's folder read for a catalog: its graph, its references, the skills it asks for.
struct CatalogTeamReader {

    private struct Part {
        var path: String
        var fields: [String: Frontmatter.Value]
        var slug: String
    }

    let place: CatalogPlace
    let files: [String: Data]
    let skills: [CatalogSkill]
    var problems: [String] = []

    private var parts: [CatalogFile.Kind: [Part]] = [:]
    private var needs: [SkillNeed] = []

    init(place: CatalogPlace, files: [String: Data], skills: [CatalogSkill]) {
        self.place = place
        self.files = files
        self.skills = skills
    }

    mutating func read() -> CatalogTeam? {
        let file = place.path + "/TEAM.md"
        let doc = Frontmatter.parse(String(decoding: files["TEAM.md"] ?? Data(), as: UTF8.self))
        let head = CatalogBuilder.header(doc, place, file, &problems)
        let schema = doc.fields["schema"]?.text == TeamFormat.schema
        if !schema { problems.append("\(file) schema must be \(TeamFormat.schema).") }
        let recommended = CatalogBuilder.words(doc.fields, "recommendedForCompanyTypes", file, &problems)
        let tags = CatalogBuilder.words(doc.fields, "tags", file, &problems)
        let inventory = CatalogInventory.make(files, entry: "TEAM.md", prefix: place.path)
        problems += inventory.problems
        graph()
        let root = references(doc.fields)
        requiredSkills(doc.fields)
        let sources = sourceRefs(doc.fields)
        let inputs = envInputs()
        guard let (name, description) = head, schema else { return nil }
        let tasks = parts[.task] ?? []
        let recurring = tasks.filter { $0.fields["recurring"]?.bool == true }.count
        return CatalogTeam(
            place: place, name: name, description: description, recommendedFor: recommended, tags: tags,
            counts: .init(agents: slugs(.agent).count, projects: slugs(.project).count, tasks: tasks.count - recurring, routines: recurring,
                          localSkills: slugs(.skill).count, catalogSkills: needs.filter { $0.type == .catalog }.count,
                          externalSkillSources: sources.filter { $0.type != "include" }.count),
            rootRoles: root.map { [$0] } ?? [], roles: slugs(.agent).sorted(), projects: slugs(.project).sorted(), skills: needs, inputs: inputs,
            sources: sources, files: inventory.files, trust: CatalogInventory.trust(inventory.files, external: !sources.isEmpty),
            contentHash: CatalogInventory.hash(inventory.files))
    }

    private func slugs(_ kind: CatalogFile.Kind) -> [String] { (parts[kind] ?? []).map(\.slug) }

    private mutating func graph() {
        for path in files.keys.sorted() {
            let kind = CatalogInventory.kind(of: path)
            guard [.agent, .project, .task, .skill].contains(kind) else { continue }
            let doc = Frontmatter.parse(String(decoding: files[path]!, as: UTF8.self))
            if !doc.hasFrontmatter { problems.append("\(place.path)/\(path) must start with YAML frontmatter.") }
            let slug = doc.fields["slug"]?.text ?? TeamFormat.slugOf(path)
            CatalogBuilder.slug("\(kind.rawValue) slug", slug, "\(place.path)/\(path)", &problems)
            if kind != .task, slugs(kind).contains(slug) { problems.append("Duplicate \(kind.rawValue) \"\(slug)\" in \(place.path).") }
            parts[kind, default: []].append(Part(path: path, fields: doc.fields, slug: slug))
        }
    }

    private mutating func references(_ fields: [String: Frontmatter.Value]) -> String? {
        var root: String?
        if let ref = fields["manager"]?.text {
            let path = resolve(ref)
            root = path.flatMap { path in parts[.agent]?.first { $0.path == path }?.slug }
            if root == nil { problems.append("\(place.path)/TEAM.md manager must resolve to an AGENTS.md file inside the team package: \(ref).") }
        } else {
            problems.append("\(place.path)/TEAM.md frontmatter must include manager.")
        }
        for ref in includes(fields) where !Self.isExternal(ref) {
            if let path = resolve(ref), files[path] == nil { problems.append("\(place.path)/TEAM.md include does not exist: \(ref).") }
        }
        func known(_ part: Part, _ field: String, _ value: String?, _ kind: CatalogFile.Kind, _ label: String) -> String? {
            guard let value, value != "null", !slugs(kind).contains(value) else { return nil }
            return "\(place.path)/\(part.path) \(field) references unknown \(label) slug \"\(value)\"."
        }
        for part in parts[.agent] ?? [] { problems += [known(part, "reportsTo", part.fields["reportsTo"]?.text, .agent, "agent")].compactMap { $0 } }
        for part in parts[.project] ?? [] {
            problems += [known(part, "owner", part.fields["owner"]?.text ?? part.fields["leadAgent"]?.text, .agent, "agent")].compactMap { $0 }
        }
        for part in parts[.task] ?? [] {
            problems += [known(part, "assignee", part.fields["assignee"]?.text, .agent, "agent"),
                         known(part, "project", part.fields["project"]?.text, .project, "project")].compactMap { $0 }
            if part.fields["recurring"]?.bool == true, part.fields["project"]?.text == nil {
                problems.append("\(place.path)/\(part.path) is recurring and names no project.")
            }
        }
        return root
    }

    static func isExternal(_ ref: String) -> Bool {
        ref.range(of: #"^(https?://|(skills_sh|github|url|agent_package|local_path):)"#, options: .regularExpression) != nil
    }

    private func includes(_ fields: [String: Frontmatter.Value]) -> [String] {
        guard case .list(let items)? = fields["includes"] else { return [] }
        return items.compactMap { $0.text ?? $0.map?["path"]?.text }
    }

    private mutating func resolve(_ ref: String) -> String? {
        guard !Self.isExternal(ref) else { return nil }
        var found: [TeamProblem] = []
        let path = TeamFormat.resolve(ref, &found)
        problems += found.map { "\(place.path)/\($0.file) \($0.message)." }
        return path
    }

    // MARK: skills

    private mutating func add(_ need: SkillNeed) {
        if let i = needs.firstIndex(where: { $0.identity == need.identity }) {
            needs[i].roles = Array(Set(needs[i].roles + need.roles)).sorted()
        } else {
            needs.append(need)
        }
    }

    private mutating func requiredSkills(_ fields: [String: Frontmatter.Value]) {
        for part in parts[.agent] ?? [] {
            for ref in CatalogBuilder.words(part.fields, "skills", "\(place.path)/\(part.path)", &problems) { add(named(ref, [part.slug], part.path)) }
        }
        if let value = fields["requiredSkills"] {
            if case .list(let items) = value {
                for item in items { if let need = declared(item) { add(need) } }
            } else {
                problems.append("\(place.path)/TEAM.md frontmatter field requiredSkills must be an array.")
            }
        }
        needs.sort { ($0.type.rawValue, $0.ref) < ($1.type.rawValue, $1.ref) }
    }

    private mutating func named(_ ref: String, _ roles: [String], _ file: String) -> SkillNeed {
        if slugs(.skill).contains(ref) { return SkillNeed(type: .local, ref: ref, roles: roles, resolved: true) }
        if let skill = CatalogLookup.find(ref, skills) {
            return SkillNeed(type: .catalog, ref: ref, roles: roles, resolved: true, catalogKey: skill.key, catalogID: skill.id)
        }
        problems.append("\(place.path)/\(file) skill reference \"\(ref)\" does not resolve to a local team skill or a catalog skill.")
        return SkillNeed(type: .catalog, ref: ref, roles: roles, resolved: false)
    }

    private mutating func declared(_ value: Frontmatter.Value) -> SkillNeed? {
        if let ref = value.text { return named(ref, [], "TEAM.md") }
        guard let table = value.map else {
            problems.append("\(place.path)/TEAM.md requiredSkills entries must be strings or objects.")
            return nil
        }
        let said = table["type"]?.text ?? table["sourceType"]?.text ?? "catalog"
        guard let type = SkillNeed.Source(rawValue: said) else {
            problems.append("\(place.path)/TEAM.md requiredSkills type \"\(said)\" is not supported.")
            return nil
        }
        guard let ref = ["ref", "key", "slug", "url", "path"].compactMap({ table[$0]?.text }).first else {
            problems.append("\(place.path)/TEAM.md requiredSkills \(said) entry must include a ref, key, slug, url, or path.")
            return SkillNeed(type: type, ref: "", resolved: false)
        }
        let roles = (table["agentSlugs"]?.texts ?? []).filter { slugs(.agent).contains($0) }.sorted()
        if type == .catalog || type == .local {
            let need = named(ref, roles, "TEAM.md")
            if type == .local, need.type != .local, need.resolved {
                problems.append("\(place.path)/TEAM.md required local skill \"\(ref)\" does not resolve to skills/<slug>/SKILL.md.")
                return SkillNeed(type: .local, ref: ref, roles: roles, resolved: false)
            }
            return need
        }
        return SkillNeed(type: type, ref: ref, roles: roles, resolved: true, commit: table["commit"]?.text ?? table["sourceRef"]?.text)
    }

    private mutating func sourceRefs(_ fields: [String: Frontmatter.Value]) -> [CatalogTeam.SourceRef] {
        var refs = includes(fields).filter(Self.isExternal).map { ref in
            CatalogTeam.SourceRef(type: "include", ref: ref, pinned: SkillNeed.isPinned(ref))
        }
        for need in needs where need.type != .catalog && need.type != .local {
            refs.append(.init(type: need.type.rawValue, ref: need.ref, pinned: SkillNeed.isPin(need.commit)))
        }
        for ref in refs where !ref.pinned && place.kind == .bundled {
            problems.append("\(place.path)/TEAM.md outside source \"\(ref.ref)\" must be pinned to a commit.")
        }
        return refs.sorted { ($0.type, $0.ref) < ($1.type, $1.ref) }
    }

    private mutating func envInputs() -> [EnvInput] {
        var out: [EnvInput] = []
        for part in parts[.agent] ?? [] { out += EnvInput.read(part.fields, role: part.slug, project: nil, file: "\(place.path)/\(part.path)", &problems) }
        for part in parts[.project] ?? [] { out += EnvInput.read(part.fields, role: nil, project: part.slug, file: "\(place.path)/\(part.path)", &problems) }
        var seen: Set<String> = []
        return out.filter { seen.insert("\($0.role ?? ""):\($0.project ?? ""):\($0.key)").inserted }
    }
}
