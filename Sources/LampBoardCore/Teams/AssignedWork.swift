// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/recovery/issue-graph-liveness.ts at dadbc495, the review finding
// (`in_review_without_action_path`), over the rule of assigned-work-invariant.ts (`WorkFacts`). MIT, Copyright (c) 2025 Paperclip AI.
// Changed: the Registro's open items owned by a role in place of tasks; LampBoard's
// closed list of waiting reasons; a dependency followed through the items given on,
// so two roles waiting on each other are seen. See Ported/PAPERCLIP.md.
import Foundation

/// The assigned-work invariant (§5): every open item a role answers for has, at
/// every moment, exactly one of — a live run of its own; a durable intent that will start
/// one without anybody acting; a wait that is truly someone else's move, from the closed
/// list, and true of something that was looked at. Anything else is an absence: the work
/// nobody will pick up, the review nobody will wake, two roles waiting for each other.
/// Pure: facts in, verdicts out. The rule itself is `evaluate` (`WorkFacts`).
public enum AssignedWork {

    public struct Finding: Sendable, Equatable {
        public var item: String
        /// Who takes the next step.
        public var role: String
        public var verdict: Verdict
        /// One plain sentence, for the item an absence becomes.
        public var detail: String
        /// The item as it stood when it was judged.
        public var facts: ItemFacts
    }

    /// What lives outside the Registro: each item's runs, wakes and waits; each role's holds.
    /// Read by one reader for whoever judges (`RecoveryDesk.facts`).
    public struct Facts: Sendable {
        public var now: Date
        public var items: [String: ItemFacts]
        /// What holds a role, whatever the item: its pause, its cap, its account's limit.
        public var roles: [String: ItemFacts]
        /// STOP is on: everything waits on the person.
        public var stopped: Bool
        /// The Org chart's director, who a role's questions go to.
        public var director: String?
        /// That director is woken with what is blocked (`RegistroDigest`) and its last run did
        /// not fail: a block that says nothing is its move, and a silent one is «Director not
        /// responding» (D207).
        public var directed: Bool
        /// Why lampd starts a role by nothing, when it is so: «its team's roles do not start by
        /// themselves (lampd team roles on --project p)» (G12).
        public var notStarted: [String: String] = [:]

        public init(now: Date, items: [String: ItemFacts] = [:], roles: [String: ItemFacts] = [:], stopped: Bool = false, director: String? = nil,
                    directed: Bool = false) {
            self.directed = directed
            self.now = now
            self.items = items
            self.roles = roles
            self.stopped = stopped
            self.director = director
        }
    }

    /// How far a dependency is followed.
    public static let maxHops = 8

    /// Who answers for the item now: its role, or whoever its gone owner passed
    /// it to. nil when that is the person, or nobody in a team.
    public static func assignee(_ entry: RegistroState.Entry) -> String? {
        if let heir = entry.ownerGoneTo { return heir == "you" ? nil : role(heir, of: entry.item.owner.project) }
        return entry.item.owner.role
    }

    /// Who takes the next step of it: the role it was given to, else its owner.
    public static func next(_ entry: RegistroState.Entry) -> String? {
        if let to = entry.givenTo { return to == "you" ? nil : role(to, of: entry.item.owner.project) }
        return assignee(entry)
    }

    /// A role's name as its own team says it: «shop/writer», given within shop, is «writer».
    /// The Registro writes a gift team-qualified (`.given(to: "shop/writer")`), runs and wakes
    /// name the bare role: every comparison of the two goes through here. A role of another
    /// project keeps its project, and so is never the same as one of this.
    public static func role(_ name: String, of project: String) -> String {
        name.hasPrefix(project + "/") ? String(name.dropFirst(project.count + 1)) : name
    }

    /// Whether two names are the same role of `project`, however each is written.
    public static func same(_ a: String?, _ b: String?, in project: String) -> Bool {
        guard let a, let b else { return false }
        return role(a, of: project) == role(b, of: project)
    }

    /// What lampd itself wrote is a notice, not work, until somebody is given it: an absence
    /// never breeds an absence (E-R24).
    // theirs: server/src/services/recovery/service.ts#isStrandedIssueRecoveryIssue at dadbc495
    static func isNotice(_ entry: RegistroState.Entry) -> Bool {
        let engines = entry.item.source.via == ItemSource.executor && [.blocked, .problem].contains(entry.item.kind)
        return (entry.item.author == "lampd" || engines) && entry.givenTo == nil && entry.ownerGoneTo == nil
    }

