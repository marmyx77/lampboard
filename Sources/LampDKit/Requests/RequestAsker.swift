import Foundation
import LampBoardCore

/// Who runs `item new`: its conversation and its role, read as `Caller` and `RunScope` read
/// them and never from what its own words say (A-I12).
public struct RequestAsker: Sendable, Equatable {
    /// The conversation it runs in; nil when none is known.
    public var session: String?
    public var scope: RunScope?
    /// The person's own hands, whose word is enough.
    public var isPerson: Bool

    public init(session: String? = nil, scope: RunScope? = nil, isPerson: Bool = false) {
        self.session = session
        self.scope = scope
        self.isPerson = isPerson
    }

    /// The verbs that sign what they write.
    public static let signing: Set<String> = ["new", "probe", "say", "note", "resolve", "withdraw", "product", "deliver", "resubmit", "require"]

    public static let sessionVariable = "CLAUDE_CODE_SESSION_ID"

    public static func current(environment: [String: String], scope: RunScope?) -> RequestAsker {
        let pid = ProcessInfo.processInfo.processIdentifier
        let names = Caller.ancestors(of: pid), above = RunScope.above(pid)
        return RequestAsker(session: session(environment: environment, names: names, above: above), scope: scope,
                            isPerson: scope == nil && Caller.current(environment: environment) == .person)
    }

    /// What the nearest agent's program gave its child: what is below that may say anything.
    /// With no such program above, what this process was given.
    static func session(environment: [String: String], names: [String], above: [[String: String]]) -> String? {
        var given = environment
        if let at = names.firstIndex(where: Caller.programs.contains), at > 0, at - 1 < above.count { given = above[at - 1] }
        return given[sessionVariable].flatMap { V1Validation.isSessionId($0) ? $0 : nil }
    }

    /// Whether an item is this caller's own: asked in its conversation, or by its role.
    public func owns(_ item: RegistroItem) -> Bool {
        if isPerson { return true }
        if let scope, let role = scope.role, item.owner.project == scope.project, item.owner.role == role { return true }
        return session.map { item.owner.chain.contains($0) } ?? false
    }

    /// Why an agent may not say it is somebody else, or nil: inside a run a conversation and a
    /// role are its own, and nowhere does an agent sign as the person.
    public func refusal(session named: String?, role: String?, author: String?) -> String? {
        if isPerson { return nil }
        if let author, author != "agent", Self.isPersons(author) || (scope != nil && author != scope?.role && author != session) {
            return "\(author) is not this agent: an item is signed with its own name"
        }
        guard let scope else { return nil }
        if let role, role != scope.role { return "this run is \(scope.role.map { "\($0)'s" } ?? "no role's"): \(role) is another" }
        if let named, named != session { return "\(named) is another conversation: a run asks in its own" }
        return nil
    }

    private static func isPersons(_ name: String) -> Bool {
        ["you", "person", "the person", "lampd item", "lampd", "its check", "mac", "phone", "iphone", "ipad"].contains(name.lowercased())
    }
}
