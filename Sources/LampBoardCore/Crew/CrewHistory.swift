import Foundation

/// A role as it was at a moment: its settings, its instructions, its other files
/// (T-L23). What a change is told from, and what a restore goes back to.
public struct RoleSnapshot: Codable, Equatable, Sendable {
    public var name: String
    public var title: String?
    public var reportsTo: String?
    public var skills: [String]
    public var agent: String
    public var wake: String
    public var every: Int?
    public var runs: String
    public var permissions: String
    public var host: String
    public var tokens: Int?
    public var instructions: String
    /// The files beside its `AGENTS.md`, by their path in the role's folder.
    public var files: [String: String]

    public init(_ role: TeamRole, files: [String: String]) {
        name = role.name; title = role.title; reportsTo = role.reportsTo; skills = role.skills
        agent = role.settings.agent.rawValue; wake = role.settings.wake.rawValue; every = role.settings.every; runs = role.settings.runs.rawValue
        permissions = role.settings.permissions.rawValue; host = role.settings.host.rawValue; tokens = role.settings.tokens
        instructions = role.instructions
        self.files = files
    }

    /// Every role of a team's files.
    public static func all(_ files: [String: String], folder: String) -> [String: RoleSnapshot] {
        guard let team = TeamFormat.check(files: files, folder: folder).team else { return [:] }
        return Dictionary(team.roles.map { role in
            let root = "agents/\(role.slug)/"
            let own = files.filter { $0.key.hasPrefix(root) && $0.key != root + RoleBundle.entry }
            return (role.slug, RoleSnapshot(role, files: Dictionary(own.map { (String($0.key.dropFirst(root.count)), $0.value) }, uniquingKeysWith: { a, _ in a })))
        }, uniquingKeysWith: { a, _ in a })
    }

    /// The fields a person reads, in order; the files are told by their lines.
    var fields: [(String, String)] {
        [("name", name), ("title", title ?? ""), ("reports to", reportsTo ?? "nobody"), ("agent", agent), ("wake", wake == "timer" ? "every \(every ?? 0) min" : "by task"),
         ("runs", runs), ("permissions", permissions), ("machine", host), ("cap", TeamChange.tokens(tokens)), ("skills", skills.joined(separator: ", "))]
    }

    /// Put onto a team: everything but the cap, which is the person's and is never restored.
    public func restored(onto draft: TeamDraft, slug: String) -> TeamDraft? {
        guard let at = draft.roles.firstIndex(where: { $0.slug == slug }) else { return nil }
        var out = draft
        out.roles[at].name = name
        out.roles[at].title = title
        out.roles[at].reportsTo = reportsTo
        out.roles[at].skills = skills
        out.roles[at].instructions = instructions
        out.roles[at].settings.agent = RoleSettings.Agent(rawValue: agent) ?? draft.roles[at].settings.agent
        out.roles[at].settings.wake = RoleSettings.Wake(rawValue: wake) ?? draft.roles[at].settings.wake
        out.roles[at].settings.every = every
        out.roles[at].settings.runs = RoleSettings.Runs(rawValue: runs) ?? draft.roles[at].settings.runs
        out.roles[at].settings.permissions = RoleSettings.Permissions(rawValue: permissions) ?? draft.roles[at].settings.permissions
        out.roles[at].settings.host = RoleSettings.Host(rawValue: host) ?? draft.roles[at].settings.host
        return out
    }
}

/// One change of a role, as it is kept.
public struct CrewRevision: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var at: Date
    /// `you`, `agent` (this engine's verb, run by one), or `outside`: written by something else than its verbs.
    public var by: String
    public var after: RoleSnapshot
    /// Nil for the first one kept.
    public var before: RoleSnapshot?
    /// A change from outside the person said to keep.
    public var kept: Bool?

    public static let you = "you"
    public static let outside = "outside"
    public static let agent = "agent"

    public init(id: String, at: Date, by: String, after: RoleSnapshot, before: RoleSnapshot?, kept: Bool? = nil) {
        self.id = id; self.at = at; self.by = by; self.after = after; self.before = before; self.kept = kept
    }

    /// «wake: by task to every 60 min», «AGENTS.md changed».
    public var title: String {
        guard let before else { return by == Self.you ? "Added to the team" : "As it was found" }
        var parts = zip(before.fields, after.fields).filter { $0.0.1 != $0.1.1 }.map { "\($0.0.0): \($0.0.1.isEmpty ? "none" : $0.0.1) to \($0.1.1.isEmpty ? "none" : $0.1.1)" }
        if before.instructions != after.instructions { parts.append("\(RoleBundle.entry) changed") }
        for path in Set(before.files.keys).union(after.files.keys).sorted() where before.files[path] != after.files[path] {
            parts.append(after.files[path] == nil ? "\(path) removed" : before.files[path] == nil ? "\(path) added" : "\(path) changed")
        }
        return parts.isEmpty ? "Nothing changed" : parts.joined(separator: ", ").capitalizedFirst
    }

    public func who(clock: CrewWords.Clock, now: Date) -> String { (by == Self.you ? "you" : by == Self.agent ? "an agent" : "outside LampBoard") + ", " + clock.day(at, now: now) }

    public static let diffLines = 60

    /// Its lines, marked: `- ` what was, `+ ` what is.
    public var lines: [String] {
        guard let before else { return ["+ \(after.name): reports to \(after.reportsTo ?? "nobody")"] }
        var out: [String] = []
        for (a, b) in zip(before.fields, after.fields) where a.1 != b.1 { out += ["- \(a.0): \(a.1)", "+ \(b.0): \(b.1)"] }
        out += Self.diff(before.instructions, after.instructions)
        for path in Set(before.files.keys).union(after.files.keys).sorted() where before.files[path] != after.files[path] {
            out += Self.diff(before.files[path] ?? "", after.files[path] ?? "")
        }
        guard out.count > Self.diffLines else { return out }
        return Array(out.prefix(Self.diffLines)) + ["  \(out.count - Self.diffLines) more lines"]
    }

    /// The lines that went and came, in their order.
    static func diff(_ a: String, _ b: String) -> [String] {
        let x = a.components(separatedBy: "\n"), y = b.components(separatedBy: "\n")
        var out: [(Int, Int, String)] = []
        for change in y.difference(from: x) {
            switch change {
            case .remove(let at, let line, _): out.append((at, 0, "- " + line))
            case .insert(let at, let line, _): out.append((at, 1, "+ " + line))
            }
        }
        return out.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }
}

/// A role's changes, the newest first.
public struct CrewHistory: Codable, Equatable, Sendable {
    public var revisions: [CrewRevision]
    public init(_ revisions: [CrewRevision]) { self.revisions = revisions }

    /// The last change is somebody else's, and the person has not said what of it.
    public var unread: CrewRevision? {
        revisions.first.flatMap { $0.by != CrewRevision.you && $0.before != nil && $0.kept != true ? $0 : nil }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