    /// Every open item of the project a role answers for, with its verdict.
    public static func check(_ state: RegistroState, project: String, facts: Facts) -> [Finding] {
        let open = state.all.filter { $0.isOpen && $0.item.owner.project == project }
        var out: [Finding] = []
        for entry in open {
            guard let role = assignee(entry), !isNotice(entry), let own = itemFacts(entry, role: role, open: open, facts: facts) else { continue }
            let verdict = judge(entry, own, open: open, facts: facts)
            guard verdict != .notApplicable else { continue }
            var detail = sentence(entry, role: role, verdict)
            // G12: what nothing will start says why, where it is that its role does not start.
            if case .violation(let what, _, _) = verdict, ![.blockedWithLiveRun, .runOwnerGone, .queuedRunStalled].contains(what),
               let why = facts.notStarted[own.role ?? role] { detail += "; \(why)" }
            out.append(Finding(item: entry.item.id, role: own.role ?? role, verdict: verdict, detail: detail, facts: own))
        }
        return out
    }

    /// Work given to a role that nothing will start: its wake kept while its team's roles do not
    /// start (G12). Of `work` and not of the Registro's kinds, so that a decided item or a question
    /// given by `lampd work assign` is said as well; one already found is said once.
    public static func notStarted(_ work: [(item: String, role: String, title: String)], why: String, besides found: [Finding]) -> [Finding] {
        work.filter { one in !found.contains { $0.item == one.item } }.map { one in
            var facts = ItemFacts()
            facts.role = one.role
            facts.status = .todo
            return Finding(item: one.item, role: one.role, verdict: .violation(.noPendingPath),
                           detail: "\(one.title) (\(one.role)): given to \(one.role), and nothing will start it; \(why)", facts: facts)
        }
    }

    /// The absences alone.
    public static func violations(_ state: RegistroState, project: String, facts: Facts) -> [Finding] {
        check(state, project: project, facts: facts).filter(\.verdict.isViolation)
    }

    /// The facts of one item: what was read of it outside, and what the Registro says.
    /// Nil when it is no work: a decision already taken, a delivery verified.
    static func itemFacts(_ entry: RegistroState.Entry, role: String, open: [RegistroState.Entry], facts: Facts) -> ItemFacts? {
        let item = entry.item
        if item.kind == .decided || (item.kind == .delivered && item.verified) { return nil }
        var f = facts.items[item.id] ?? ItemFacts()
        let step = next(entry)
        f.role = step ?? role
        if let held = f.role.flatMap({ facts.roles[$0] }) {
            f.paused = held.paused
            f.invokable = held.invokable
            f.budgetStop = held.budgetStop
            f.limitUntil = held.limitUntil
        }
        f.projectStopped = facts.stopped
        f.createdAt = entry.openedAt
        f.probed = item.kind == .problem && item.probeEvery != nil
        f.snoozedUntil = entry.snoozedUntil
        f.deadlineAt = entry.deadlineOutcome == nil ? item.deadline : nil
        // Given to a role, the next step is that role's: the question is no longer the person's.
        let persons = entry.givenTo == nil || step == nil
        switch item.kind {
        case .question where persons: f.questions += 1
        case .onlyYou, .roleProposal: f.approvals += persons ? 1 : 0
        case .readyToTry: f.reviewPending = true
        case .delivered: f.reviewPending = entry.givenTo != nil
        // The card is the wait, unless it is known that the window is open again.
        case .quotaExhausted: f.limitUntil = f.limitUntil ?? .distantFuture
        case .blocked:
            f.status = .blocked
            f.blockedAt = f.blockedAt ?? entry.openedAt
            block(entry, role: role, open: open, facts: facts, &f)
        // A problem of the director's own that is broken, while lampd wakes it with its digest: its move (G6).
        // Only what the digest carries (`RegistroDigest`, broken or can't tell): one that never showed wakes
        // nobody, and stays recovery's to take up (D333).
        case .problem where facts.directed && facts.director != nil && f.role == facts.director
            && [.broken, .cantTell].contains(entry.probe.phase(now: facts.now, every: item.probeEvery, closed: false)): f.reviewPending = true
        default: break
        }
        return f
    }

    /// Why it says it is blocked, against what can be looked at (E-R2): a reason with nothing
    /// behind it is no reason.
    static func block(_ entry: RegistroState.Entry, role: String, open: [RegistroState.Entry], facts: Facts, _ f: inout ItemFacts) {
        func mine(_ kinds: Set<ItemKind>) -> Bool {
            open.contains { $0.item.id != entry.item.id && kinds.contains($0.item.kind) && ($0.item.owner.role == role || $0.item.author == role) && !same($0.givenTo, role, in: $0.item.owner.project) }
        }
        if entry.givenTo == "you" { f.declaredForAnother = true }
        // A role's question is put to its director (`RegistroRouting`): the block is the question,
        // until the director has said something of it.
        if let director = facts.director, director != role, entry.directorNote == nil, entry.givenTo == nil {
            if entry.item.waiting == .question { f.questions += 1 }
            if entry.item.waiting == .approval { f.approvals += 1 }
        }
        switch entry.item.waiting {
        // With no reason of its own: with its director, or answered by it (D207).
        case nil: f.reviewPending = f.reviewPending || (facts.director != nil && facts.directed) || entry.directorNote != nil
        case .question?: f.questions += mine([.question, .onlyYou]) ? 1 : 0
        case .approval?: f.approvals += mine([.onlyYou, .roleProposal, .question]) ? 1 : 0
        case .review?: f.reviewPending = f.reviewPending || mine([.readyToTry]) || open.contains { $0.item.kind == .delivered && !$0.item.verified && $0.givenTo != nil && $0.item.owner.role == role }
        case .dependency?: break
        // What the store says of the account, the cap and the last run decides these.
        case .providerLimit?, .budget?, .userStop?: break
        // Only the person has one: the block itself is the question.
        case .credential?: f.credential = true
        }
    }

