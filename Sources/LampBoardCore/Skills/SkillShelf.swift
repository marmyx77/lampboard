// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/company-skills.ts, `importPackageFiles`, `renameSkill`, `forkSkill`,
// `deleteSkill` and the update and drift of an installed skill, at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: one person's shelf, with no companies and no version pins; the bytes are kept by
// their hash by whoever holds the shelf; an origin is never written to. See Ported/PAPERCLIP.md.
import Foundation

/// A skill kept by `lampd`: what it is, where it came from, and every version it had.
public struct KeptSkill: Codable, Sendable, Equatable {
    public enum Source: String, Codable, Sendable { case carried, folder, zip, git, made, fork }

    public struct Origin: Codable, Sendable, Equatable {
        public var source: Source
        /// The folder, the archive or the repository; nothing for one made here.
        public var locator: String?
        public var commit: String?
        /// What its files were there when they were taken.
        public var hash: String
        /// The skill a fork was made from.
        public var parent: String?
        public init(source: Source, locator: String? = nil, commit: String? = nil, hash: String, parent: String? = nil) {
            self.source = source
            self.locator = locator
            self.commit = commit
            self.hash = hash
            self.parent = parent
        }
    }

    public struct Version: Codable, Sendable, Equatable {
        public var n: Int
        public var hash: String
        public var why: String
        public var at: Date
    }

    /// Its own, whatever it is called.
    public let id: String
    public var key: String
    public var slug: String
    public var name: String
    public var description: String
    public var origin: Origin
    public var files: [CatalogFile]
    public var hash: String
    public var codes: [String]
    public var versions: [Version]

    /// Made here, or a copy: the only ones edited and renamed.
    public var isManaged: Bool { origin.source == .made || origin.source == .fork }
}

/// The skills kept, and which role was given which.
public struct SkillShelf: Codable, Sendable, Equatable {

    public struct Problem: Error, Equatable, CustomStringConvertible {
        public var description: String
        public init(_ text: String) { description = text }
    }

    public enum OnConflict: String, Sendable, CaseIterable { case skip, rename, replace }
    public enum Outcome: String, Sendable { case created, skipped, renamed, replaced }

