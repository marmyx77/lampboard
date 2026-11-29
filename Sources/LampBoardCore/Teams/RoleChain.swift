// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/agents.ts (`orgForCompany`, `getChainOfCommand`),
// services/agent-invokability.ts (`listInvalidOrgChainDescendantIds`) and
// packages/shared/src/agent-eligibility.ts (`getAgentOrgChainHealth`) at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI. Changed: over a team's roles. See
// Ported/PAPERCLIP.md.
import Foundation

/// Who a role answers to, up to the top, and the team as a tree (T-C13).
public enum RoleChain {

    public static let maxHops = 50

    // theirs: server/src/services/agents.ts#getChainOfCommand at dadbc495
    /// The role's managers, nearest first; it stops at a loop.
    public static func above(_ role: String, in roles: [TeamRole]) -> [TeamRole] {
        let bySlug = Dictionary(roles.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        var out: [TeamRole] = []
        var seen: Set<String> = [role]
        var current = bySlug[role]?.reportsTo
        while let slug = current, out.count < maxHops, seen.insert(slug).inserted, let boss = bySlug[slug] {
            out.append(boss)
            current = boss.reportsTo
        }
        return out
    }

    // MARK: the chain as it stands

    public enum Broken: String, Codable, Sendable { case missing, cycle, terminated }

    /// A chain with a role in it that is gone, over, or comes round again.
    public struct Health: Equatable, Sendable {
        public var broken: Broken?
        /// Who breaks it.
        public var at: String?
        /// The managers kept still, nearest first.
        public var paused: [String]
        /// What to do about it, in a person's words.
        public var repair: String?
        public var isHealthy: Bool { broken == nil }
    }

    // theirs: packages/shared/src/agent-eligibility.ts#AgentOrgChainHealth at dadbc495
    /// - Parameters:
    ///   - over: the roles whose end has begun.
    ///   - paused: the roles kept still.
    public static func health(of role: String, in roles: [TeamRole], over: Set<String>, paused: Set<String>) -> Health {
        let bySlug = Dictionary(roles.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<String> = [role]
        var health = Health(broken: nil, at: nil, paused: [], repair: nil)
        func broke(_ why: Broken, _ slug: String) {
            guard health.broken == nil else { return }
            health.broken = why
            health.at = slug
            let what = why == .missing ? "\(slug), which is not a role of the team" : why == .cycle ? "\(slug), which answers to it in turn"
                : "\(slug), which is no longer a role"
            health.repair = "\(role) answers to \(what). Change who \(role), or the manager in between, answers to; or end \(role)."
        }
        var current = bySlug[role]?.reportsTo
        while let slug = current {
            guard seen.insert(slug).inserted else { broke(.cycle, slug); break }
            if over.contains(slug) { broke(.terminated, slug) }
            guard let boss = bySlug[slug] else { broke(.missing, slug); break }
            if paused.contains(slug) { health.paused.append(slug) }
            current = boss.reportsTo
        }
        return health
    }

    // theirs: server/src/services/agent-invokability.ts#listInvalidOrgChainDescendantIds at dadbc495
    /// The roles below `role` that its end leaves with nobody to answer to.
    public static func orphans(of role: String, in roles: [TeamRole], over: Set<String>) -> [String] {
        roles.map(\.slug).filter { $0 != role && !over.contains($0) && above($0, in: roles).contains { $0.slug == role } }
            .filter { !health(of: $0, in: roles, over: over.union([role]), paused: []).isHealthy }
    }

    public struct Node: Codable, Equatable, Sendable {
        public var role: String
        public var name: String
        public var reports: [Node]
    }

    // theirs: server/src/services/agents.ts#orgForCompany at dadbc495
    /// The team as a tree: a role whose boss is gone, or that answers to itself
    /// through others, is at the top rather than nowhere.
    public static func tree(_ roles: [TeamRole]) -> [Node] {
        let known = Set(roles.map(\.slug))
        var placed = Set<String>()
        func node(_ role: TeamRole) -> Node {
            placed.insert(role.slug)
            let reports = roles.filter { $0.reportsTo == role.slug && !placed.contains($0.slug) }
            return Node(role: role.slug, name: role.name, reports: reports.compactMap { placed.contains($0.slug) ? nil : node($0) })
        }
        var out: [Node] = []
        for role in roles where role.reportsTo.map({ !known.contains($0) }) ?? true { out.append(node(role)) }
        for role in roles where !placed.contains(role.slug) { out.append(node(role)) }
        return out
    }
}
