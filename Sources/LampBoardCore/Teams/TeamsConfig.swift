import Foundation

/// Which projects have a team in Org chart mode, and who directs it:
/// `teams.json`, `{"<project>": {"mode": "org", "director": "director"}}`.
public struct TeamsConfig: Codable, Equatable, Sendable {
    public struct Team: Codable, Equatable, Sendable {
        public var mode: RegistroRouting.Mode
        public var director: String?
        /// The director's conversation, to tell whether it answers (Q8).
        public var directorSession: String?
        public var account: String?
        /// The team's folder, absolute (`lampd team apply` writes it); the
        /// folder the director works in, for the executor (§13 step 8).
        public var folder: String?
        /// The roles it had when last applied: who leaves at the next change.
        public var roles: [String]?
        /// The adapter that runs the director, and its settings (the executor).
        public var adapter: TaskAdapter?
        /// The `command` adapter's executable.
        public var command: String?
        public var configDir: String?
        public var maxTurns: Int?
        /// A wake's token budget, below the executor's caps.
        public var tokens: Int?
        /// Seconds a wake may take, 0 for no end; nil is the executor's hour.
        public var timeoutSeconds: Int?
        /// Seconds a wake may stand still, 0 for ever; nil is half an hour.
        public var inactivitySeconds: Int?
        /// The model its runs are started with, and how hard it thinks.
        public var model: String?
        public var effort: String?
        /// What its agent takes and no other does (`AgentDescriptor.settings`).
        public var settings: [String: Engine.JSON]?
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
        if previous?.director != team.director { entry.directorSession = nil }
        return entry
    }
}
