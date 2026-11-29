// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/recovery/issue-graph-liveness.ts at dadbc495 (and
// recovery/origins.ts `buildIssueGraphLivenessIncidentKey`). MIT, Copyright (c) 2025
// Paperclip AI. Changed: a project's pieces of work and its roles; one project is given at a
// time, so nothing of another can be among them; conversations are not work. See
// Ported/PAPERCLIP.md.
import Foundation

/// From a blocked piece of work to the first leaf with no path (E-R13), and who could look at
/// it (E-R14). Pure. What blocks what is kept by the checkout (E-Q15).
public enum WorkGraph {

    public enum State: String, Sendable, CaseIterable {
        case unassigned = "blocked_by_unassigned_issue"
        case backlog = "blocked_by_assigned_backlog_issue"
        case uninvokable = "blocked_by_uninvokable_assignee"
        case cancelled = "blocked_by_cancelled_issue"
        case participant = "invalid_review_participant"
        case review = "in_review_without_action_path"
    }

    public enum Principal: Equatable, Sendable { case role(String), person, unknown }

    public struct Node: Equatable, Sendable {
        public var id: String
        public var title: String
        public var status: WorkState
        public var role: String?
        /// It is the person's.
        public var person = false
        public var creator: String?
        /// Its review is waited for, and by whom; nil when no review is pending.
        public var reviewer: Principal?
        public var monitorAt: Date?
        public var running = 0, wakes = 0, questions = 0, approvals = 0, outside = 0, recoveries = 0
        public init(_ id: String, _ status: WorkState, role: String? = nil, title: String? = nil) { self.id = id; self.status = status; self.role = role; self.title = title ?? id }
    }

    public struct Role: Equatable, Sendable {
        public enum Standing: String, Sendable { case ready, paused, terminated, pending }
        public var id: String
        public var standing: Standing
        public var reportsTo: String?
        public init(_ id: String, _ standing: Standing = .ready, reportsTo: String? = nil) { self.id = id; self.standing = standing; self.reportsTo = reportsTo }
    }

    public struct Edge: Equatable, Sendable {
        public var blocker: String, blocked: String
        public init(_ blocker: String, blocks blocked: String) { self.blocker = blocker; self.blocked = blocked }
    }

    public struct Candidate: Equatable, Sendable {
        public enum Why: String, Sendable { case stalled = "stalled_blocker_assignee", assigneeChain = "assignee_reporting_chain", creatorChain = "creator_reporting_chain",
                                            root = "root_agent", fallback = "ordered_invokable_fallback" }
        public var role: String
        public var why: Why
        public init(_ role: String, _ why: Why) { self.role = role; self.why = why }
    }

    public struct Finding: Equatable, Sendable {
        public var item: String
        public var state: State
        public var leaf: String
        public var path: [String]
        public var reason: String
        public var candidates: [Candidate]
        /// The same trouble has the same key, however often it is found.
        public var key: String
    }

    // MARK: roles

    struct Roles {
        let byId: [String: Role]
        init(_ roles: [Role]) { byId = Dictionary(roles.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last }) }

