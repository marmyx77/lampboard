import Foundation

/// Which projects have a team in Org chart mode, and who directs it:
/// `teams.json`, `{"<project>": {"mode": "org", "director": "director"}}`.
public struct TeamsConfig: Codable, Equatable, Sendable {
    public struct Team: Codable, Equatable, Sendable {
        public internal(set) var mode: RegistroRouting.Mode
        public internal(set) var director: String?
        /// The director's conversation, to tell whether it answers (Q8).
        public var directorSession: String?
        public internal(set) var account: String?
        /// The team's folder, absolute (`lampd team apply` writes it); the
        /// folder the director works in, for the executor (§13 step 8).
        public internal(set) var folder: String?
        /// The roles it had when last applied: who leaves at the next change.
        public internal(set) var roles: [String]?
        /// The adapter that runs the director, and its settings (the executor).
        public internal(set) var adapter: TaskAdapter?
        /// The `command` adapter's executable.
        public internal(set) var command: String?
        public internal(set) var configDir: String?
        public internal(set) var maxTurns: Int?
        /// A wake's token budget, below the executor's caps.
        public internal(set) var tokens: Int?
        /// Seconds a wake may take, 0 for no end; nil is the executor's hour.
        public internal(set) var timeoutSeconds: Int?
        /// Seconds a wake may stand still, 0 for ever; nil is half an hour.
        public internal(set) var inactivitySeconds: Int?
        /// The model its runs are started with, and how hard it thinks.
        public internal(set) var model: String?
        public internal(set) var effort: String?
        /// What its agent takes and no other does (`AgentDescriptor.settings`).
        public internal(set) var settings: [String: Engine.JSON]?
        /// A program of the person's, told of every role that becomes ready by their yes (T-H14).
        public internal(set) var onHired: String?
        /// The person's primary agent here: whom the first conversation and the chat are
        /// with (T-O12). The first role made wins once; the person's choice wins; a role that
        /// leaves or is ended is cleared, and a paused one stays.
        public internal(set) var primary: String?
        /// Whether it was ever crowned: once it was, nothing crowns another by itself.
        public internal(set) var primaryInitialized: Bool?

        /// Whom to talk to: the primary, else the director, else the first role.
        public var primaryRole: String? { primary ?? director ?? roles?.first }
        /// The same on the folder of its account, as the machine found it.
        public func on(configDir: String?) -> Team {
            var team = self
            team.configDir = configDir
            return team
        }

        public init(mode: RegistroRouting.Mode, director: String?, directorSession: String? = nil, account: String? = nil,
                    folder: String? = nil, roles: [String]? = nil, adapter: TaskAdapter? = nil, command: String? = nil,
                    configDir: String? = nil, maxTurns: Int? = nil, tokens: Int? = nil, timeoutSeconds: Int? = nil, inactivitySeconds: Int? = nil, model: String? = nil, effort: String? = nil,
                    settings: [String: Engine.JSON]? = nil) {
            self.mode = mode
            self.director = director
            self.directorSession = directorSession
            self.account = account
            self.folder = folder
            self.roles = roles
            self.adapter = adapter
            self.command = command
            self.configDir = configDir
            self.maxTurns = maxTurns
            self.tokens = tokens
            self.timeoutSeconds = timeoutSeconds
            self.inactivitySeconds = inactivitySeconds
            self.model = model
            self.effort = effort
            self.settings = settings
        }
    }
    public var projects: [String: Team]
    public init(projects: [String: Team] = [:]) { self.projects = projects }

    public static func load(_ path: String) -> TeamsConfig {
        guard let data = FileManager.default.contents(atPath: path),
              let projects = try? JSONDecoder().decode([String: Team].self, from: data) else { return .init() }
        return .init(projects: projects)
    }
}

extension TeamsConfig {
    // theirs: server/src/services/primary-agent.ts#initializePrimaryAgent at dadbc495
    // theirs: server/src/services/primary-agent.ts#clearPrimaryAgent at dadbc495
    /// The primary after a change of the team (T-O12): one that is no role any more is
    /// cleared and stays initialized; the first role made crowns itself once, the
    /// director first when it is among those made.
    public static func crowned(_ entry: Team, joining: [String]) -> Team {
        var out = entry
        let roles = (out.roles ?? []) + [out.director].compactMap { $0 }
        if let primary = out.primary, !roles.contains(primary) { out.primary = nil }
        if out.primaryInitialized != true, let first = out.director.flatMap({ joining.contains($0) ? $0 : nil }) ?? joining.first {
            out.primary = first
            out.primaryInitialized = true
        }
        return out
    }

    /// The person's own choice: a role of the team, and it is the primary from now on.
    public static func choosing(_ entry: Team, primary role: String) -> Team? {
        guard ((entry.roles ?? []) + [entry.director].compactMap { $0 }).contains(role) else { return nil }
        var out = entry
        out.primary = role
        out.primaryInitialized = true
        return out
    }

    /// An ended role is nobody's primary; the initialization stays, so nothing crowns another.
    public static func ending(_ entry: Team, role: String) -> Team {
        var out = entry
        if out.primary == role { out.primary = nil }
        return out
    }

    /// The file's bytes: one entry a project, keys sorted.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(projects)
    }

    /// The entry a checked team makes, keeping the director's conversation
    /// while the director stays the same.
    public static func entry(_ team: TeamPackage, folder: String, previous: Team?) -> Team {
        // The executor's settings stay as the person set them.
        var entry = Team(mode: team.mode, director: team.director, directorSession: previous?.directorSession,
                         account: team.account, folder: folder, roles: team.roles.map(\.slug), adapter: previous?.adapter,
                         command: previous?.command, configDir: previous?.configDir, maxTurns: previous?.maxTurns,
                         tokens: previous?.tokens, timeoutSeconds: previous?.timeoutSeconds, inactivitySeconds: previous?.inactivitySeconds, model: previous?.model, effort: previous?.effort,
                         settings: previous?.settings)
        entry.onHired = previous?.onHired
        (entry.primary, entry.primaryInitialized) = (previous?.primary, previous?.primaryInitialized)
        if previous?.director != team.director { entry.directorSession = nil }
        return crowned(entry, joining: (entry.roles ?? []).filter { !(previous?.roles ?? []).contains($0) })
    }

    /// What a change of a team's files registers of it, and nothing else of them (D270).
    public static func registered(_ team: TeamPackage, previous: Team?, joining: Set<String>, leaving: Set<String>, shape: Bool) -> Team {
        var entry = previous ?? Team(mode: team.mode, director: team.director, account: team.account)
        let known = entry.roles ?? []
        let there = team.roles.map(\.slug)
        // In the team's order; one whose folder is gone stays until it is asked to leave.
        entry.roles = there.filter { known.contains($0) || joining.contains($0) } + known.filter { !there.contains($0) && !leaving.contains($0) }
        guard shape else { return entry }
        // A manager that is no role is nobody's word.
        let manager = team.director.flatMap { entry.roles?.contains($0) == true ? $0 : nil }
        if entry.director != manager || entry.mode != team.mode { entry.directorSession = nil }
        (entry.mode, entry.account) = (team.mode, team.account)
        if team.mode == .flat || manager != nil { entry.director = manager }
        // A director that left is nobody's: cleared, as its primary is (T-O12).
        if let director = entry.director, let roles = entry.roles, !roles.isEmpty, !roles.contains(director) { entry.director = nil; entry.directorSession = nil }
        return crowned(entry, joining: (entry.roles ?? []).filter { joining.contains($0) })
    }
}
