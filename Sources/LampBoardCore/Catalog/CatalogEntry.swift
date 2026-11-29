// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/teams-catalog/src/catalog-builder.ts and packages/skills-catalog/src/catalog-builder.ts,
// the inventory, `deriveTrustLevel`, `buildContentHash` and the manifest, at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: files handed in, no disk; one inventory for teams and skills; LampBoard's ids;
// the hash is over lines, not JSON. See Ported/PAPERCLIP.md.
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// One file of a team's or a skill's folder, as the catalog knows it.
public struct CatalogFile: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case team, agent, project, task, skill, sidecar, readme, reference, script, asset, markdown, other }

    public var path: String
    public var kind: Kind
    public var size: Int
    public var sha256: String
}

/// What a folder may do, from what is in it, the mildest first.
public enum CatalogTrust: String, Codable, Sendable, CaseIterable, Comparable {
    case markdown = "markdown_only"
    case assets
    case scripts = "scripts_executables"
    case external = "external_sources"

    public static func < (a: CatalogTrust, b: CatalogTrust) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
}

public enum CatalogKind: String, Codable, Sendable, CaseIterable { case bundled, optional }

/// Where a folder sits in a catalog: `catalog/<kind>/<category>/<slug>`.
public struct CatalogPlace: Codable, Sendable, Equatable, Hashable {
    public var kind: CatalogKind
    public var category: String
    public var slug: String

    public init(kind: CatalogKind, category: String, slug: String) {
        self.kind = kind
        self.category = category
        self.slug = slug
    }

    public var id: String { "lampboard:\(kind.rawValue):\(category):\(slug)" }
    public var key: String { "lampboard/\(kind.rawValue)/\(category)/\(slug)" }
    public var path: String { "catalog/\(kind.rawValue)/\(category)/\(slug)" }
}

public enum CatalogInventory {
    public static let maxBytes = 1024 * 1024

    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { let s = String($0, radix: 16); return s.count == 1 ? "0" + s : s }.joined()
    }

    public static func kind(of path: String) -> CatalogFile.Kind {
        switch path.split(separator: "/").last.map(String.init) ?? "" {
        case "TEAM.md" where path == "TEAM.md": return .team
        case "AGENTS.md": return .agent
        case "PROJECT.md": return .project
        case "TASK.md": return .task
        case "SKILL.md": return .skill
        default: break
        }
        if path == TeamFormat.sidecar { return .sidecar }
        if path == "README.md" { return .readme }
        for (folder, kind) in [("references", CatalogFile.Kind.reference), ("scripts", .script), ("assets", .asset)]
        where path.hasPrefix(folder + "/") || path.contains("/\(folder)/") { return kind }
        return path.hasSuffix(".md") || path.hasSuffix(".mdx") ? .markdown : .other
    }

    /// A skill's file, as company-skills.ts `classifyInventoryKind` has it: a script
    /// is one wherever it lies, by its ending.
    public static func skillKind(of path: String) -> CatalogFile.Kind {
        let lower = path.lowercased(), name = lower.split(separator: "/").last.map(String.init) ?? ""
        if [".sh", ".bash", ".js", ".mjs", ".cjs", ".ts", ".py", ".rb"].contains(where: name.hasSuffix) { return .script }
        let named = kind(of: lower == "skill.md" ? "SKILL.md" : lower)
        guard named == .markdown || named == .other else { return named }
        if [".png", ".jpg", ".jpeg", ".gif", ".svg", ".webp", ".pdf"].contains(where: name.hasSuffix) { return .asset }
        return named
    }

    /// A folder's files, its entry first, with what is wrong with them.
    public static func make(_ files: [String: Data], entry: String, prefix: String,
                            kind: (String) -> CatalogFile.Kind = CatalogInventory.kind) -> (files: [CatalogFile], problems: [String]) {
        var out: [CatalogFile] = []
        var problems: [String] = []
        for (path, data) in files {
            if PlainPath.read(path) == nil {
                problems.append("\(prefix)/\(path) has an invalid inventory path.")
                continue
            }
            if data.count > maxBytes { problems.append("\(prefix)/\(path) exceeds \(maxBytes) bytes.") }
            out.append(CatalogFile(path: path, kind: kind(path), size: data.count, sha256: sha256(data)))
        }
        out.sort { $0.path == entry || ($1.path != entry && $0.path < $1.path) }
        if out.first?.path != entry { problems.append("\(prefix) inventory does not contain \(entry).") }
        return (out, problems.sorted())
    }

    public static func trust(_ files: [CatalogFile], external: Bool = false) -> CatalogTrust {
        if external { return .external }
        if files.contains(where: { $0.kind == .script }) { return .scripts }
        return files.contains { $0.kind == .asset || $0.kind == .other || $0.kind == .sidecar } ? .assets : .markdown
    }

    /// The same for the same files, whatever order they came in.
    public static func hash(_ files: [CatalogFile]) -> String {
        let lines = files.sorted { $0.path < $1.path }.map { "\($0.sha256)  \($0.path)\n" }.joined()
        return "sha256:" + sha256(Data(lines.utf8))
    }
}

/// A skill of the catalog.
public struct CatalogSkill: Codable, Sendable, Equatable {
    public var place: CatalogPlace
    public var name: String
    public var description: String
    public var recommendedForRoles: [String]
    public var tags: [String]
    public var files: [CatalogFile]
    public var trust: CatalogTrust
    public var contentHash: String
    public var id: String { place.id }
    public var key: String { place.key }
    public var slug: String { place.slug }
}

/// A team of the catalog.
public struct CatalogTeam: Codable, Sendable, Equatable {
    public struct Counts: Codable, Sendable, Equatable {
        public var agents, projects, tasks, routines, localSkills, catalogSkills, externalSkillSources: Int

        public init(agents: Int, projects: Int, tasks: Int, routines: Int, localSkills: Int, catalogSkills: Int, externalSkillSources: Int) {
            self.agents = agents
            self.projects = projects
            self.tasks = tasks
            self.routines = routines
            self.localSkills = localSkills
            self.catalogSkills = catalogSkills
            self.externalSkillSources = externalSkillSources
        }
    }

    public var place: CatalogPlace
    public var name: String
    public var description: String
    public var recommendedFor: [String]
    public var tags: [String]
    public var counts: Counts
    public var rootRoles: [String]
    public var roles: [String]
    public var projects: [String]
    public var skills: [SkillNeed]
    public var inputs: [EnvInput]
    public var sources: [SourceRef]
    public var files: [CatalogFile]
    public var trust: CatalogTrust
    public var contentHash: String
    public var id: String { place.id }
    public var key: String { place.key }
    public var slug: String { place.slug }

    public struct SourceRef: Codable, Sendable, Equatable {
        public var type: String
        public var ref: String
        public var pinned: Bool
    }
}

/// Everything a catalog has, and everything wrong with it, said together.
public struct CatalogManifest: Codable, Sendable, Equatable {
    public var schemaVersion = 1
    public var teams: [CatalogTeam] = []
    public var skills: [CatalogSkill] = []

    public init() {}

    /// The file kept beside the catalog: the same bytes for the same catalog.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(self) + Data("\n".utf8)
    }

    /// What is wrong with the manifest kept, against the catalog as it is.
    public func staleness(of kept: Data?) -> String? {
        guard let kept, (try? JSONDecoder().decode(CatalogManifest.self, from: kept)) != nil else { return "catalog.json is missing or invalid." }
        return kept == (try? encoded()) ? nil : "catalog.json is stale."
    }
}
