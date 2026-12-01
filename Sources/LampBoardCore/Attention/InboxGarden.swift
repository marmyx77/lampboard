// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// .agents/skills/garden-inbox/scripts/garden-inbox.mjs (`classify`, the default selection of
// `confirmationBody`, `acceptedCandidates`). MIT, Copyright (c) 2025 Paperclip AI. Changed: a card of
// the Registro where theirs is an issue and its workspace; its task closed or its problem fixed where
// theirs is merged and terminal; tasks that wait on it where theirs is commits ahead of base. The
// confirmation is the proposal's own card (`InboxTidy`). See Ported/PAPERCLIP.md.
import Foundation

/// Which of the person's cards an agent may propose to put away, each in one bucket (A-A32).
public enum InboxGarden {

    /// A and B start ticked, C is offered unticked, D is never offered.
    public enum Bucket: String, Codable, Sendable, CaseIterable { case a = "A", b = "B", c = "C", d = "D" }

    public struct Reason: Codable, Sendable, Equatable {
        public var code: String
        public var message: String
    }

    /// What lampd knows of a card beside the card: nil where it could not be read.
    public struct Look: Sendable {
        public var taskClosed: Bool?
        /// The deferred tasks that wait on it.
        public var holds: Int?
        public init(taskClosed: Bool?, holds: Int?) {
            self.taskClosed = taskClosed
            self.holds = holds
        }
    }

    public struct Candidate: Codable, Sendable, Equatable {
        public var item: String
        public var title: String
        public var project: String
        public var bucket: Bucket
        public var reason: Reason
        public var lastActivity: Date
        /// Starts ticked on the proposal's card.
        public var ticked: Bool
        /// The person left it out of an earlier proposal.
        public var declinedBefore: Bool
    }

    public static let staleDays = 60
    public static let offered: Set<Bucket> = [.a, .b, .c]

    // theirs: .agents/skills/garden-inbox/scripts/garden-inbox.mjs#classify at dadbc495
    public static func classify(_ entry: RegistroState.Entry, _ look: Look, staleDays: Int = staleDays, now: Date) -> (bucket: Bucket, reason: Reason) {
        func r(_ code: String, _ message: String) -> Reason { Reason(code: code, message: message) }
        // Unknown safety is a keep.
        guard let closed = look.taskClosed, let holds = look.holds else {
            return (.d, r("inspection_failed", "Keep: whether it is safe to put away could not be read."))
        }
        let item = entry.item
        if entry.keptAt != nil { return (.d, r("kept_by_you", "Keep: you said to keep it.")) }
        if item.kind == .blocked || (item.kind == .problem && entry.probe.downSince != nil) {
            return (.d, r("open_blockers", "Keep: what it reports is still there."))
        }
        if [.onlyYou, .roleProposal, .quotaExhausted].contains(item.kind) || item.options.contains(where: \.onlyYou) || item.act?.actClass.onlyYou == true {
            return (.d, r("pending_user_action", "Keep: only you can do or decide it."))
        }
        if let deadline = item.deadline, deadline > now { return (.d, r("deadline_pending", "Keep: its deadline is still to come.")) }
        if closed { return (.a, r("task_closed", "Its task is closed.")) }
        if item.kind == .problem, entry.probe.downSince == nil, entry.probe.okStreak > 0 { return (.a, r("problem_fixed", "Its problem is fixed: its check passes.")) }
        let stale = now.timeIntervalSince(entry.changedAt) >= TimeInterval(staleDays) * 86_400
        if !stale { return (.d, r("recent_activity", "Keep: something happened to it in the last \(staleDays) days.")) }
        if holds > 0 { return (.c, r("stale_holds_work", "Look first: nothing for \(staleDays) days, and \(holds) task\(holds == 1 ? "" : "s") wait on it.")) }
        return (.b, r("stale", "Nothing for \(Int(now.timeIntervalSince(entry.changedAt) / 86_400)) days."))
    }

    // theirs: .agents/skills/garden-inbox/scripts/garden-inbox.mjs#confirmationBody (defaultSelectedOptionIds) at dadbc495
    /// Every open card not put away, in one bucket; A and B start ticked unless the person left
    /// them out before.
    public static func scan(_ entries: [RegistroState.Entry], look: (RegistroState.Entry) -> Look, declined: Set<String>, staleDays: Int = staleDays, now: Date) -> [Candidate] {
        entries.filter { $0.isOpen && $0.archive == nil }.map { entry in
            let (bucket, reason) = classify(entry, look(entry), staleDays: staleDays, now: now)
            let before = declined.contains(entry.item.id)
            return Candidate(item: entry.item.id, title: entry.item.title, project: entry.item.owner.project, bucket: bucket, reason: reason,
                             lastActivity: entry.changedAt, ticked: (bucket == .a || bucket == .b) && !before, declinedBefore: before)
        }
    }

    public struct NotOffered: Error, Equatable {
        public let why: String
        public init(why: String) { self.why = why }
    }

    // theirs: .agents/skills/garden-inbox/scripts/garden-inbox.mjs#acceptedCandidates at dadbc495
    /// The cards the person chose, each one of those offered, each once.
    public static func accepted(_ selected: [String], offered: [String]) throws -> [String] {
        var seen: Set<String> = []
        for id in selected {
            guard seen.insert(id).inserted else { throw NotOffered(why: "\(id) is chosen twice") }
            guard offered.contains(id) else { throw NotOffered(why: "\(id) was not an option of the proposal") }
        }
        return selected
    }
}
