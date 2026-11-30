// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/company-skills.ts, `discoverProjectWorkspaceSkillDirectories` and
// `readLocalSkillImportFromDirectory`, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: paths handed in, no disk; the roots of the agents LampBoard runs. See Ported/PAPERCLIP.md.
import Foundation

/// Where a project's own skills are looked for: a few folders, and no others
/// unless they are named.
public enum SkillScan {

    public static let roots = ["skills", "skills/.curated", "skills/.experimental", "skills/.system", ".agents/skills", ".agent/skills",
                               ".claude/skills", ".codex/skills", ".gemini/skills", ".opencode/skills"]
    /// What a skill at the root of a project takes with it: never the project.
    public static let rootFolders = ["references", "scripts", "assets"]

    public struct Found: Sendable, Equatable, Codable {
        public var folder: String
        public var root: String
        /// At the project's root: only its own support folders come with it.
        public var isRoot: Bool
        public init(folder: String, root: String, isRoot: Bool) {
            self.folder = folder
            self.root = root
            self.isRoot = isRoot
        }
    }

    /// - Parameter paths: the `SKILL.md` files of the project, by their path in it.
    public static func find(_ paths: [String], named: [String] = []) -> [Found] {
        var out: [Found] = []
        for path in paths where path == "SKILL.md" || path.hasSuffix("/SKILL.md") {
            if path == "SKILL.md" {
                out.append(Found(folder: ".", root: ".", isRoot: true))
                continue
            }
            let folder = String(path.dropLast("/SKILL.md".count))
            let root = folder.contains("/") ? String(folder[..<folder.lastIndex(of: "/")!]) : "."
            if roots.contains(root) || named.contains(folder) { out.append(Found(folder: folder, root: root, isRoot: false)) }
        }
        return out.sorted { $0.folder < $1.folder }
    }

    /// The files of one found, by their path in it.
    public static func files(_ found: Found, _ all: [String: Data]) -> [String: Data] {
        var out: [String: Data] = [:]
        for (path, data) in all {
            if found.isRoot {
                if path == "SKILL.md" || rootFolders.contains(where: { path.hasPrefix($0 + "/") }) { out[path] = data }
            } else if path.hasPrefix(found.folder + "/") {
                out[String(path.dropFirst(found.folder.count + 1))] = data
            }
        }
        return out
    }
}
