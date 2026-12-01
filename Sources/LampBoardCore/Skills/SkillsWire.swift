import Foundation

/// The skills a machine keeps, as they travel to the Mac (`NodeToMac.skills`):
/// a list, never a skill's text.
public struct SkillsWire: Codable, Equatable, Sendable {
    public struct Carried: Codable, Equatable, Sendable, Identifiable {
        public var key: String
        public var slug: String
        public var description: String
        public var id: String { key }
        public init(key: String, slug: String, description: String) {
            self.key = key; self.slug = slug; self.description = description
        }
    }

    public var at: Date
    /// What this `lampd` does when it is asked: `SkillAsk.Verb`. The rest is drawn off.
    public var can: [String]
    public var skills: [SkillWire]
    /// The ones that come with LampBoard and are not kept yet.
    public var carried: [Carried]
    public var broken: String?

    public init(at: Date, can: [String] = [], skills: [SkillWire] = [], carried: [Carried] = [], broken: String? = nil) {
        self.at = at; self.can = can; self.skills = skills; self.carried = carried; self.broken = broken
    }
    public func does(_ verb: SkillAsk.Verb) -> Bool { can.contains(verb.rawValue) }
}

public struct SkillWire: Codable, Equatable, Sendable, Identifiable {
    public struct Version: Codable, Equatable, Sendable {
        public var n: Int
        public var why: String
        public var at: Date
        public init(n: Int, why: String, at: Date) { self.n = n; self.why = why; self.at = at }
    }
    public var id: String
    public var slug: String
    public var name: String
    public var description: String
    /// `KeptSkill.Source`.
    public var source: String
    public var locator: String?
    public var commit: String?
    /// Made or copied here: its text may be changed.
    public var mine: Bool
    /// Its files are here and are what they were.
    public var available: Bool
    public var versions: [Version]
    /// The roles that have it: `project/role`.
    public var usedBy: [String]
    /// What to look at in it, by code.
    public var codes: [String]
    /// The roles kept on one version of it, and which.
    public var pins: [String: Int]?

    public init(id: String, slug: String, name: String, description: String, source: String, locator: String? = nil, commit: String? = nil,
                mine: Bool = false, available: Bool = true, versions: [Version] = [], usedBy: [String] = [], codes: [String] = [], pins: [String: Int]? = nil) {
        self.id = id; self.slug = slug; self.name = name; self.description = description; self.source = source; self.locator = locator
        self.commit = commit; self.mine = mine; self.available = available; self.versions = versions; self.usedBy = usedBy; self.codes = codes; self.pins = pins
    }
    public var version: Int { versions.last?.n ?? 1 }
    /// The version a role has: the one it is kept on, else the last.
    public func version(of role: String) -> Int { pins?[role] ?? version }
}

/// What the person asks of a machine's skills from the Mac: `MacToNode.skill`,
/// done as `lampd skill` does it, and answered by the question's own name.
public struct SkillAsk: Codable, Equatable, Sendable {
    public enum Verb: String, Codable, Sendable, CaseIterable {
        case list, text, standing, look, add, update, reset, new, edit, rename, fork, remove, scan, take, assign, restore, pin
        /// Try it (T-S14): `mode` says what of it, `SkillAsk.tries`; a try is named by `name`.
        case `try`
    }
    public var ask: String
    public var verb: Verb
    public var skill: String?
    public var version: Int?
    /// An address, a carried skill's name; for `scan` and `take`, the project's folder.
    public var source: String?
    public var name: String?
    public var about: String?
    public var text: String?
    public var role: String?
    public var mode: String?
    public var paths: [String]?

    public init(ask: String = UUID().uuidString, verb: Verb, skill: String? = nil, version: Int? = nil, source: String? = nil, name: String? = nil,
                about: String? = nil, text: String? = nil, role: String? = nil, mode: String? = nil, paths: [String]? = nil) {
        self.ask = ask; self.verb = verb; self.skill = skill; self.version = version; self.source = source; self.name = name
        self.about = about; self.text = text; self.role = role; self.mode = mode; self.paths = paths
    }

    /// What a try may be asked: started, listed, cancelled while it goes, deleted once over, run again as it was.
    public static let tries = ["start", "list", "cancel", "delete", "again"]

    /// Why it cannot be taken, or nil: nothing in it may read as an option of a command.
    public var problem: String? {
        if ask.isEmpty || ask.utf8.count > 64 { return "a question about skills has a name of its own" }
        let words = [skill, source, name, about, role, mode].compactMap { $0 } + (paths ?? [])
        for word in words where word.hasPrefix("-") || word.utf8.count > 2000 || word.contains("\0") || word.contains("\n") { return "a word that is none: \(word.prefix(40))" }
        switch verb {
        case .list: return nil
        case .look, .add:
            guard let source, !source.isEmpty else { return "no source was given" }
            // A folder of the machine is reached by looking in a project, never by its path.
            return source.hasPrefix("/") || source.hasPrefix(".") || source.hasPrefix("~") ? "an address, or a skill that comes with LampBoard" : nil
        case .scan, .take:
            guard let source, source.hasPrefix("/"), !source.split(separator: "/").contains("..") else { return "the folder of a project is needed" }
            return verb == .take && (paths ?? []).isEmpty ? "nothing was chosen" : nil
        case .new: return (name ?? "").isEmpty ? "it needs a name" : nil
        case .assign:
            if skill == nil || role == nil { return "a skill and a role are needed" }
            return ["add", "remove"].contains(mode ?? "") ? nil : "add or remove"
        case .pin: return skill == nil || role == nil ? "a skill and a role are needed" : nil
        case .restore: return skill == nil || version == nil ? "a skill and its version are needed" : nil
        case .try:
            guard skill != nil, let mode, Self.tries.contains(mode) else { return "a try names its skill, and \(Self.tries.joined(separator: ", "))" }
            if mode == "start", role == nil || (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "a try needs a role and what to ask" }
            if (text ?? "").count > SkillTrial.inputLimit { return "what to ask is too long" }
            return ["cancel", "delete", "again"].contains(mode) && (name ?? "").isEmpty ? "which try?" : nil
        default: return skill == nil ? "a question about a skill names it" : nil
        }
    }
}

public struct SkillAnswer: Codable, Equatable, Sendable {
    public struct Found: Codable, Equatable, Sendable, Identifiable {
        public var folder: String
        /// `new`, `kept`, `carried`, `conflict`.
        public var state: String
        public var id: String { folder }
        public init(folder: String, state: String) { self.folder = folder; self.state = state }
    }
    public struct Finding: Codable, Equatable, Sendable {
        public var words: String
        public var place: String?
        /// It stops the skill from being added.
        public var stops: Bool
        public init(words: String, place: String? = nil, stops: Bool) { self.words = words; self.place = place; self.stops = stops }
    }
    public var ask: String
    public var why: String?
    /// What was said of it, a line each.
    public var lines: [String]?
    public var text: String?
    public var found: [Found]?
    public var findings: [Finding]?
    /// What was looked at is called this, and is fixed at this commit.
    public var slug: String?
    public var commit: String?
    /// Its origin has another version; nil, it cannot be read now.
    public var update: Bool?
    public var gone: Bool?
    /// A skill's tries, newest first (T-S14).
    public var trials: [SkillTrial]?

    public init(ask: String, why: String? = nil) {
        self.ask = ask
        self.why = why
    }
}
