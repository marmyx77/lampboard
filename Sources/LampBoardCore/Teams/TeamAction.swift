import Foundation

/// What the person does to a team from the Mac (the project page): stop
/// it, resume it, wake one of its roles now, or pause, resume, retry or end one. It travels on the Mac link as
/// `MacToNode.team`; `lampd` applies it as `lampd stop|resume --project p` and
/// `lampd team wake --project p --role r` would.
public struct TeamAction: Codable, Equatable, Sendable {
    public enum Verb: String, Codable, Sendable {
        case stop, resume, wake
        /// One role's life: an older `lampd` refuses the line.
        case rolePause = "role_pause", roleResume = "role_resume", roleRetry = "role_retry", roleEnd = "role_end"
        /// Every role of the team the person paused, at once: a team added paused. An older `lampd` refuses the line.
        case rolesResume = "roles_resume"
        /// The project removed from the person's projects: its team stopped and forgotten, its open items closed, its
        /// folder kept. An older `lampd` refuses the line.
        case forget
        var isOfARole: Bool { [.rolePause, .roleResume, .roleRetry, .roleEnd].contains(self) }
    }
    public var verb: Verb
    /// The Registro's project: the folder's name.
    public var project: String
    /// The role a wake is for; nil for the director.
    public var role: String?
    /// The project's folder on its machine, with `forget` only: a project with no team is known there by no folder,
    /// and what still runs in it would stay (item 93 of the 3.0.98 retest). Its last component is the project's name.
    public var folder: String?

    public init(verb: Verb, project: String, role: String? = nil, folder: String? = nil) {
        self.verb = verb
        self.project = project
        self.role = role
        self.folder = folder
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case verb, project, role, folder }
    private struct AnyKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// A field this does not know may narrow what is asked (one role, one hour):
    /// without knowing it, nothing is done.
    public init(from decoder: Decoder) throws {
        let known = Set(CodingKeys.allCases.map(\.rawValue))
        if let odd = try decoder.container(keyedBy: AnyKey.self).allKeys.first(where: { !known.contains($0.stringValue) }) {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "a team action does not know \(odd.stringValue)"))
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(verb: try c.decode(Verb.self, forKey: .verb), project: try c.decode(String.self, forKey: .project),
                  role: try c.decodeIfPresent(String.self, forKey: .role), folder: try c.decodeIfPresent(String.self, forKey: .folder))
    }

    /// Why it cannot be taken, or nil: a project and a role are names, never paths.
    public var problem: String? {
        if !Self.isName(project) { return "a team action names its project by its folder's name" }
        if let role, !Self.isName(role) { return "a team action names its role by its slug" }
        if verb != .wake, !verb.isOfARole, role != nil { return verb == .rolesResume ? "resuming every role names none" : "only a wake names a role" }
        if verb.isOfARole, role == nil { return "a role's action names its role" }
        if let folder {
            if verb != .forget { return "only a removal names a folder" }
            let parts = folder.split(separator: "/", omittingEmptySubsequences: false)
            if !folder.hasPrefix("/") || parts.contains(where: { $0 == "." || $0 == ".." })
                || folder.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) { return "a removal names an absolute folder" }
            if (folder as NSString).lastPathComponent != project { return "a removal's folder is the project's own, named as it" }
        }
        return nil
    }

    public static func isName(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 128 && s != "." && s != ".." && !s.contains("/") && !s.hasPrefix("-")
            && !s.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}
