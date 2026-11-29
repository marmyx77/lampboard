// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/teams-catalog/src/catalog-builder.ts, `buildCatalogManifest`, `discoverTeamCandidates`,
// `buildCatalogTeam`, and the same of packages/skills-catalog/src/catalog-builder.ts, at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a catalog's files handed in with its folders, no disk; teams and skills in one;
// the references read in `CatalogTeamReader`. See Ported/PAPERCLIP.md.
import Foundation

/// A catalog's folder, as it was read: every file under `catalog/`, and every
/// folder, so that an empty one is seen.
public struct CatalogSource: Sendable {
    public var files: [String: Data]
    public var folders: Set<String>
    /// What the disk itself refused: a link, a file that could not be read.
    public var problems: [String]

    public init(files: [String: Data], folders: Set<String> = [], problems: [String] = []) {
        self.files = files
        self.problems = problems
        var all = folders
        for path in files.keys {
            var parts = path.split(separator: "/").dropLast()
            while !parts.isEmpty {
                all.insert(parts.joined(separator: "/"))
                parts = parts.dropLast()
            }
        }
        self.folders = all
    }

    /// The files under a folder, by their path inside it.
    func inside(_ folder: String) -> [String: Data] {
        var out: [String: Data] = [:]
        for (path, data) in files where path.hasPrefix(folder + "/") { out[String(path.dropFirst(folder.count + 1))] = data }
        return out
    }
}

extension CarriedSkills {
    /// Read once, as any catalog is.
    static let built = CatalogBuilder.build(CatalogSource(files: files.mapValues { Data($0.utf8) }))
    public static var skills: [CatalogSkill] { built.manifest.skills }
    public static var problems: [String] { built.problems }
    public static var slugs: Set<String> { Set(skills.map(\.slug)) }

    /// A carried skill's own files, by their path inside it.
    public static func contents(_ skill: CatalogSkill) -> [String: Data] {
        CatalogSource(files: files.mapValues { Data($0.utf8) }).inside(skill.place.path)
    }
}

public enum CatalogBuilder {

    static let entries = ["TEAM.md", "SKILL.md"]

    /// The catalog, and every problem it has.
    /// - Parameter carried: skills of another catalog a team may name.
    public static func build(_ source: CatalogSource, carried: [CatalogSkill] = []) -> (manifest: CatalogManifest, problems: [String]) {
        var problems = source.problems
        guard source.folders.contains("catalog") else { return (CatalogManifest(), problems + ["catalog directory is missing."]) }
        let places = discover(source, &problems)
        var manifest = CatalogManifest()
        for place in places where source.files[place.path + "/SKILL.md"] != nil && source.files[place.path + "/TEAM.md"] == nil {
            if let skill = skill(place, source, &problems) { manifest.skills.append(skill) }
        }
        manifest.skills.sort { $0.id < $1.id }
        let known = manifest.skills + carried.filter { c in !manifest.skills.contains { $0.id == c.id } }
        for place in places where source.files[place.path + "/TEAM.md"] != nil {
            var reader = CatalogTeamReader(place: place, files: source.inside(place.path), skills: known)
            if let team = reader.read() { manifest.teams.append(team) }
            problems += reader.problems
        }
        manifest.teams.sort { $0.id < $1.id }
        return (manifest, problems)
    }

    private static func discover(_ source: CatalogSource, _ problems: inout [String]) -> [CatalogPlace] {
        var places: [CatalogPlace] = []
        for path in source.files.keys.sorted() where path.hasPrefix("catalog/") && entries.contains((path as NSString).lastPathComponent) {
            let parts = path.split(separator: "/").map(String.init)
            let kind = CatalogKind(rawValue: parts[1])
            // A skill of a team's own is under its folder, deeper.
            let ofTeam = parts.count > 5 && source.files[parts[0..<4].joined(separator: "/") + "/TEAM.md"] != nil
            if kind == nil || (parts.count != 5 && !ofTeam) {
                problems.append("\(path) is not under catalog/<bundled|optional>/<category>/<slug>/\(parts.last!).")
            }
        }
        for folder in source.folders.sorted() {
            let parts = folder.split(separator: "/").map(String.init)
            guard parts.count == 4, parts[0] == "catalog", let kind = CatalogKind(rawValue: parts[1]) else { continue }
            let place = CatalogPlace(kind: kind, category: parts[2], slug: parts[3])
            let has = entries.filter { source.files[folder + "/" + $0] != nil }
            if has.isEmpty { problems.append("\(folder) is missing TEAM.md or SKILL.md.") }
            if has.count == 2 { problems.append("\(folder) must contain either TEAM.md or SKILL.md, not both.") }
            guard has.count == 1 else { continue }
            slug("category", place.category, folder, &problems)
            slug("slug", place.slug, folder, &problems)
            places.append(place)
        }
        // A team and a skill may share a slug; two of the same kind may not.
        for entry in entries {
            var seen: [String: String] = [:]
            for place in places where source.files[place.path + "/" + entry] != nil {
                if let first = seen[place.slug] {
                    problems.append("Duplicate catalog slug \"\(place.slug)\" in \(first) and \(place.path).")
                } else {
                    seen[place.slug] = place.path
                }
            }
        }
        return places
    }

    private static func skill(_ place: CatalogPlace, _ source: CatalogSource, _ problems: inout [String]) -> CatalogSkill? {
        let files = source.inside(place.path)
        let file = place.path + "/SKILL.md"
        let doc = Frontmatter.parse(String(decoding: files["SKILL.md"] ?? Data(), as: UTF8.self))
        let head = header(doc, place, file, &problems)
        let roles = words(doc.fields, "recommendedForRoles", file, &problems)
        let tags = words(doc.fields, "tags", file, &problems)
        let inventory = CatalogInventory.make(files, entry: "SKILL.md", prefix: place.path)
        problems += inventory.problems
        guard let (name, description) = head else { return nil }
        return CatalogSkill(place: place, name: name, description: description, recommendedForRoles: roles, tags: tags,
                            files: inventory.files, trust: CatalogInventory.trust(inventory.files), contentHash: CatalogInventory.hash(inventory.files))
    }

    /// What a team's and a skill's header both say.
    static func header(_ doc: Frontmatter.Document, _ place: CatalogPlace, _ file: String, _ problems: inout [String]) -> (String, String)? {
        if !doc.hasFrontmatter { problems.append("\(file) must start with YAML frontmatter.") }
        let name = doc.fields["name"]?.text, description = doc.fields["description"]?.text
        if name == nil { problems.append("\(file) frontmatter must include name.") }
        if description == nil { problems.append("\(file) frontmatter must include description.") }
        for (field, wanted) in [("key", place.key), ("slug", place.slug), ("category", place.category)] {
            if let said = doc.fields[field]?.text, said != wanted { problems.append("\(file) \(field) must be \(wanted).") }
        }
        guard let name, let description else { return nil }
        return (name, description)
    }

    static func words(_ fields: [String: Frontmatter.Value], _ field: String, _ file: String, _ problems: inout [String]) -> [String] {
        guard let value = fields[field] else { return [] }
        if let list = value.texts { return list }
        problems.append("\(file) frontmatter field \(field) must be an array of strings.")
        return []
    }

    static func slug(_ label: String, _ value: String, _ file: String, _ problems: inout [String]) {
        if !TeamFormat.isSlug(value) { problems.append("\(file) has invalid \(label) \"\(value)\"; use lowercase URL slugs.") }
    }
}
