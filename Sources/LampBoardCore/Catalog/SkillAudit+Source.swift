// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/company-skills.ts, `assertImportedSkillSourceAllowed`,
// `assertImportedSkillKeyAllowed` and `readCanonicalSkillKey`, at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: every source a header names is judged, in whatever shape it is said; one nobody here
// knows is a repository's; a reserved key is the carried skill's bytes or nobody's.
// See Ported/PAPERCLIP.md.
import Foundation

extension SkillAudit {

    public struct Said: Sendable, Equatable {
        public var type: SkillNeed.Source
        public var commit: String?
    }

    /// Where a package's header says it came from, each time it says it.
    public static func sources(of files: [String: Data]) -> [Said] {
        let fields = header(files)
        var out: [Said] = []
        for table in [fields, fields["metadata"]?.map ?? [:]] {
            if let kind = table["sourceKind"], !kind.isNull { out.append(one(kind.text, table)) }
            for key in ["sources", "source"] {
                switch table[key] {
                case nil: continue
                case .list(let entries)?: out += entries.map { one($0.map?["kind"]?.text ?? $0.map?["type"]?.text, $0.map ?? [:]) }
                case .map(let entry)?: out.append(one(entry["kind"]?.text ?? entry["type"]?.text, entry))
                case let value?: if !value.isNull { out.append(one(value.text, table)) }
                }
            }
        }
        return out
    }

    /// Its own folder and the program's are no sources from outside; what is not known is a repository.
    private static func one(_ kind: String?, _ table: [String: Frontmatter.Value]) -> Said {
        let commit = table["commit"]?.text ?? table["ref"]?.text
        switch (kind ?? "").lowercased().replacingOccurrences(of: "_", with: "-", options: .literal) {
        case "skills-sh": return Said(type: .skillsSh, commit: commit)
        case "url": return Said(type: .url, commit: nil)
        case "local", "local-path": return Said(type: .localPath, commit: nil)
        default: return Said(type: .github, commit: commit)
        }
    }

    private static func header(_ files: [String: Data]) -> [String: Frontmatter.Value] {
        Frontmatter.parse(String(decoding: files["SKILL.md"] ?? Data(), as: UTF8.self)).fields
    }

    /// Every key a header gives itself.
    static func keys(of files: [String: Data]) -> [String] {
        let fields = header(files), meta = fields["metadata"]?.map ?? [:]
        return [fields["key"], fields["skillKey"], meta["key"], meta["skillKey"], meta["canonicalKey"]].compactMap { $0?.text }
    }

    /// The key of the carried skill those bytes are, when they are one's.
    static func carried(_ files: [String: Data]) -> String? {
        let hash = CatalogInventory.hash(CatalogInventory.make(files, entry: "SKILL.md", prefix: "skill").files)
        return CarriedSkills.skills.first { $0.contentHash == hash }?.key
    }

    /// Why a package is refused, from its own files: what `lampd skill audit`
    /// says, and what keeps it out.
    /// - Parameter given: where it was taken from; `.local` for one made here.
    public static func refusal(slug: String, files: [String: Data], source given: SkillNeed.Source? = nil, commit: String? = nil) -> String? {
        let inventory = CatalogInventory.make(files, entry: "SKILL.md", prefix: slug, kind: CatalogInventory.skillKind).files
        let trust = CatalogInventory.trust(inventory)
        if given != .local, let key = keys(of: files).first(where: isReserved), carried(files) != key {
            return "Reserved skill key \"\(key)\" cannot be imported from unbundled sources."
        }
        if given == .local { return nil }
        var all = sources(of: files)
        if let given { all.insert(Said(type: given, commit: commit ?? all.first?.commit), at: 0) }
        return all.lazy.compactMap { refusal(slug: slug, source: $0.type, trust: trust, commit: $0.commit) }.first
    }

    static func isReserved(_ key: String) -> Bool { key.lowercased().hasPrefix("lampboard/") }

    /// Why a skill from outside is refused before anything is kept.
    public static func refusal(slug: String, source: SkillNeed.Source, trust: CatalogTrust, commit: String?, key: String? = nil) -> String? {
        if let key, isReserved(key), source != .catalog {
            return "Reserved skill key \"\(key)\" cannot be imported from unbundled sources."
        }
        guard [.github, .skillsSh, .url, .agentPackage].contains(source) else { return nil }
        if trust == .scripts { return "External skill source \"\(slug)\" contains executable scripts and cannot be imported." }
        if source != .url, !SkillNeed.isCommit(commit) { return "External skill source \"\(slug)\" must resolve to a pinned Git commit before import." }
        return nil
    }

    // MARK: a team's own skills

    /// What the audit stops in a team's own skills, beside what `TeamFormat` says
    /// of their headers.
    public static func team(_ bytes: [String: Data]) -> [TeamProblem] {
        var skills: [String: [String: Data]] = [:]
        var out: [TeamProblem] = []
        for (path, data) in bytes {
            let parts = PlainPath.parts(path)
            guard parts.first == "skills" else { continue }
            guard parts.count > 2 else {
                out.append(TeamProblem(path, "a skill lives at skills/<skill>/SKILL.md, not here"))
                continue
            }
            skills[parts[1], default: [:]][parts[2...].joined(separator: "/")] = data
        }
        let saidAlready: Set<String> = ["grants_itself", "unknown_key", "unreadable_header", "invalid_frontmatter"]
        for slug in skills.keys.sorted() {
            let files = skills[slug]!
            for f in run(files).findings where f.severity == .error && !saidAlready.contains(f.code) {
                out.append(TeamProblem("skills/\(slug)/\(f.path ?? "SKILL.md")", "\(f.message) (\(f.code))"))
            }
            if let why = refusal(slug: slug, files: files) { out.append(TeamProblem("skills/\(slug)", why)) }
        }
        return out.sorted { ($0.file, $0.message) < ($1.file, $1.message) }
    }
}