        /// Somebody above it is gone, or over: nobody to answer to.
        func brokenChain(_ id: String) -> Bool {
            var seen: Set<String> = [id], at = byId[id]?.reportsTo
            while let up = at {
                guard seen.insert(up).inserted, let boss = byId[up], boss.standing != .terminated else { return true }
                at = boss.reportsTo
            }
            return false
        }
        func invokable(_ id: String?) -> Bool {
            guard let id, let role = byId[id] else { return false }
            return role.standing == .ready && !brokenChain(id)
        }
        var invokables: [String] { byId.keys.sorted().filter(invokable) }
    }

    /// Who could look at a stalled piece of work, best first: its own role, those it answers to,
    /// those its author answers to, the one at the top, then anybody. Never by a name or a title.
    // theirs: server/src/services/recovery/issue-graph-liveness.ts#ownerCandidatesForRecoveryIssue at dadbc495
    public static func candidates(_ node: Node, roles: [Role]) -> [Candidate] { candidates(node, Roles(roles)) }

    static func candidates(_ node: Node, _ roles: Roles) -> [Candidate] {
        var out: [Candidate] = []
        func add(_ id: String?, _ why: Candidate.Why) {
            guard let id, roles.invokable(id), !out.contains(where: { $0.role == id }) else { return }
            out.append(Candidate(id, why))
        }
        func chain(_ from: String?, _ why: Candidate.Why) {
            var seen: Set<String> = [], at = from.flatMap { roles.byId[$0] }
            while let up = at?.reportsTo, seen.insert(up).inserted, let boss = roles.byId[up] {
                add(boss.id, why)
                at = boss
            }
        }
        if node.status != .cancelled && node.status != .done { add(node.role, .stalled) }
        chain(node.role, .assigneeChain)
        chain(node.creator, .creatorChain)
        for id in roles.invokables where roles.byId[id]?.reportsTo == nil { add(id, .root) }
        for id in roles.invokables { add(id, .fallback) }
        return out
    }

    // MARK: paths

    // theirs: server/src/services/recovery/issue-graph-liveness.ts#reviewPaths at dadbc495
    public static func hasReviewPath(_ node: Node, roles: [Role], now: Date) -> Bool { hasReviewPath(node, Roles(roles), now) }

    static func hasReviewPath(_ n: Node, _ roles: Roles, _ now: Date) -> Bool {
        if n.person { return true }
        switch n.reviewer {
        case .role(let id): if roles.invokable(id) { return true }
        case .person: return true
        case .unknown, nil: break
        }
        return n.monitorAt.map { $0 > now } == true || n.running + n.wakes + n.questions + n.approvals + n.outside + n.recoveries > 0
    }

    static func waits(_ n: Node, _ now: Date) -> Bool {
        n.person || n.monitorAt.map { $0 > now } == true || n.running + n.wakes + n.questions + n.approvals + n.recoveries > 0
    }

    // theirs: server/src/services/recovery/origins.ts#buildIssueGraphLivenessIncidentKey at dadbc495
    static func key(_ project: String, _ item: String, _ state: State, _ leaf: String?) -> String { "harness_liveness:\(project):\(item):\(state.rawValue):\(leaf ?? "none")" }

    // MARK: the walk

    // theirs: server/src/services/recovery/issue-graph-liveness.ts#classifyIssueGraphLiveness at dadbc495
    public static func findings(project: String, _ nodes: [Node], edges: [Edge], roles list: [Role], now: Date) -> [Finding] {
        walk(project: project, nodes, edges: edges, roles: list, now: now).findings
    }

    /// No walk goes deeper than this: a chain that does is a circle not cut.
    public static let deepest = 256

    /// The findings, and how many steps the walk took: a circle that is not cut is seen as
    /// steps, never as a stack that runs out.
    public static func walk(project: String, _ nodes: [Node], edges: [Edge], roles list: [Role], now: Date) -> (findings: [Finding], steps: Int) {
        let roles = Roles(list)
        let byId = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        var blockers: [String: [Node]] = [:]
        var inspected: Set<String> = []
        for edge in edges {
            guard let blocker = byId[edge.blocker] else { continue }
            blockers[edge.blocked, default: []].append(blocker)
            // Blocking something that is looked at, it is not looked at by itself.
            if blocker.status != .done, blocker.status != .cancelled, byId[edge.blocked]?.status == .blocked { inspected.insert(blocker.id) }
        }
        blockers = blockers.mapValues { $0.sorted { $0.id < $1.id } }

        func make(_ source: Node, _ state: State, _ leaf: Node, _ path: [Node], _ reason: String, key last: String?) -> Finding {
            Finding(item: source.id, state: state, leaf: leaf.id, path: path.map(\.id), reason: reason, candidates: candidates(leaf, roles), key: key(project, source.id, state, last))
        }
        func review(_ source: Node, _ n: Node, _ path: [Node]) -> Finding? {
            guard n.status == .inReview, !hasReviewPath(n, roles, now) else { return nil }
            switch n.reviewer {
            case .role(let id):
                let why = roles.byId[id].map { "its reviewer, \(id), is \($0.standing.rawValue)" } ?? "its reviewer is no role of the team"
                return make(source, .participant, n, path, "\(n.title) is in review, and \(why).", key: id)
            case .unknown: return make(source, .participant, n, path, "\(n.title) is in review, and nobody can say who its reviewer is.", key: nil)
            case .person: return nil
            case nil:
                guard n.role != nil, !n.person else { return nil }
                return make(source, .review, n, path, "\(n.title) is in review, and nobody has the next step: no reviewer, no question, no approval, no run, no wake.", key: n.id)
            }
        }
        func leaf(_ source: Node, _ b: Node, _ path: [Node]) -> Finding? {
            if b.status == .cancelled { return make(source, .cancelled, b, path, "\(source.title) is still blocked by \(b.title), which was withdrawn.", key: b.id) }
            if waits(b, now) { return nil }
            if b.status == .inReview { return review(source, b, path) }
            if b.status == .backlog, b.role != nil { return make(source, .backlog, b, path, "\(source.title) is blocked by \(b.title), which is put aside and which nothing will start.", key: b.id) }
            guard let role = b.role else { return b.person ? nil : make(source, .unassigned, b, path, "\(source.title) is blocked by \(b.title), which is nobody's.", key: b.id) }
            guard !roles.invokable(role) else { return nil }
            let why = roles.byId[role].map { $0.standing == .ready ? "answers to somebody who is gone" : "is \($0.standing.rawValue)" } ?? "is no role of the team any more"
            return make(source, .uninvokable, b, path, "\(source.title) is blocked by \(b.title), whose role, \(role), \(why).", key: b.id)
        }
        var steps = 0
        func chain(_ source: Node, _ current: Node, _ path: [Node], _ seen: Set<String>) -> Finding? {
            steps += 1
            guard path.count <= deepest else { return nil }
            guard !seen.contains(current.id) else { return nil }
            let seen = seen.union([current.id])
            for b in blockers[current.id] ?? [] where b.status != .done {
                let next = path + [b]
                if b.status == .blocked {
                    if let nested = chain(source, b, next, seen) { return nested }
                    if waits(b, now) { continue }
                }
                if let found = leaf(source, b, next) { return found }
            }
            return nil
        }
        var out: [Finding] = []
        for n in nodes {
            let held = (blockers[n.id] ?? []).contains { $0.status != .done }
            var found: Finding?
            if n.status == .blocked || (n.status != .done && n.status != .cancelled && n.role != nil && held) {
                if inspected.contains(n.id) { continue }
                found = chain(n, n, [n], [])
                if let found { out.append(found) }
            }
            if n.status == .inReview, found == nil, !inspected.contains(n.id), let one = review(n, n, [n]) { out.append(one) }
        }
        return (out, steps)
    }
}
