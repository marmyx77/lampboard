import Foundation

/// What the person does to a whole team from the Mac (the project page): stop
/// it, resume it, or wake one of its roles now. It travels on the Mac link as
/// `MacToNode.team`; `lampd` applies it as `lampd stop|resume --project p` and
/// `lampd team wake --project p --role r` would.
public struct TeamAction: Codable, Equatable, Sendable {
    public enum Verb: String, Codable, Sendable { case stop, resume, wake }
    public var verb: Verb
    /// The Registro's project: the folder's name.
    public var project: String
    /// The role a wake is for; nil for the director.
    public var role: String?

    public init(verb: Verb, project: String, role: String? = nil) {
        self.verb = verb
        self.project = project
        self.role = role
    }

    /// Why it cannot be taken, or nil: a project and a role are names, never paths.
    public var problem: String? {
        if !Self.isName(project) { return "a team action names its project by its folder's name" }
        if let role, !Self.isName(role) { return "a team action names its role by its slug" }
        if verb != .wake, role != nil { return "only a wake names a role" }
        return nil
    }

    public static func isName(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 128 && s != "." && s != ".." && !s.contains("/") && !s.hasPrefix("-")
            && !s.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}
