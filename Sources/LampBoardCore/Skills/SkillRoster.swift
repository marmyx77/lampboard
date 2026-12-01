// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/routes/agents.ts, the skill sync's modes, ui/src/lib/agent-skills-state.ts,
// ui/src/pages/agent-skills/agent-skill-filter.ts and agent-skill-source.ts, at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: one selection, with no versions; the modes' words. See Ported/PAPERCLIP.md.
import Foundation

/// The skills a role is given, and a change of them.
public enum SkillRoster {

    public enum Mode: String, Sendable, CaseIterable { case add, remove, replace }

    public struct Change: Sendable, Equatable {
        public var skills: [String]
        /// Kept, though no skill answers to them any more: to be seen and removed.
        public var missing: [String]

        public init(skills: [String], missing: [String]) {
            self.skills = skills
            self.missing = missing
        }
    }

    public struct Problem: Error, Equatable, CustomStringConvertible {
        public var description: String
        init(_ text: String) { description = text }
    }

    /// A change of the skills a role has. What was there and is gone from the
    /// catalog stays, and is said; what is new and unknown is refused.
    /// - Parameter resolve: the key of a reference, or nil.
    public static func apply(_ mode: String?, _ asked: [String], to had: [String], resolve: (String) -> String?) throws -> Change {
        guard let mode = mode.flatMap(Mode.init(rawValue:)) else {
            throw Problem("Say \"add\", \"remove\", or \"replace\": use \"replace\" only to overwrite every skill of the role.")
        }
        var keys: [String] = []
        for ref in asked {
            if let key = resolve(ref) {
                keys.append(key)
            } else if mode == .remove || had.contains(ref) {
                keys.append(ref)
            } else {
                throw Problem("\"\(ref)\" is no skill.")
            }
        }
        var out: [String]
        switch mode {
        case .add: out = had + keys
        case .remove: out = had.filter { !keys.contains($0) }
        case .replace: out = keys
        }
        var seen: Set<String> = []
        out = out.filter { seen.insert($0).inserted }
        return Change(skills: out, missing: out.filter { resolve($0) == nil })
    }

    /// What a director starts with (T-S11), as Paperclip gives a CEO its core skills
    /// (server/src/services/company-skills.ts PAPERCLIP_CORE_SKILL_KEYS, applied by
    /// routes/agents.ts#defaultRoleSkillSelections to role «ceo» only). Of those five,
    /// `paperclip` and `paperclip-board` are LampBoard's own manual, which every run has
    /// already (D236); `paperclip-converting-plans-to-tasks` is the carried task-planning;
    /// `paperclip-create-agent` and `para-memory-files` have no carried skill.
    // theirs: server/src/routes/agents.ts#defaultRoleSkillSelections at dadbc495
    public static let directorDefaults = ["lampboard/bundled/operations/task-planning"]

    /// The skills a role starts with, and those asked for, each once.
    public static func initial(isDirector: Bool, asked: [String], directorSkills: [String]) -> [String] {
        var seen: Set<String> = []
        return ((isDirector ? directorSkills : []) + asked).filter { seen.insert($0).inserted }
    }
}

/// A picker that saves by itself: the draft, what was saved, and the one that
/// failed, which is not sent again until it changes.
public struct SkillDraft: Sendable, Equatable {
    public var draft: [String]
    public var saved: [String]
    public var failed: [String]?
    public var loaded: Bool

    public init(draft: [String] = [], saved: [String] = [], failed: [String]? = nil, loaded: Bool = false) {
        self.draft = draft
        self.saved = saved
        self.failed = failed
        self.loaded = loaded
    }

    /// A selection is a set: an answer in another order is the same one.
    public static func same(_ a: [String], _ b: [String]) -> Bool { Set(a) == Set(b) }

    public var shouldSave: Bool {
        guard loaded, !Self.same(draft, saved) else { return false }
        return failed.map { !Self.same(draft, $0) } ?? true
    }

    /// What the machine says it has: taken as it is, unless the person has
    /// changed something not saved yet.
    public func applying(_ snapshot: [String]) -> (state: SkillDraft, skipsSave: Bool) {
        let replaces = !loaded || draft == saved
        return (SkillDraft(draft: replaces ? snapshot : draft, saved: snapshot, failed: failed, loaded: true), replaces)
    }
}

/// A skill in a list.
public struct SkillRow: Sendable, Equatable {
    public enum Origin: String, Sendable { case managed, userInstalled, unknown }
    public var key: String
    public var name: String
    public var slug: String?
    public var author: String?
    public var tagline: String?
    public var description: String?
    public var categories: [String]
    public var managed: Bool
    public var external: Bool
    public var origin: Origin?

    public init(key: String, name: String, slug: String? = nil, author: String? = nil, tagline: String? = nil, description: String? = nil,
                categories: [String] = [], managed: Bool = true, external: Bool = false, origin: Origin? = nil) {
        self.key = key
        self.name = name
        self.slug = slug
        self.author = author
        self.tagline = tagline
        self.description = description
        self.categories = categories
        self.managed = managed
        self.external = external
        self.origin = origin
    }

    public var haystack: String {
        [name, slug ?? "", author ?? "", tagline ?? "", description ?? "", categories.joined(separator: " ")].joined(separator: " ").lowercased()
    }

    public static func filter(_ rows: [SkillRow], _ query: String) -> [SkillRow] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return words.isEmpty ? rows : rows.filter { $0.haystack.contains(words) }
    }

    /// Somebody else's, seen and not changed: nothing of ours answers to it.
    public func isReadOnly(library: Set<String>) -> Bool {
        if library.contains(key) { return false }
        if origin == .userInstalled || origin == .unknown { return true }
        return !managed && external
    }

    // MARK: where it came from

    /// The source in a word: never a path of the machine.
    public static func sourceLabel(_ type: SkillNeed.Source, label: String?, locator: String? = nil) -> String {
        let label = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let shown = label.isEmpty || isPath(label) ? nil : label
        func repository(_ name: String) -> String { (Self.repository(label) ?? Self.repository(locator ?? "")).map { "\(name) · \($0)" } ?? name }
        switch type {
        case .github: return repository("GitHub")
        case .skillsSh: return repository("skills.sh")
        case .url: return [label, locator ?? ""].compactMap { URLComponents(string: $0)?.host }.first ?? "URL"
        case .localPath, .local: return shown ?? "Local folder"
        case .catalog, .agentPackage: return shown ?? "Catalog"
        }
    }

    static func isPath(_ s: String) -> Bool {
        ["/", "~/", "./", "../"].contains { s.hasPrefix($0) } || s.contains("\\") || (s.contains("/") && !s.contains(" / "))
            || s.range(of: #"^[A-Za-z]:[\\/]"#, options: .regularExpression) != nil
    }

    static func repository(_ raw: String) -> String? {
        let match = raw.range(of: #"github\.com[:/][^/\s]+/[^/#?\s]+"#, options: [.regularExpression, .caseInsensitive])
        let path = match.map { String(raw[$0].dropFirst("github.com/".count)) } ?? raw
        guard match != nil || raw.range(of: #"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\z"#, options: .regularExpression) != nil else { return nil }
        let parts = path.split(separator: "/").map(String.init)
        return parts.count == 2 ? "\(parts[0])/\(SkillSource.bareRepository(parts[1]))" : nil
    }
}
