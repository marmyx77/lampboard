// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/task-watchdogs.ts at dadbc495, `classifyTaskWatchdogSubtree`. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: no companies; a tree of a project's work, whose
// waits are items of the Registro; the fingerprint is written as theirs, byte for byte, so
// that their recorded incident proves it. See Ported/PAPERCLIP.md.
#if canImport(CryptoKit)
import CryptoKit
#else
// Linux: the same API, from swift-crypto (Package.swift).
import Crypto
#endif
import Foundation

/// Whether a whole piece of work has stopped: nothing of it runs, waits for a run, or is
/// about to; and whether that stop was looked at already (A-M11).
public enum StopClassifier {

    public static let maxDepth = 100
    public static let firstRunGrace: TimeInterval = 15
    static let terminal: Set<String> = ["done", "cancelled"]

    public struct Task: Sendable, Equatable {
        public var id: String
        public var parent: String?
        public var title: String
        public var status: String
        public var assignee: String?
        /// The person, when it is theirs.
        public var person: String?
        /// A watchdog's own work is not the work it watches.
        public var isWatchdog: Bool
        public var createdAt: Date?

        public init(id: String, parent: String? = nil, title: String = "", status: String, assignee: String? = nil, person: String? = nil,
                    isWatchdog: Bool = false, createdAt: Date? = nil) {
            self.id = id
            self.parent = parent
            self.title = title
            self.status = status
            self.assignee = assignee
            self.person = person
            self.isWatchdog = isWatchdog
            self.createdAt = createdAt
        }
    }

    public struct Wait: Sendable, Equatable {
        public var task: String
        public var id: String
        public init(task: String, id: String) { self.task = task; self.id = id }
    }

    public struct Leaf: Codable, Sendable, Equatable {
        public var issueId: String
        public var status: String
        public var assigneeAgentId: String?
        public var assigneeUserId: String?
        public var blockerIssueIds: [String]
        public var pendingInteractionIds: [String]
        public var pendingApprovalIds: [String]

        public init(issueId: String, status: String, assigneeAgentId: String? = nil, assigneeUserId: String? = nil, blockerIssueIds: [String] = [],
                    pendingInteractionIds: [String] = [], pendingApprovalIds: [String] = []) {
            self.issueId = issueId
            self.status = status
            self.assigneeAgentId = assigneeAgentId
            self.assigneeUserId = assigneeUserId
            self.blockerIssueIds = blockerIssueIds
            self.pendingInteractionIds = pendingInteractionIds
            self.pendingApprovalIds = pendingApprovalIds
        }
    }

    public struct Waits: Codable, Sendable, Equatable {
        public var pendingInteractionIds: [String]
        public var pendingApprovalIds: [String]
        public init(pendingInteractionIds: [String], pendingApprovalIds: [String]) {
            self.pendingInteractionIds = pendingInteractionIds
            self.pendingApprovalIds = pendingApprovalIds
        }
    }

    public struct Snapshot: Codable, Sendable, Equatable {
        public var version = 2
        public var fingerprint: String
        public var materialLeaves: [Leaf]
        public var waitsByIssueId: [String: Waits]
    }

    public struct Input: Sendable {
        public var project: String
        public var root: String
        public var tasks: [Task]
        /// Tasks with a run alive, a wake queued, or a retry with its time.
        public var live: [String] = []
        /// `(blocker, blocked)`.
        public var blockers: [(blocker: String, blocked: String)] = []
        /// What waits on the person: requests, and steps only they can take.
        public var interactions: [Wait] = []
        public var approvals: [Wait] = []
        public var completed: Set<String> = []
        public var now: Date?
        public var reviewed: Snapshot?
        public var reviewedFingerprint: String?

        public init(project: String, root: String, tasks: [Task]) {
            self.project = project
            self.root = root
            self.tasks = tasks
        }
    }

    public enum Verdict: Sendable, Equatable {
        case notApplicable(String)
        /// Too deep to have been read whole: never «stopped».
        case incomplete
        case live([String])
        case pendingFirstRun([String])
        case alreadyReviewed(Snapshot)
        case stopped(Snapshot)
    }

