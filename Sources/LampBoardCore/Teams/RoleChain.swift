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

    /// One of a team as it stands.
    public struct Member: Equatable, Sendable {
        public var slug: String
        public var name: String
        /// Nil when how it stands cannot be read.
        public var status: RoleLifecycle.Status?
        public var reportsTo: String?
        /// It only checks (D380).
        public var check: Bool
        public init(slug: String, name: String? = nil, status: RoleLifecycle.Status? = .idle, reportsTo: String? = nil, check: Bool = false) {
            self.slug = slug
            self.name = name ?? slug
            self.status = status
            self.reportsTo = reportsTo
            self.check = check
        }
    }

    /// A role of a chain, the role itself first.
    public struct Link: Codable, Equatable, Sendable {
        public var slug: String
        public var name: String
        /// A status of `RoleLifecycle.Status`, `unknown`, `missing` or `cycle`.
        public var status: String
        public var reportsTo: String?
        public var depth: Int
        public var isSelf: Bool { depth == 0 }
        public init(slug: String, name: String, status: String, reportsTo: String? = nil, depth: Int) {
            self.slug = slug
            self.name = name
            self.status = status
            self.reportsTo = reportsTo
            self.depth = depth
        }
    }

    /// A chain with a role in it that is gone, over, or comes round again.
    public struct Health: Equatable, Sendable {
        public var broken: Broken?
        /// Who breaks it.
        public var at: String?
        /// The managers kept still, nearest first.
        public var paused: [String]
        /// What to do about it, in a person's words.
        public var repair: String?
        /// The role, then its managers, the one that breaks it included.
        public var chain: [Link] = []
        /// Every one that breaks it, nearest first.
        public var invalid: [Link] = []
        /// Its escalations go to a manager that does not work; nothing is blocked.
        public var warning: String?
        public var isHealthy: Bool { broken == nil }
    }

    // theirs: packages/shared/src/agent-eligibility.ts#AgentOrgChainHealth at dadbc495
    /// - Parameters:
    ///   - over: the roles whose end has begun.
    ///   - paused: the roles kept still.
    public static func health(of role: String, in roles: [TeamRole], over: Set<String>, paused: Set<String>) -> Health {
        health(of: role, among: roles.map {
            Member(slug: $0.slug, name: $0.slug, status: over.contains($0.slug) ? .terminated : paused.contains($0.slug) ? .paused : .idle, reportsTo: $0.reportsTo)
        })
    }

    // theirs: packages/shared/src/agent-eligibility.ts#getAgentOrgChainHealth at dadbc495
    /// Its managers walked to the top: one that is over, one that is not there, and one
    /// met twice make it invalid; every one that is over is told, the walk goes on past it.
    public static func health(of role: String, among members: [Member]) -> Health {
        let bySlug = Dictionary(members.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        let own = bySlug[role] ?? Member(slug: role, status: nil)
        func link(_ m: Member, _ depth: Int) -> Link { Link(slug: m.slug, name: m.name, status: m.status?.rawValue ?? "unknown", reportsTo: m.reportsTo, depth: depth) }
        var health = Health(broken: nil, at: nil, paused: [], repair: nil, chain: [link(own, 0)])
        func broke(_ why: Broken, _ found: Link) {
            health.invalid.append(found)
            guard health.broken == nil else { return }
            health.broken = why
            health.at = found.slug
            let what = why == .missing ? "\(found.name), which is not a role of the team" : why == .cycle ? "\(found.name), which answers to it in turn"
                : "\(found.name), which is no longer a role"
            health.repair = "\(own.name) answers to \(what). Change who \(own.name), or the manager in between, answers to; or end \(own.name)."
        }
        var seen: Set<String> = [role]
        var current = own.reportsTo
        var pausedNames: [String] = []
        while let slug = current {
            let depth = health.chain.count
            guard seen.insert(slug).inserted else {
                let round = Link(slug: slug, name: bySlug[slug]?.name ?? slug, status: "cycle", reportsTo: bySlug[slug]?.reportsTo, depth: depth)
                health.chain.append(round)
                broke(.cycle, round)
                break
            }
            guard let boss = bySlug[slug] else {
                let gone = Link(slug: slug, name: slug, status: "missing", depth: depth)
                health.chain.append(gone)
                broke(.missing, gone)
                break
            }
            let found = link(boss, depth)
            health.chain.append(found)
            if boss.status == .terminated { broke(.terminated, found) }
            if boss.status == .paused { health.paused.append(slug); pausedNames.append(boss.name) }
            current = boss.reportsTo
        }
        // Only for one that can itself take work and run: the rest is moot until it can.
        if RoleEligibility.mayBeWoken(own.status), let manager = pausedNames.first {
            health.warning = "\(own.name) answers to \(manager), which is paused: what is passed up to it is never worked on. Resume \(manager), or change who \(own.name) answers to."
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
