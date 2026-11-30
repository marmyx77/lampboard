// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/lib/agent-records.ts (`CONFIG_REVISION_FIELDS`, `diffConfigSnapshot`,
// `configPatchFromSnapshot`) and ui/src/pages/agent-detail/AgentHistoryDialog.tsx
// (`revisionSummary`) at dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: a
// team's files are its configuration, so a revision is of files; the fields a person
// reads are a role's. See Ported/PAPERCLIP.md.
import Foundation

/// What changed of a team between two sets of its files (T-L23): the roles, and the
/// fields of each, in a person's words.
public enum TeamRevision {

    /// The field of a role a revision tells apart.
    public enum Field: String, Codable, Sendable, CaseIterable {
        case name, title, reportsTo, skills, instructions, agent, wake, every, runs, permissions, tokens, host, check

        var words: String {
            switch self {
            case .reportsTo: return "who it answers to"
            case .wake: return "when it wakes"
            case .every: return "how often"
            case .runs: return "how it runs"
            case .tokens: return "cap"
            case .host: return "machine"
            case .check: return "whether it only checks"
            default: return rawValue
            }
        }

        /// A change of it changes what a run of the role is: one being prepared or tried is
        /// prepared again (T-L21).
        public var changesExecution: Bool { [.agent, .runs, .permissions, .host, .check].contains(self) }
    }

    // theirs: server/src/lib/agent-records.ts#diffConfigSnapshot at dadbc495
    public static func fields(from old: TeamRole, to new: TeamRole) -> [Field] {
        Field.allCases.filter { field in
            switch field {
            case .name: return old.name != new.name
            case .title: return old.title != new.title
            case .reportsTo: return old.reportsTo != new.reportsTo
            case .skills: return old.skills != new.skills
            case .instructions: return old.instructions != new.instructions
            case .agent: return old.settings.agent != new.settings.agent
            case .wake: return old.settings.wake != new.settings.wake
            case .every: return old.settings.every != new.settings.every
            case .runs: return old.settings.runs != new.settings.runs
            case .permissions: return old.settings.permissions != new.settings.permissions
            case .tokens: return old.settings.tokens != new.settings.tokens
            case .host: return old.settings.host != new.settings.host
            case .check: return old.settings.check != new.settings.check
            }
        }
    }

    public struct Change: Codable, Equatable, Sendable {
        /// Nil for the team itself: its name, its shape, its account, its budget.
        public var role: String?
        /// `joined`, `left`, or the fields that changed.
        public var fields: [String]
        public init(role: String?, fields: [String]) {
            self.role = role
            self.fields = fields
        }
    }

    /// What changed between two readings of the team; the files alone when one of them is
    /// not a team.
    public static func changes(from old: TeamPackage?, to new: TeamPackage?) -> [Change] {
        guard let old, let new else { return [] }
        var out: [Change] = []
        var team: [String] = []
        if old.name != new.name { team.append("name") }
        if old.description != new.description { team.append("description") }
        if old.summary != new.summary { team.append("summary") }
        if old.mode != new.mode { team.append("shape") }
        if old.manager != new.manager || old.director != new.director { team.append("manager") }
        if old.account != new.account { team.append("account") }
        if old.budget != new.budget { team.append("budget") }
        if !team.isEmpty { out.append(Change(role: nil, fields: team)) }
        for role in new.roles.sorted(by: { $0.slug < $1.slug }) {
            guard let before = old.role(role.slug) else { out.append(Change(role: role.slug, fields: ["joined"])); continue }
            let changed = fields(from: before, to: role)
            if !changed.isEmpty { out.append(Change(role: role.slug, fields: changed.map(\.rawValue))) }
        }
        for role in old.roles.sorted(by: { $0.slug < $1.slug }) where new.role(role.slug) == nil { out.append(Change(role: role.slug, fields: ["left"])) }
        return out
    }

    /// The roles whose runs would be others after it.
    public static func executionChanged(from old: TeamPackage, to new: TeamPackage) -> Set<String> {
        let account = old.account != new.account
        return Set(new.roles.filter { role in
            guard let before = old.role(role.slug) else { return false }
            return account || fields(from: before, to: role).contains(where: \.changesExecution)
        }.map(\.slug))
    }

    // theirs: ui/src/pages/agent-detail/AgentHistoryDialog.tsx#revisionSummary at dadbc495
    /// A revision in a line.
    public static func summary(changes: [Change], files: [String], restored: Bool) -> String {
        if restored { return "Restored an earlier version" }
        var parts: [String] = []
        for change in changes {
            if change.fields == ["joined"] { parts.append("\(change.role ?? "a role") joined"); continue }
            if change.fields == ["left"] { parts.append("\(change.role ?? "a role") left"); continue }
            let what = list(change.fields.map { Field(rawValue: $0)?.words ?? $0 })
            parts.append(change.role.map { "\($0): \(what)" } ?? "the team's \(what)")
        }
        if !parts.isEmpty { return "Changed " + parts.joined(separator: "; ") }
        return files.isEmpty ? "Saved with no tracked changes" : "Changed " + list(files)
    }

    static func list(_ words: [String]) -> String {
        words.count < 2 ? words.joined() : words.dropLast().joined(separator: ", ") + " and " + words[words.count - 1]
    }

    /// Two texts as what is only in one and only in the other, a line each, the common
    /// beginning and end left out.
    public static func diff(_ old: String, _ new: String) -> (removed: [String], added: [String]) {
        if old == new { return ([], []) }
        var a = old.components(separatedBy: "\n")[...], b = new.components(separatedBy: "\n")[...]
        while let x = a.first, let y = b.first, x == y { a.removeFirst(); b.removeFirst() }
        while let x = a.last, let y = b.last, x == y { a.removeLast(); b.removeLast() }
        return (Array(a), Array(b))
    }
}
