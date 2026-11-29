// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/recovery/assigned-work-invariant.ts at dadbc495, `evaluateAssignedWork`
// and its settling grace, and the review finding of recovery/issue-graph-liveness.ts
// (`in_review_without_action_path`). MIT, Copyright (c) 2025 Paperclip AI.
// Changed: the Registro's open items owned by a role in place of tasks; LampBoard's
// closed list of waiting reasons; a dependency followed through the items given on,
// so two roles waiting on each other are seen. See Ported/PAPERCLIP.md.
import Foundation

/// The assigned-work invariant (§5): every open item a role answers for has, at
/// every moment, exactly one of — a live run; a durable intent that will start
/// one without anybody acting; a reason it waits that is truly someone else's
/// move, from the closed list (`WaitingReason`). Anything else is an absence:
/// the work nobody will pick up, the review nobody will wake, two roles waiting
/// for each other. Pure: facts in, verdicts out.
public enum AssignedWork {

    /// What will start a run with nobody acting.
    public enum Intent: String, Sendable, Equatable {
        /// A wake is waiting for the role (the brake's ledger, a path unit).
        case queuedWake = "queued_wake"
        /// A task's retry, or the timer of a timer role.
        case scheduled
        /// A problem with a probe of its own: the probe says when it is back.
        case scheduledProbe = "scheduled_probe"
        /// The person parked it to a date; it comes back by itself.
        case snoozed
        /// A question with a deadline still ahead.
        case deadline
        /// A rotation's fresh session, starting from the handoff note.
        case pendingHandoff = "pending_handoff"
    }

    public enum Violation: String, Sendable, Equatable {
        /// Open, owned by a role, nothing running, nothing pending, nobody else's move.
        case noPendingPath = "no_pending_path"
        /// Blocked, and nothing recorded says why.
        case unknownBlock = "unknown_block"
        /// Delivered, not verified, and nothing will check it.
        case inReviewWithoutActionPath = "in_review_without_action_path"
        /// Waiting on a role that waits, down its chain, on the first.
        case waitingOnEachOther = "waiting_on_each_other"
    }

    public enum Verdict: Sendable, Equatable {
        case liveRun(String)
        case intent(Intent)
        case waiting(WaitingReason)
        /// Written moments ago: its owner may be writing what follows.
        case settling(until: Date)
        case violation(Violation)

        public var isViolation: Bool { if case .violation = self { return true }; return false }
    }

    public struct Finding: Sendable, Equatable {
        public var item: String
        public var role: String
        public var verdict: Verdict
        /// One plain sentence, for the item an absence becomes.
        public var detail: String
    }

    /// What lives outside the Registro: runs and intents, per role.
    public struct Facts: Sendable {
        public var now: Date
        /// Role → its run going now.
        public var liveRuns: [String: String]
        /// Role → what will start it.
        public var intents: [String: Intent]
        /// STOP is on: everything waits on the person.
        public var stopped: Bool
        /// The project's director is woken with what is blocked (`RegistroDigest`),
        /// and its last run did not fail: what it has not answered yet is its move,
        /// and a silent one is «Director not responding».
        public var directed: Bool

        public init(now: Date, liveRuns: [String: String] = [:], intents: [String: Intent] = [:], stopped: Bool = false, directed: Bool = false) {
            self.directed = directed
            self.now = now
            self.liveRuns = liveRuns
            self.intents = intents
            self.stopped = stopped
        }
    }

    /// How long a fresh item may go before it is judged (Paperclip's settling grace).
    public static let settling: TimeInterval = 90
    /// How far a dependency is followed.
    public static let maxHops = 8

    /// Who answers for the item now: its role, or whoever its gone owner passed
    /// it to. nil when that is the person, or nobody in a team.
    static func assignee(_ entry: RegistroState.Entry) -> String? {
        if let heir = entry.ownerGoneTo { return heir == "you" ? nil : heir }
        return entry.item.owner.role
    }

    /// Every open item of the project a role answers for, with its verdict.
    public static func check(_ state: RegistroState, project: String, facts: Facts) -> [Finding] {
        let open = state.all.filter { $0.isOpen && $0.item.owner.project == project }
        var out: [Finding] = []
        for entry in open {
            guard let role = assignee(entry), let verdict = evaluate(entry, role: role, open: open, facts: facts) else { continue }
            out.append(Finding(item: entry.item.id, role: role, verdict: verdict, detail: sentence(entry, role: role, verdict)))
        }
        return out
    }

    /// The absences alone.
    public static func violations(_ state: RegistroState, project: String, facts: Facts) -> [Finding] {
        check(state, project: project, facts: facts).filter(\.verdict.isViolation)
    }