    public static func classify(_ input: Input) -> Verdict {
        let byId = Dictionary(input.tasks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        guard let root = byId[input.root] else { return .notApplicable("the watched work is missing") }
        if root.isWatchdog { return .notApplicable("a watchdog's own work is not watched") }
        let children = Dictionary(grouping: input.tasks.filter { $0.parent != nil }, by: { $0.parent! }).mapValues { $0.sorted { $0.id < $1.id } }
        var included: [Task] = []
        guard walk(root, children, depth: 0, into: &included) else { return .incomplete }
        let ids = Set(included.map(\.id))
        let live = Set(input.live).intersection(ids).sorted()
        if !live.isEmpty { return .live(live) }
        if let now = input.now {
            let starting = included.filter { task in
                !terminal.contains(task.status) && !input.completed.contains(task.id)
                    && (task.createdAt.map { now.timeIntervalSince($0) < firstRunGrace } ?? false)
            }.map(\.id).sorted()
            if !starting.isEmpty { return .pendingFirstRun(starting) }
        }
        let snapshot = snapshot(input, included, ids)
        if input.reviewedFingerprint == snapshot.fingerprint || shrinks(snapshot, input.reviewed) { return .alreadyReviewed(snapshot) }
        return .stopped(snapshot)
    }

    /// False when it is deeper than can be told of: a part that was not read may be alive.
    private static func walk(_ task: Task, _ children: [String: [Task]], depth: Int, into out: inout [Task]) -> Bool {
        if task.isWatchdog { return true }
        guard depth <= maxDepth else { return false }
        out.append(task)
        return (children[task.id] ?? []).allSatisfy { walk($0, children, depth: depth + 1, into: &out) }
    }

    private static func snapshot(_ input: Input, _ included: [Task], _ ids: Set<String>) -> Snapshot {
        let parents = Set(included.compactMap(\.parent).filter(ids.contains))
        func waiting(_ waits: [Wait], _ id: String) -> [String] { waits.filter { $0.task == id }.map(\.id).sorted() }
        let open = included.filter { !terminal.contains($0.status) }.sorted { $0.id < $1.id }
        var waits: [String: Waits] = [:]
        for task in open {
            let one = Waits(pendingInteractionIds: waiting(input.interactions, task.id), pendingApprovalIds: waiting(input.approvals, task.id))
            if !one.pendingInteractionIds.isEmpty || !one.pendingApprovalIds.isEmpty { waits[task.id] = one }
        }
        let leaves = open.filter { !parents.contains($0.id) }.map { task in
            Leaf(issueId: task.id, status: task.status, assigneeAgentId: task.assignee, assigneeUserId: task.person,
                 blockerIssueIds: Set(input.blockers.filter { $0.blocked == task.id }.map(\.blocker)).sorted(),
                 pendingInteractionIds: waiting(input.interactions, task.id), pendingApprovalIds: waiting(input.approvals, task.id))
        }
        return Snapshot(fingerprint: fingerprint(project: input.project, root: input.root, leaves: leaves, waits: waits), materialLeaves: leaves, waitsByIssueId: waits)
    }

    /// The stop, as theirs writes it: the same stop, the same fingerprint.
    public static func fingerprint(project: String, root: String, leaves: [Leaf], waits: [String: Waits]) -> String {
        func text(_ value: String) -> String { (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/") } ?? "\"\"" }
        func list(_ values: [String]) -> String { "[" + values.map(text).joined(separator: ",") + "]" }
        func optional(_ value: String?) -> String { value.map(text) ?? "null" }
        let material = leaves.map { leaf in
            "{\"issueId\":\(text(leaf.issueId)),\"status\":\(text(leaf.status)),\"assigneeAgentId\":\(optional(leaf.assigneeAgentId)),"
                + "\"assigneeUserId\":\(optional(leaf.assigneeUserId)),\"blockerIssueIds\":\(list(leaf.blockerIssueIds)),"
                + "\"pendingInteractionIds\":\(list(leaf.pendingInteractionIds)),\"pendingApprovalIds\":\(list(leaf.pendingApprovalIds))}"
        }.joined(separator: ",")
        let waiting = waits.keys.sorted().map { id in
            "\(text(id)):{\"pendingInteractionIds\":\(list(waits[id]!.pendingInteractionIds)),\"pendingApprovalIds\":\(list(waits[id]!.pendingApprovalIds))}"
        }.joined(separator: ",")
        let payload = "{\"version\":2,\"companyId\":\(text(project)),\"watchedIssueId\":\(text(root)),\"materialLeaves\":[\(material)],\"waitsByIssueId\":{\(waiting)}}"
        return "task_watchdog_stop:" + SHA256.hash(data: Data(payload.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The same stop with something settled out of it: nothing new to look at.
    static func shrinks(_ now: Snapshot, _ reviewed: Snapshot?) -> Bool {
        guard let reviewed, now.waitsByIssueId == reviewed.waitsByIssueId else { return false }
        let before = Dictionary(reviewed.materialLeaves.map { ($0.issueId, $0) }, uniquingKeysWith: { a, _ in a })
        return now.materialLeaves.allSatisfy { before[$0.issueId] == $0 }
    }
}
