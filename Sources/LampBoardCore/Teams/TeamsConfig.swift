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
        /// The team's folder, absolute (`lampd team apply` writes it).
        public var folder: String?
        /// The roles it had when last applied: who leaves at the next change.
        public var roles: [String]?
        public init(mode: RegistroRouting.Mode, director: String?, directorSession: String? = nil, account: String? = nil,
                    folder: String? = nil, roles: [String]? = nil) {
            self.mode = mode
            self.director = director
            self.directorSession = directorSession
            self.account = account
            self.folder = folder
            self.roles = roles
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
        var entry = Team(mode: team.mode, director: team.director, directorSession: previous?.directorSession,
                         account: team.account, folder: folder, roles: team.roles.map(\.slug))
        if previous?.director != team.director { entry.directorSession = nil }
        return entry
    }
}
