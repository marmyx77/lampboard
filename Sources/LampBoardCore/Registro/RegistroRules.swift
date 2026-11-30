import Foundation

/// What happens at a deadline (§3.2, B1, r5.1). Only a frozen act that the
/// rule calls reversible may run, only where the project switched it on, only
/// after the person saw the item, and only if nothing moved since.
public enum RegistroDeadline {

    public struct Situation: Sendable {
        public var now: Date
        /// Projects where a deadline may run its proposal (switched on one by
        /// one, the marketing first).
        public var enabledProjects: Set<String>
        /// The guard of «only you» and STOP exist (§13 step 2): before them a
        /// deadline runs nothing.
        public var brakeReady: Bool
        /// STOP is on: nothing runs; deadlines wait for the resume.
        public var stopped: Bool
        /// The conversation's position now, about the item's subject.
        public var seqNow: Int?
        /// Each precondition, checked now; nil when it cannot be checked.
        public var precondition: @Sendable (ActPrecondition) -> Bool?

        public init(now: Date, enabledProjects: Set<String>, brakeReady: Bool, stopped: Bool,
                    seqNow: Int?, precondition: @escaping @Sendable (ActPrecondition) -> Bool?) {
            self.now = now
            self.enabledProjects = enabledProjects
            self.brakeReady = brakeReady
            self.stopped = stopped
            self.seqNow = seqNow
            self.precondition = precondition
        }
    }

    /// The moment the deadline falls: it counts from when the person saw the
    /// item, never from a push that may not have arrived.
    public static func due(_ entry: RegistroState.Entry) -> Date? {
        guard let deadline = entry.item.deadline, let seen = entry.seenAt else { return nil }
        let span = max(0, deadline.timeIntervalSince(entry.item.createdAt))
        return max(deadline, seen.addingTimeInterval(span))
    }

    /// The outcome, or nil when it is not time (or not this item's kind).
    public static func decide(_ entry: RegistroState.Entry, _ s: Situation) -> DeadlineOutcome? {
        guard entry.isOpen, entry.deadlineOutcome == nil, !s.stopped,
              let due = due(entry), s.now >= due else { return nil }
        // Parked by the person: not while it is parked.
        if let until = entry.snoozedUntil, until > s.now { return nil }
        // Only a question's proposal, never a step that is the person's, and
        // never once a message came into the conversation since (second
        // review, finding 4).
        guard entry.item.kind == .question, !RegistroRouting.isGesture(entry.item), entry.messageAt == nil,
              let act = entry.item.act, entry.item.recommended != nil,
              s.brakeReady, s.enabledProjects.contains(entry.item.owner.project),
              act.actClass == .reversible
        else { return .held }
        // Never without a check: an act with no precondition does not run.
        guard !act.preconditions.isEmpty else { return .toCheck }
        // Written at a position of its conversation: unless that position is
        // known now and unmoved, nothing runs (B1, loopjacking).
        if let seq = entry.item.seq {
            guard let now = s.seqNow, now <= seq else { return .toCheck }
        }
        for pre in act.preconditions where s.precondition(pre) != true { return .toCheck }
        return .executed
    }

    /// After a STOP, deadlines that passed during it come back with a new one,
    /// all together, never run in a burst (I13).
    public static func afterStop(_ state: RegistroState, resumedAt: Date, grace: TimeInterval = 3600) -> [String: Date] {
        var out: [String: Date] = [:]
        for entry in state.all where entry.isOpen && entry.deadlineOutcome == nil {
            if let deadline = entry.item.deadline, deadline <= resumedAt {
                out[entry.item.id] = resumedAt.addingTimeInterval(grace)
            }
        }
        return out
    }
}

/// How a team's writes reach the person (§9, Q8, Q8b).
public enum RegistroRouting {

    public enum Mode: String, Codable, Sendable { case flat, org }

    public enum Admission: Sendable, Equatable {
        case accepted(RegistroItem)
        /// Turned into a `blocked` item for the director.
        case toDirector(RegistroItem)
    }