    public var skills: [KeptSkill] = []
    /// By `project/role`.
    public var roles: [String: [String]] = [:]
    /// A role that keeps one version of a skill, by its key: it stays on it when the
    /// skill goes on (S05). Nobody is on a pin that was not asked for.
    public var pins: [String: [String: Int]] = [:]
    /// The roles that were given a director's skills once (T-S11): taken away, they stay away.
    public var defaulted: [String] = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        skills = try c.decodeIfPresent([KeptSkill].self, forKey: .skills) ?? []
        roles = try c.decodeIfPresent([String: [String]].self, forKey: .roles) ?? [:]
        pins = try c.decodeIfPresent([String: [String: Int]].self, forKey: .pins) ?? [:]
        defaulted = try c.decodeIfPresent([String].self, forKey: .defaulted) ?? []
    }

    /// A director given its default skills, once, beside what it has (T-S11); nil when it had them.
    // theirs: server/src/routes/agents.ts#withDefaultRoleSkillSelections at dadbc495
    public mutating func startDirector(_ role: String) -> [String]? {
        guard !defaulted.contains(role) else { return nil }
        defaulted.append(role)
        let had = roles[role] ?? []
        let now = had + SkillRoster.directorDefaults.filter { !had.contains($0) }
        roles[role] = now.isEmpty ? nil : now
        return now
    }

    static func key(_ slug: String) -> String { "kept/\(slug)" }

    /// By id, key, or slug.
    public func find(_ ref: String) -> KeptSkill? { skills.first { $0.id == ref || $0.key == ref } ?? skills.first { $0.slug == ref } }

    /// What a `SKILL.md` and its files say of a skill.
    public struct Reading: Sendable {
        public var name: String
        public var description: String
        public var slug: String
        public var files: [CatalogFile]
        public var hash: String
        public var codes: [String]
    }

    /// The files read, looked at, and refused when the audit stops them.
    public static func read(_ files: [String: Data], slug wanted: String?, source: SkillNeed.Source? = nil, commit: String? = nil) throws -> Reading {
        let doc = Frontmatter.parse(String(decoding: files["SKILL.md"] ?? Data(), as: UTF8.self))
        let audit = SkillAudit.run(files)
        let stops = audit.findings.filter { $0.severity == .error }
        guard stops.isEmpty else {
            throw Problem("refused: " + stops.map { ($0.path.map { $0 + ": " } ?? "") + $0.message + " (\($0.code))" }.joined(separator: " "))
        }
        let name = doc.fields["name"]?.text ?? ""
        let slug = wanted ?? doc.fields["slug"]?.text ?? TeamFormat.slugify(name)
        guard TeamFormat.isSlug(slug) else { throw Problem("\"\(slug)\" is not a lowercase slug") }
        if let why = SkillAudit.refusal(slug: slug, files: files, source: source, commit: commit) { throw Problem(why) }
        let inventory = CatalogInventory.make(files, entry: "SKILL.md", prefix: slug, kind: CatalogInventory.skillKind)
        guard inventory.problems.isEmpty else { throw Problem(inventory.problems.joined(separator: " ")) }
        return Reading(name: name, description: doc.fields["description"]?.text ?? "", slug: slug, files: inventory.files,
                       hash: CatalogInventory.hash(inventory.files), codes: Array(Set(audit.findings.map(\.code))).sorted())
    }

    // MARK: keeping

    /// A skill kept. One of that slug already there: left as it is, unless it is
    /// said otherwise.
    public mutating func keep(_ r: Reading, origin: KeptSkill.Origin, key: String? = nil, onConflict: OnConflict = .skip, id: String, at: Date)
        -> (outcome: Outcome, skill: KeptSkill) {
        let wanted = key ?? Self.key(r.slug)
        if let i = skills.firstIndex(where: { $0.slug == r.slug || $0.key == wanted }) {
            switch onConflict {
            case .skip: return (.skipped, skills[i])
            case .replace:
                var skill = skills[i]
                skill.origin = origin
                Self.put(r, in: &skill, why: "replaced", at: at)
                skills[i] = skill
                return (.replaced, skill)
            case .rename:
                var n = 2
                while skills.contains(where: { $0.slug == "\(r.slug)-\(n)" || $0.key == Self.key("\(r.slug)-\(n)") }) { n += 1 }
                let skill = make(r, slug: "\(r.slug)-\(n)", key: Self.key("\(r.slug)-\(n)"), origin: origin, id: id, at: at)
                return (.renamed, skill)
            }
        }
        return (.created, make(r, slug: r.slug, key: wanted, origin: origin, id: id, at: at))
    }

    private mutating func make(_ r: Reading, slug: String, key: String, origin: KeptSkill.Origin, id: String, at: Date) -> KeptSkill {
        let skill = KeptSkill(id: id, key: key, slug: slug, name: r.name, description: r.description, origin: origin, files: r.files, hash: r.hash,
                              codes: r.codes, versions: [.init(n: 1, hash: r.hash, why: "kept", at: at)])
        skills.append(skill)
        return skill
    }

    private static func put(_ r: Reading, in skill: inout KeptSkill, why: String, at: Date) {
        skill.name = r.name
        skill.description = r.description
        skill.files = r.files
        skill.codes = r.codes
        guard skill.hash != r.hash else { return }
        skill.hash = r.hash
        skill.versions.append(.init(n: (skill.versions.last?.n ?? 0) + 1, hash: r.hash, why: why, at: at))
    }

    private func index(_ ref: String) throws -> Int {
        guard let skill = find(ref), let i = skills.firstIndex(where: { $0.id == skill.id }) else { throw Problem("no skill \"\(ref)\" is kept") }
        return i
    }

    // MARK: changing

    /// New files for a skill made here, from the version the writer read: a later
    /// one is never written over.
    @discardableResult
    public mutating func edit(_ ref: String, version: Int, _ r: Reading, at: Date) throws -> KeptSkill {
        let i = try index(ref)
        guard skills[i].isManaged else { throw Problem("\"\(skills[i].slug)\" comes from \(skills[i].origin.source.rawValue): fork it to change it") }
        guard skills[i].versions.last?.n == version else {
            throw Problem("\"\(skills[i].slug)\" is at version \(skills[i].versions.last?.n ?? 0), not \(version): read it again")
        }
        Self.put(r, in: &skills[i], why: "edited", at: at)
        return skills[i]
    }

    /// The origin's files, as they are now.
    @discardableResult
    public mutating func update(_ ref: String, _ r: Reading, commit: String?, at: Date) throws -> KeptSkill {
        let i = try index(ref)
        guard !skills[i].isManaged else { throw Problem("\"\(skills[i].slug)\" was made here: it has no origin to update from") }
        skills[i].origin.hash = r.hash
        skills[i].origin.commit = commit ?? skills[i].origin.commit
        Self.put(r, in: &skills[i], why: "updated", at: at)
        return skills[i]
    }

    public struct Renamed: Sendable, Equatable {
        public var skill: KeptSkill
        public var previousName: String
        public var previousSlug: String
        public var previousKey: String
        /// The roles that had it, now under its new key.
        public var roles: [String]
        public var changed: Bool
    }

    /// Whether a rename may be, and what it comes to: a slug not said is the new name's.
    public func renaming(_ ref: String, name: String, slug: String?) throws -> (name: String, slug: String, changes: Bool) {
        let skill = skills[try index(ref)]
        guard skill.isManaged else { throw Problem("\"\(skill.slug)\" comes from \(skill.origin.source.rawValue): it keeps its name") }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains(where: \.isNewline) else { throw Problem("a name is one line of words") }
        let slug = TeamFormat.slugify(slug ?? name)
        guard TeamFormat.isSlug(slug) else { throw Problem("\"\(slug)\" is not a lowercase slug") }
        if let other = skills.first(where: { $0.id != skill.id && $0.slug == slug }) { throw Problem("the slug \"\(slug)\" is another skill's: \(other.name)") }
        if slug != skill.slug, let other = skills.first(where: { $0.id != skill.id && $0.key == Self.key(slug) }) {
            throw Problem("the key \"\(Self.key(slug))\" is another skill's: \(other.name)")
        }
        return (name, slug, name != skill.name || slug != skill.slug)
    }

    public mutating func rename(_ ref: String, to slug: String, _ r: Reading, at: Date) throws -> Renamed {
        let i = try index(ref)
        let old = skills[i]
        let key = slug == old.slug ? old.key : Self.key(slug)
        Self.put(r, in: &skills[i], why: "renamed", at: at)
        skills[i].slug = slug
        skills[i].key = key
        var moved: [String] = []
        if key != old.key {
            for (role, keys) in roles where keys.contains(old.key) {
                roles[role] = keys.map { $0 == old.key ? key : $0 }
                if let n = pins[role]?.removeValue(forKey: old.key) { pins[role, default: [:]][key] = n }
                moved.append(role)
            }
        }
        return Renamed(skill: skills[i], previousName: old.name, previousSlug: old.slug, previousKey: old.key, roles: moved.sorted(), changed: true)
    }

    /// A copy to change, with where it comes from; the roles asked for have it instead.
    public mutating func fork(_ ref: String, as slug: String?, _ r: Reading, roles asked: [String], id: String, at: Date) throws -> KeptSkill {
        let parent = skills[try index(ref)]
        for role in asked where roles[role]?.contains(parent.key) != true { throw Problem("\(role) does not have \"\(parent.slug)\"") }
        var base = r
        base.slug = slug ?? parent.slug
        let origin = KeptSkill.Origin(source: .fork, locator: parent.origin.locator, commit: parent.origin.commit, hash: r.hash, parent: parent.id)
        let made = keep(base, origin: origin, onConflict: .rename, id: id, at: at).skill
        for role in asked {
            roles[role] = roles[role]!.map { $0 == parent.key ? made.key : $0 }
            pins[role]?[parent.key] = nil
        }
        return made
    }

    public func roles(using ref: String) -> [String] {
        guard let key = find(ref)?.key else { return [] }
        return roles.filter { $0.value.contains(key) }.map(\.key).sorted()
    }

    /// Gone from the shelf; never while a role has it.
    @discardableResult
    public mutating func remove(_ ref: String) throws -> KeptSkill {
        let i = try index(ref)
        let used = roles(using: skills[i].id)
        guard used.isEmpty else {
            throw Problem("Cannot delete skill \"\(skills[i].name)\" while it is still used by \(used.joined(separator: ", ")). Detach it from those roles first.")
        }
        return skills.remove(at: i)
    }

    // MARK: roles

    /// The key a reference stands for: a kept skill's, or a carried one's.
    public func resolve(_ ref: String) -> String? { find(ref)?.key ?? CatalogLookup.find(ref, CarriedSkills.skills)?.key }

    public mutating func assign(_ role: String, _ mode: String?, _ refs: [String]) throws -> SkillRoster.Change {
        let parts = role.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }) else { throw Problem("a role is <project>/<role>") }
        let asked = try refs.map(pinned)
        let change = try SkillRoster.apply(mode, asked.map(\.ref), to: roles[role] ?? [], resolve: resolve)
        roles[role] = change.skills.isEmpty ? nil : change.skills
        // What it was on it stays on; asked again with no version, it goes with the skill.
        var kept = (pins[role] ?? [:]).filter { change.skills.contains($0.key) }
        for one in asked { if let key = resolve(one.ref) { kept[key] = change.skills.contains(key) ? one.version : nil } }
        pins[role] = kept.isEmpty ? nil : kept
        return change
    }

    /// `kept/mine@2`: a version of a skill kept here, and one it had.
    private func pinned(_ raw: String) throws -> (ref: String, version: Int?) {
        guard let at = raw.lastIndex(of: "@"), let n = Int(raw[raw.index(after: at)...]) else { return (raw, nil) }
        let ref = String(raw[..<at])
        guard let skill = find(ref) else { throw Problem("\(ref) is not kept: only what is kept has versions") }
        guard skill.versions.contains(where: { $0.n == n }) else { throw Problem("\(skill.slug) has no version \(n)") }
        return (ref, n)
    }

    /// What a role has, each with the version it is on: the pinned one, or the last.
    public struct Given: Codable, Sendable, Equatable {
        public var key: String
        public var slug: String
        public var version: Int?
        public var hash: String
        public var pinned: Bool
    }

    public func given(_ role: String) -> [Given] {
        (roles[role] ?? []).compactMap { key in
            if let skill = find(key) {
                let pin = pins[role]?[skill.key]
                guard let version = skill.versions.last(where: { $0.n == pin }) ?? skill.versions.last else { return nil }
                return Given(key: skill.key, slug: skill.slug, version: version.n, hash: version.hash, pinned: pin != nil)
            }
            return CatalogLookup.find(key, CarriedSkills.skills).map { Given(key: $0.key, slug: $0.slug, version: nil, hash: $0.contentHash, pinned: false) }
        }
    }
}