    static func judge(_ entry: RegistroState.Entry, _ own: ItemFacts, open: [RegistroState.Entry], facts: Facts) -> Verdict {
        var f = own
        if entry.item.kind == .blocked, entry.item.waiting == .dependency, let given = entry.givenTo, given != "you" {
            let other = Self.role(given, of: entry.item.owner.project)
            let from = assignee(entry) ?? other
            let chain = dependency(on: other, from: from, open: open, facts: facts)
            switch chain {
            case .waiting: f.blockers += 1
            case .violation:
                let plain = evaluate(f, now: facts.now)
                return plain.isViolation ? chain : plain
            default: break
            }
        }
        let verdict = evaluate(f, now: facts.now)
        // A run has it, and takes it up as it is: nothing is lifted before it does (D323).
        if case .violation(.blockedWithLiveRun, let run?, _) = verdict { return .liveRun(run) }
        // Delivered, with nobody to check it: its own name.
        if entry.item.kind == .delivered, verdict.why == .noPendingPath { return .violation(.inReviewWithoutActionPath) }
        return verdict
    }

    /// A role waits on `other`: fine while something of `other`'s runs, will run, or waits on
    /// somebody else; an absence when nothing will start it, or when the chain
    /// comes back round.
    static func dependency(on other: String, from role: String, open: [RegistroState.Entry], facts: Facts) -> Verdict {
        var seen: [String] = [role]
        var current = other
        for _ in 0..<maxHops {
            if current == "you" { return .waiting(.dependency) }
            if seen.contains(current) { return .violation(.waitingOnEachOther) }
            seen.append(current)
            if let held = facts.roles[current], !held.runs.isEmpty || held.pendingWakes > 0 { return .waiting(.dependency) }
            let theirs = open.filter { assignee($0) == current && $0.item.kind == .blocked }
            if let one = theirs.first(where: { $0.item.waiting == .dependency && $0.givenTo != nil }), let given = one.givenTo {
                current = given == "you" ? given : Self.role(given, of: one.item.owner.project)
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
        case .notApplicable: return what
        case .liveRun(let run): return "\(what): running (\(run))"
        case .intent(let intent): return "\(what): will start by itself (\(intent.rawValue))"
        case .waiting(let wait): return "\(what): waits on \(wait.rawValue)"
        case .settling: return "\(what): just written"
        case .violation(let why, let run, let stale):
            switch why {
            case .noPendingPath:
                if let other = entry.givenTo { return "\(what): waits on \(other), and nothing will start \(other)" }
                return "\(what): nothing is running, nothing will start, and nobody else holds the next step"
            case .unknownBlock:
                let for7 = stale ? ", for more than a week" : ""
                guard let reason = entry.item.waiting else { return "\(what): blocked\(for7), and nothing says why" }
                return "\(what): blocked\(for7), it says on \(reason.rawValue), and nothing here is that"
            case .recoveryBlock: return "\(what): blocked by what lampd did about it, and nobody has it\(stale ? ", for more than a week" : "")"
            case .blockedWithLiveRun: return "\(what): blocked, and \(run ?? "a run") of it is open"
            case .runOwnerGone: return "\(what): \(run ?? "its run") says it is going, and its process is gone"
            case .retryOffered: return "\(what): offers a Retry that only lampd can press"
            case .queuedRunStalled: return "\(what): \(run ?? "its run") is passed over while newer ones start"
            case .inReviewWithoutActionPath:
                return "\(what): delivered, not verified, and nothing will check it — give it a probe, a reviewer, or accept it"
            case .waitingOnEachOther: return "\(what): waits on \(entry.givenTo ?? "a role") that waits, in the end, on it"
            }
        }
    }

    /// The identity of a project's absences: one signal, whatever their number (D207).
    public static func key(_ project: String) -> String { "\(project):absence" }

    /// The one item a project's absences become: a problem, closed by its probe when there
    /// are none. It names the first three as they were; the project's team page lists them as
    /// they are now (D207).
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
