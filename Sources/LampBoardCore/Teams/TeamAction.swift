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

    private enum CodingKeys: String, CodingKey, CaseIterable { case verb, project, role }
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
                  role: try c.decodeIfPresent(String.self, forKey: .role))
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
