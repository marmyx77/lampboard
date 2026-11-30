// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/services/issues.ts `readIssueBlockerAttentionBatch` (its `classifyPath`,
// `pathHasLiveWork` and the roots' verdict), `BLOCKER_ATTENTION_MAX_DEPTH`,
// `BLOCKER_ATTENTION_INVOKABLE_AGENT_STATUSES`; server/src/services/attention.ts
// `blockedTaskCount` and the terminal blockers' order. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: pure, over facts the caller read; one machine, so no company. See Ported/PAPERCLIP.md.
import Foundation

/// What holds a blocked piece of work up, walked to the leaves (A-A17).
public enum BlockerAttention {

    public static let maxDepth = 8

    public struct Node: Equatable, Sendable {
        public var id: String
        public var parent: String?
        public var identifier: String?
        public var title: String
        /// `backlog`, `todo`, `in_progress`, `in_review`, `blocked`, `done`, `cancelled`.
        public var status: String
        public var role: String?
        public var person: String?
        public init(id: String, parent: String? = nil, identifier: String? = nil, title: String = "", status: String, role: String? = nil, person: String? = nil) {
            self.id = id; self.parent = parent; self.identifier = identifier; self.title = title; self.status = status; self.role = role; self.person = person
        }
        var sample: String { identifier ?? id }
    }

    public struct Facts: Equatable, Sendable {
        public var nodes: [String: Node] = [:]
        /// What each waits on: its blockers, and its children for a parent.
        public var edges: [String: [String]] = [:]
        /// With a run going, or one queued that has not started.
        public var active: Set<String> = []
        /// Waiting on somebody who has it in hand (a question, a liveness escalation open).
        public var waiting: Set<String> = []
        /// Done, and its end not settled yet.
        public var pendingFinalize: Set<String> = []
        /// Roles that can be run.
        public var invokable: Set<String> = []
        public init() {}
    }

    public enum State: String, Sendable { case none, covered, stalled, needsAttention = "needs_attention" }

    public struct Verdict: Equatable, Sendable {
        public var state: State = .none
        public var unresolved = 0, covered = 0, stalled = 0, attention = 0
        public var sample: String?
        public var direct: String?
        public var terminal: String?
        public var live = false
    }

    struct Path { var covered = false, stalled = false; var sample: String?; var stalledSample: String?; var terminal: String? }

    static func open(_ f: Facts, _ id: String) -> Bool {
        guard let node = f.nodes[id] else { return true }
        return node.status != "done" || f.pendingFinalize.contains(id)
    }

    // theirs: server/src/services/issues.ts#readIssueBlockerAttentionBatch (classifyPath) at dadbc495
    static func classify(_ f: Facts, _ id: String, seen: Set<String>, depth: Int) -> Path {
        guard depth <= maxDepth, !seen.contains(id) else { return Path(sample: f.nodes[id]?.sample ?? id) }
        guard let node = f.nodes[id] else { return Path(sample: id) }
        let sample = node.sample
        if node.status == "done", !f.pendingFinalize.contains(id) { return Path(covered: true, sample: sample) }
        if f.waiting.contains(id) { return Path(covered: true, sample: sample) }
        if node.person != nil, node.status != "cancelled" { return Path(covered: true, sample: sample) }
        if node.status == "in_review" {
            return f.active.contains(id) ? Path(covered: true, sample: sample) : Path(stalled: true, sample: sample, stalledSample: sample, terminal: id)
        }
        if f.active.contains(id) { return Path(covered: true, sample: sample) }
        if node.status == "cancelled" { return Path(sample: sample, terminal: id) }
        if node.status == "backlog", node.role != nil { return Path(sample: sample, terminal: id) }
        let downstream = (f.edges[id] ?? []).filter { open(f, $0) }
        if !downstream.isEmpty {
            let paths = downstream.map { classify(f, $0, seen: seen.union([id]), depth: depth + 1) }
            let stalledSample = paths.first { $0.stalled || $0.stalledSample != nil }?.stalledSample
            if let hard = paths.first(where: { !$0.covered && !$0.stalled && $0.terminal != nil }) ?? paths.first(where: { !$0.covered && !$0.stalled }) {
                return Path(sample: hard.sample, stalledSample: stalledSample, terminal: hard.terminal)
            }
            if let stall = paths.first(where: \.stalled) { return Path(stalled: true, sample: stall.sample, stalledSample: stalledSample, terminal: stall.terminal) }
            return Path(covered: true, sample: paths.first?.sample ?? sample)
        }
        // A leaf with nobody who can take it up.
        return Path(sample: sample, terminal: id)
    }