    /// In Org chart only the director brings questions and «only you» steps to
    /// the person; a role's become `blocked`, addressed to the director, who
    /// tries first. A step only the person can take keeps that mark, so the
    /// director's window applies to it.
    public static func admit(_ item: RegistroItem, mode: Mode, director: String?) -> Admission {
        // Only a role writes through its director: the director itself, and a
        // conversation of the person's that belongs to no role, write straight.
        guard mode == .org, let director, let role = item.owner.role, role != director, item.author != director else {
            return .accepted(item)
        }
        switch item.kind {
        case .question, .onlyYou, .roleProposal:
            var blocked = item
            blocked.kind = .blocked
            blocked.waiting = blocked.waiting ?? (item.kind == .question ? .question : .approval)
            blocked.gesture = isGesture(item)
            return .toDirector(blocked)
        default:
            return .accepted(item)
        }
    }

    /// A step only the person can take, by rule, not by the role's word.
    public static func isGesture(_ item: RegistroItem) -> Bool {
        if item.gesture || item.kind == .onlyYou { return true }
        if let act = item.act, act.actClass.onlyYou { return true }
        return item.options.contains { $0.onlyYou }
    }

    /// The one item for a director that does not answer: a problem, so it
    /// closes by itself when the director is back (Q8).
    public static func directorDown(project: String, director: String, account: String, since: Date, waiting: Int) -> RegistroItem {
        RegistroItem(
            id: "director-down-\(project)-\(Int(since.timeIntervalSince1970))",
            kind: .problem,
            title: "Director not responding",
            detail: waiting == 0 ? nil : "\(waiting) blocked item\(waiting == 1 ? "" : "s") waiting for it",
            owner: ItemOwner(project: project, role: director),
            account: account, author: "lampd",
            source: ItemSource(text: "No answer from the director since \(since)", via: "lampd"),
            createdAt: since,
            identityKey: "director-down:\(project)",
            probeEvery: 10 * 60)
    }
}

/// What the rules close on their own, from time alone.
public enum RegistroSweep {

    /// A role proposal unanswered for this long becomes «Not now» (§9).
    public static let proposalLife: TimeInterval = 7 * 24 * 3600

    /// A problem with no probe of its own (a block an agent wrote) that passed
    /// a check and has not failed again for this long has come back (finding 6).
    public static let quietBack: TimeInterval = 3600

    /// How many are put away in one round.
    public static let archivedAtOnce = 100

    /// With nothing new for ninety days: put away, not answered, and its agent told (D351).
    static func archived(_ state: RegistroState, now: Date) -> [RegistroEvent] {
        state.all.filter { $0.archivesAt.map { $0 <= now } ?? false }.prefix(archivedAtOnce).flatMap { entry in
            [RegistroEvent(at: now, .said(item: entry.item.id, message: ItemMessage(id: "archived-\(Int(now.timeIntervalSince1970))", by: "rule",
                text: "Put away by itself: nothing new for 90 days. It is not answered. It comes back if you write on it, or if what it asks changes.", at: now,
                what: ItemMessage.outcome), back: nil)),
             RegistroEvent(at: now, .archived(item: entry.item.id, by: ItemArchive.rule))]
        }
    }

    public static func due(_ state: RegistroState, now: Date) -> [RegistroEvent] {
        var out: [RegistroEvent] = []
        for entry in state.all where entry.isOpen {
            if entry.item.kind == .problem, entry.item.probeEvery == nil, entry.probe.downSince == nil,
               entry.probe.okStreak >= 1, let last = entry.probe.lastRun, now.timeIntervalSince(last) >= quietBack {
                out.append(RegistroEvent(at: now, .closed(item: entry.item.id, reason: .recovered, by: "lampd")))
            }
            if entry.item.kind == .roleProposal, entry.item.deadline == nil,
               now.timeIntervalSince(entry.openedAt) >= proposalLife {
                out.append(RegistroEvent(at: now, .closed(item: entry.item.id, reason: .notNow, by: "lampd")))
            }
        }
        return out + archived(state, now: now)
    }
}