    /// nil when the item is no work: a decision already taken, a delivery verified.
    static func evaluate(_ entry: RegistroState.Entry, role: String, open: [RegistroState.Entry], facts: Facts) -> Verdict? {
        let item = entry.item
        if item.kind == .decided || (item.kind == .delivered && item.verified) { return nil }
        // What the executor says of the role's own run is the signal already (D207, D215).
        if item.kind == .problem, item.author == "lampd", item.identityKey?.hasPrefix("executor:") == true { return nil }
        // 1. A live run.
        if let run = facts.liveRuns[role] { return .liveRun(run) }
        // 2. A durable intent.
        if let intent = facts.intents[role] { return .intent(intent) }
        if item.kind == .problem, item.probeEvery != nil { return .intent(.scheduledProbe) }
        if let until = entry.snoozedUntil, until > facts.now { return .intent(.snoozed) }
        if let deadline = item.deadline, deadline > facts.now, entry.deadlineOutcome == nil { return .intent(.deadline) }
        // A moment's grace: the owner may be writing what follows.
        let until = entry.openedAt.addingTimeInterval(settling)
        if facts.now < until { return .settling(until: until) }
        // 3. Somebody else's move, from the closed list.
        if facts.stopped { return .waiting(.userStop) }
        switch item.kind {
        case .question: return .waiting(.question)
        case .onlyYou, .roleProposal: return .waiting(.approval)
        case .quotaExhausted: return .waiting(.providerLimit)
        case .readyToTry: return .waiting(.review)
        case .delivered:
            // Not verified: a review somebody holds, or nobody will wake it.
            return entry.givenTo == nil ? .violation(.inReviewWithoutActionPath) : .waiting(.review)
        case .blocked:
            // With no reason of its own: with its director, or answered by it (D207).
            guard let reason = item.waiting else {
                return facts.directed || entry.directorNote != nil ? .waiting(.review) : .violation(.unknownBlock)
            }
            guard reason == .dependency, let other = entry.givenTo else { return .waiting(reason) }
            return dependency(on: other, from: role, open: open, facts: facts)
        case .problem:
            return .violation(.noPendingPath)
        case .decided:
            return nil
        }
    }

    /// A role waits on `other`: fine while `other` runs, will run, or waits on
    /// somebody else; an absence when nothing will start it, or when the chain
    /// comes back round.
    static func dependency(on other: String, from role: String, open: [RegistroState.Entry], facts: Facts) -> Verdict {
        var seen: [String] = [role]
        var current = other
        for _ in 0..<maxHops {
            if current == "you" { return .waiting(.dependency) }
            if seen.contains(current) { return .violation(.waitingOnEachOther) }
            seen.append(current)
            if facts.liveRuns[current] != nil || facts.intents[current] != nil { return .waiting(.dependency) }
            let theirs = open.filter { assignee($0) == current && $0.item.kind == .blocked }
            if let next = theirs.first(where: { $0.item.waiting == .dependency && $0.givenTo != nil })?.givenTo {
                current = next
                continue
            }
            // It waits on the person, or on something else named: not an absence.
            if theirs.contains(where: { $0.item.waiting != nil }) { return .waiting(.dependency) }
            return .violation(.noPendingPath)
        }
        return .waiting(.dependency)
    }

    static func sentence(_ entry: RegistroState.Entry, role: String, _ verdict: Verdict) -> String {
        let what = "\(entry.item.title) (\(role))"
        switch verdict {
        case .liveRun(let run): return "\(what): running (\(run))"
        case .intent(let intent): return "\(what): will start by itself (\(intent.rawValue))"
        case .waiting(let reason): return "\(what): waits on \(reason.rawValue)"
        case .settling: return "\(what): just written"
        case .violation(.noPendingPath):
            if let other = entry.givenTo { return "\(what): waits on \(other), and nothing will start \(other)" }
            return "\(what): nothing is running, nothing will start, and nobody else holds the next step"
        case .violation(.unknownBlock): return "\(what): blocked, and nothing says why"
        case .violation(.inReviewWithoutActionPath):
            return "\(what): delivered, not verified, and nothing will check it — give it a probe, a reviewer, or accept it"
        case .violation(.waitingOnEachOther): return "\(what): waits on \(entry.givenTo ?? "a role") that waits, in the end, on it"
        }
    }

    /// The identity of a project's absences: one signal, whatever their number.
    public static func key(_ project: String) -> String { "\(project):absence" }

    /// The one item a project's absences become: a problem, closed by its probe
    /// when there are none. Which they are now is on the project's team page.
    public static func problem(_ findings: [Finding], project: String, account: String, now: Date) -> RegistroItem {
        let shown = findings.prefix(3).map(\.detail)
        let more = findings.count > shown.count ? "\nand \(findings.count - shown.count) more then; the project's team page lists them as they are now." : ""
        let detail = shown.joined(separator: "\n") + more
        return RegistroItem(
            id: "absence-\(project)-\(Int(now.timeIntervalSince1970))", kind: .problem, title: "Open work in \(project) that nobody will pick up",
            detail: detail, owner: ItemOwner(project: project), account: account, author: "lampd",
            source: ItemSource(text: detail, via: "invariant"), createdAt: now, identityKey: key(project), probeEvery: 10 * 60)
    }
}