    static func live(_ f: Facts, _ id: String, seen: Set<String>, depth: Int) -> Bool {
        guard depth <= maxDepth, !seen.contains(id), let node = f.nodes[id] else { return false }
        if node.status == "in_progress" || f.active.contains(id) || f.waiting.contains(id) || node.person != nil { return true }
        return (f.edges[id] ?? []).contains { open(f, $0) && live(f, $0, seen: seen.union([id]), depth: depth + 1) }
    }

    /// What holds `root` up.
    // theirs: server/src/services/issues.ts#readIssueBlockerAttentionBatch (the roots' verdict) at dadbc495
    public static func verdict(_ f: Facts, root: String) -> Verdict {
        let top = (f.edges[root] ?? []).filter { open(f, $0) }
        guard !top.isEmpty else {
            if f.active.contains(root) { return Verdict(state: .covered, live: true) }
            return Verdict(state: .needsAttention, terminal: root)
        }
        let paths = top.map { ($0, classify(f, $0, seen: [root], depth: 1)) }
        var out = Verdict()
        out.unresolved = top.count
        out.covered = paths.filter { $0.1.covered }.count
        out.stalled = paths.filter { $0.1.stalled }.count
        out.attention = out.unresolved - out.covered - out.stalled
        let hard = paths.first { !$0.1.covered && !$0.1.stalled && $0.1.terminal != nil } ?? paths.first { !$0.1.covered && !$0.1.stalled }
        let stall = paths.first { $0.1.stalled && $0.1.terminal != nil } ?? paths.first { $0.1.stalled }
        let chosen = hard ?? stall ?? paths.first
        out.sample = chosen?.1.sample
        out.direct = chosen?.0
        let sampled = chosen?.1.stalled == true ? chosen?.1.stalledSample ?? chosen?.1.sample : chosen?.1.sample
        out.terminal = chosen?.1.terminal ?? sampled.flatMap { s in f.nodes.values.first { $0.id == s || $0.identifier == s }?.id }
        // Never its own blocker.
        if out.terminal == root { out.terminal = nil }
        out.state = out.attention > 0 ? .needsAttention : out.stalled > 0 ? .stalled : .covered
        out.live = top.contains { live(f, $0, seen: [root], depth: 1) }
        return out
    }

    /// One row per terminal blocker that holds work up, with how much it holds, heaviest first.
    public struct Row: Equatable, Sendable {
        public var terminal: String
        public var holds: [String]
        public var weight: Int { holds.count }
    }

    // theirs: server/src/services/attention.ts#blockedTaskCount and the terminal blockers' order at dadbc495
    public static func rows(_ f: Facts, blocked: [String]) -> [Row] {
        var held: [String: Set<String>] = [:]
        for root in blocked {
            let v = verdict(f, root: root)
            // Suppressed while any branch is alive.
            guard v.state != .covered, !v.live, let terminal = v.terminal else { continue }
            held[terminal, default: []].insert(root)
        }
        // The work held through another blocked one counts too.
        for (terminal, roots) in held {
            var all = roots
            var frontier = Array(roots)
            while let next = frontier.popLast() {
                for (id, waits) in f.edges where waits.contains(next) && !all.contains(id) && id != terminal { all.insert(id); frontier.append(id) }
            }
            held[terminal] = all
        }
        return held.map { Row(terminal: $0.key, holds: $0.value.sorted()) }.sorted { ($0.weight, $1.terminal) > ($1.weight, $0.terminal) }
    }
}
