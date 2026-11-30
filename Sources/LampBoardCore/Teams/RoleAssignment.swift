// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/routes/issues.ts (`assertNoAgentDelegationCycle`,
// `normalizeIssueAssigneeAgentReference`) and services/authorization.ts (the scope of
// `tasks:assign_scope`) at dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: a
// team's roles and the Registro's items; in an org chart a role gives work below it or
// to its manager unless the person said otherwise. See Ported/PAPERCLIP.md.
import Foundation

/// Whether who asks may give a role this work (T-C02, T-C07, T-C08, T-C10).
public enum RoleAssignment {

    /// Who gives it.
    public enum Actor: Equatable, Sendable {
        case person
        /// A program of an agent's; `role` when it is known which, as `project/role`.
        case agent(role: String?)
        /// An agent's program of which nothing says whose it is: nothing of a role's is its own.
        case stranger
        public var role: String? { if case .agent(let role) = self { return role }; return nil }
        public var isAgent: Bool { self != .person }
    }

    // theirs: server/src/services/authorization.ts#scopeAllowsAssignment at dadbc495
    /// Whom a role may give work to.
    public enum Scope: Equatable, Sendable {
        /// Below it and its manager in an org chart; its whole team in a flat one.
        case team
        /// Anybody of its project.
        case project
        /// These alone.
        case roles([String])

        /// As it is kept and said: `team`, `project`, or the roles' names.
        public var text: String {
            switch self {
            case .team: return "team"
            case .project: return "project"
            case .roles(let slugs): return slugs.joined(separator: ",")
            }
        }
        public init?(_ text: String) {
            switch text {
            case "team": self = .team
            case "project": self = .project
            default:
                let slugs = text.components(separatedBy: ",")
                guard !slugs.isEmpty, slugs.allSatisfy({ TeamFormat.isSlug($0) && !$0.hasSuffix("\n") }) else { return nil }
                self = .roles(slugs)
            }
        }
    }

    /// An item above the one that is given: who wrote it, and whether it is open.
    public struct Ancestor: Equatable, Sendable {
        public var item: String
        public var author: String?
        public var open: Bool
        public init(item: String, author: String?, open: Bool) {
            self.item = item
            self.author = author
            self.open = open
        }
    }

    public struct Ask: Sendable {
        public var actor: Actor
        public var project: String
        public var role: String
        public var kind: RoleEligibility.Kind = .work
        public var members: [RoleChain.Member]
        public var mode: RegistroRouting.Mode
        public var ancestors: [Ancestor] = []
        public var scope: Scope = .team
        public init(actor: Actor, project: String, role: String, kind: RoleEligibility.Kind = .work, members: [RoleChain.Member],
                    mode: RegistroRouting.Mode, ancestors: [Ancestor] = [], scope: Scope = .team) {
            self.actor = actor
            self.project = project
            self.role = role
            self.kind = kind
            self.members = members
            self.mode = mode
            self.ancestors = ancestors
            self.scope = scope
        }
    }

    /// Why not, in words; nil when it may.
    public static func refusal(_ ask: Ask) -> String? {
        let eligibility = RoleEligibility.of(ask.role, among: ask.members)
        if let why = eligibility.assignmentRefusal(ask.kind) { return why }
        guard ask.actor.isAgent else { return nil }
        // It looks and says; what it looks at is the person's to hand it (D380).
        if ask.members.first(where: { $0.slug == ask.role })?.check == true {
            return "\(eligibility.name) only checks: an agent gives it no work. The person may ask it to look at something."
        }
        // theirs: server/src/routes/issues.ts#normalizeIssueAssigneeAgentReference at dadbc495
        // The person may leave work with a role that is paused: they see that it is.
        if ask.members.first(where: { $0.slug == ask.role })?.status == .paused {
            return "\(eligibility.name) is paused: what an agent gives it nobody works on. Give it to a role that works, keep it, or tell the person."
        }
        if let why = loop(ask) { return why }
        return out(ask)
    }

    // theirs: server/src/routes/issues.ts#assertNoAgentDelegationCycle at dadbc495
    /// Work handed back to who handed it down, while that is open.
    static func loop(_ ask: Ask) -> String? {
        let target = "\(ask.project)/\(ask.role)"
        guard ask.actor.role != target else { return nil }
        guard let above = ask.ancestors.first(where: { $0.open && $0.author == target }) else { return nil }
        return "\(above.item), above this one, was written by \(ask.role): do not give its work back to it. Do what is left in your own item, or tell the person."
    }

    static func out(_ ask: Ask) -> String? {
        guard let own = ask.actor.role else { return nil }
        let parts = own.components(separatedBy: "/")
        guard parts.count == 2 else { return nil }
        let role = parts[1]
        if own == "\(ask.project)/\(ask.role)" { return nil }
        let how = "Only the person changes it (lampd role may --project \(parts[0]) --role \(role) --assign project)."
        guard parts[0] == ask.project else { return "\(role) gives work in \(parts[0]) alone, not in \(ask.project)" }
        switch ask.scope {
        case .project: return nil
        case .roles(let slugs):
            return slugs.contains(ask.role) ? nil : "\(role) may give work to \(slugs.joined(separator: ", ")) alone. \(how)"
        case .team:
            guard ask.mode == .org else { return nil }
            let mine = ask.members.first { $0.slug == role }
            if mine?.reportsTo == ask.role { return nil }
            let above = RoleChain.health(of: ask.role, among: ask.members).chain.dropFirst().map(\.slug)
            return above.contains(role) ? nil : "\(role) gives work to the roles below it and to its manager, and \(ask.role) is neither. \(how)"
        }
    }

    // theirs: server/src/services/issues.ts#findOpenAncestorCreatedByAgent at dadbc495
    /// The items above one, itself the first: what it was joined to, and so on up.
    public static func ancestors(of item: String, in state: RegistroState) -> [Ancestor] {
        var out: [Ancestor] = []
        var seen: Set<String> = []
        var current: String? = item
        while let id = current, seen.insert(id).inserted, let entry = state[id] {
            let author = entry.item.owner.role.map { "\(entry.item.owner.project)/\($0)" }
            out.append(Ancestor(item: id, author: author, open: entry.isOpen || entry.isPending))
            current = entry.joinedTo
        }
        return out
    }
}
