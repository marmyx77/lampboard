import Foundation

/// What an item's page draws and what can be done to it, worked out on the
/// machine that keeps it. It travels beside the row: a client that predates it
/// ignores it, and a row without it comes from a `lampd` that predates it.
public struct ItemFacts: Codable, Sendable, Hashable {

    /// The owner's conversation, as «Open session» reaches it.
    public struct Session: Codable, Sendable, Hashable {
        public var id: String
        public var live: Bool
        /// Where it started, when the machine knows: what taking it up again needs.
        public var folder: String?
        public var name: String?
        public init(id: String, live: Bool, folder: String? = nil, name: String? = nil) {
            self.id = id
            self.live = live
            self.folder = folder
            self.name = name
        }
    }

    /// The check of a problem or of a step: when it last ran, what it said,
    /// how often it runs, and what the person asked of it.
    public struct Check: Codable, Sendable, Hashable {
        public var last: Date?
        /// What the last run said; nil when it could not run, or never ran.
        public var ok: Bool?
        public var every: TimeInterval?
        /// Good runs in a row, and how many take the item away.
        public var good: Int
        public var needed: Int
        /// A command of the item's own, that «I did it» runs now.
        public var command: String?
        /// «I did it» said and not answered yet.
        public var asked: Date?
        public var notYet: Bool
        public var note: String?
        public init(last: Date? = nil, ok: Bool? = nil, every: TimeInterval? = nil, good: Int = 0, needed: Int = 0,
                    command: String? = nil, asked: Date? = nil, notYet: Bool = false, note: String? = nil) {
            self.last = last
            self.ok = ok
            self.every = every
            self.good = good
            self.needed = needed
            self.command = command
            self.asked = asked
            self.notYet = notYet
            self.note = note
        }
    }

    /// The frozen act, as its box shows it.
    public struct Act: Codable, Sendable, Hashable {
        public struct Part: Codable, Sendable, Hashable {
            /// `ActClass`'s label.
            public var kind: String
            public var text: String
            public init(kind: String, text: String) {
                self.kind = kind
                self.text = text
            }
        }
        public var kind: String
        public var hash: String
        public var parts: [Part]
        public var preconditions: [String]
        /// The reversible parts of a mixed act can keep the deadline alone.
        public var splits: Bool
        /// It runs by itself at the deadline: this project runs its proposals.
        public var runs: Bool
        /// The moment it does, counted from when the person saw it.
        public var due: Date?
    }

    public struct Proposal: Codable, Sendable, Hashable {
        public var name: String
        public var agent: String
        public var tokens: Int
        public var estimated: Int?
        public var reportsTo: String?
        public var why: String
    }

    public var openedAt: Date
    /// Who a role's blocked item went up to, and who has it now (T-C15); absent from an older `lampd`.
    public var passedUp: String?
    /// The manager it is with now, while it is passed up: who Waiting says it waits on (A-U13).
    public var passedTo: String?
    /// The role that watches this work, and the person's words for it (A-M15); absent when none does.
    public var watchedBy: String?
    public var watchWords: String?
    /// Filed by a watchdog's run (A-M15): Paperclip's «Watchdog» origin.
    public var byWatchdog: Bool?
    /// The stable name of who answers for it, and its short one.
    public var owner: String
    public var ownerName: String
    public var session: Session?
    /// Where the person's words go; absent from an older `lampd`.
    public var route: ItemRoute?
    /// How far the answer got, for a closed item.
    public var delivery: ItemDelivery?
    /// The agents it can be given to, on the machine that keeps it.
    public var give: [GiveTarget]?
    /// The verbs this machine takes on this item now (`RegistroAction.Verb`).
    public var verbs: [String]
    /// The author says the person has something to do (`RegistroItem.asksAHand`).
    public var hand: Bool
    public var why: String?
    public var step: String?
    public var link: ItemLink?
    public var ifNothing: String?
    public var check: Check?
    public var act: Act?
    /// What its deadline did: `DeadlineOutcome`.
    public var outcome: String?
    /// When it goes by itself: a role proposal's week.
    public var expires: Date?
    /// A message came into the conversation after it: its act does not run by itself.
    public var messageAt: Date?
    public var proposal: Proposal?
    public var intermittent: Bool?
    public var givenTo: String?
    public var givenNote: String?
    /// Closed: by what, the answer's words, whether the word alone closed it,
    /// and until when it can be undone.
    public var closedBy: String?
    public var answer: String?
    public var onWord: Bool?
    public var undoUntil: Date?
    public var timeline: [ItemLine]?
    /// The new Inbox's (docs/10).
    public var steps: [Step]?
    public var slots: [String]?
    public var estimate: Int?
    public var notBetween: ItemWindow?
    public var prior: ItemPrior?
    public var signals: [ItemSignal]?
    public var suggested: String?
    /// Who acts, as its writer said (`ItemActs`).
    public var acts: String?
    /// The items done in the same visit: told by either, none of them done.
    public var related: [String]?
    /// The addresses after `link`.
    public var links: [ItemLink]?
    /// What the visit is, by the other's id: «to Vercel».
    public var visit: [String: String]?
    public var closesWhen: String?
    /// The version of what it asks, and when that was asked (D200): an answer says
    /// which it read.
    public var version: Int?
    public var askedAt: Date?
    public var result: String?
    /// What made it done: `check`, `agent` (with its name: only its word),
    /// `person`, or `rule`. The four are never drawn alike.
    public var settled: Settled?
    public var format: [String]?
    /// Its source's own words, as they were filed.
    public var filed: String?
    public var thread: [Message]?
    public var trip: ItemTrip?
    /// The form it asks with (D237), when it is one.
    public var request: RequestFacts?
    /// Where it comes from (`AttentionSource`).
    public var source: String?
    /// Put away until it changes: when, and by whom.
    public var archivedAt: Date?
    public var archivedBy: String?
    /// Put away by an agent, or on its proposal (D420): why, in which run, by which road.
    public var archivedWhy: String?
    public var archivedRun: String?
    public var archivedHow: String?
    /// Never put away by itself; else when it will be.
    public var kept: Bool?
    public var archivesAt: Date?
    /// The last time anything that matters happened to it.
    public var changedAt: Date?
    /// Nothing new in it: why (`ItemStale`).
    public var stale: String?
    /// It changed while it was away.
    public var cameBackAt: Date?
    /// By when, who said it, and what an agent had said before the person.
    public var decideBy: ItemTriage?
    public var agentSaid: ItemTriage?
    public var seenAt: Date?
    public var unread: Bool?
    /// Why it cannot be withdrawn, and what to do instead.
    public var noWithdraw: String?
    /// Why a pending request is not withdrawn from a list: lampd says the same (`ItemDesk`).
    public static let requestWithdraw = "A request is taken back with Skip, and its reason: it goes for everyone."
    /// Of a blocked item: what it waits for (`WaitingReason`).
    public var waiting: String?
    /// Who has it now, by id (`holder` of a gift).
    public var holder: String?
    /// The tasks that wait on it, while it is open.
    public var holds: Int?
    /// Of lampd's card of what holds blocked work: the work it is about, by its Registro id.
    public var blocks: String?
    /// One obligation, one card (A-A22): on its lead, what comes with it; on the rest, the lead.
    public var obligation: ItemObligation?
    /// Why it is in front of whom (A-A07): `ItemAudience.Reason`, first match.
    public var whyYou: String?
    /// The role it is in front of first, as `project/role`, when that is not the person.
    public var audience: String?
    /// A card's words, its markdown taken away, at most 160 (A-A26).
    public var excerpt: String?
    /// The pictures that travel with it, by name, at most three (A-A26): `pictures`' names,
    /// for an app that reads no more than these.
    public var images: [String]?
    /// The pictures kept with it on its machine, oldest first, at most three (A-A26).
    public var pictures: [ItemFile]?
    /// How many there are, said only when more than `pictures` shows.
    public var pictureCount: Int?
    /// The task that waits on it, by id (A-U11).
    public var task: String?
    /// The person's word it comes from, by id (J4): their first task, or a proposal they made a
    /// task; what it made comes back to them to look at.
    public var fromYou: String?
    /// Its work's state and role, and what it made (A-A18, A-W02, A-W13): docs/10.
    public var review: ItemReview?
    /// The project's first conversation it is, by its task, while that waits on the person (J2):
    /// questions to answer or a proposal to choose on. Its row opens the conversation's page.
    public var interview: String?

    public struct Step: Codable, Sendable, Hashable {
        public var step: ItemStep
        /// Who ticked it; nil, not done.
        public var done: String?
    }

    public struct Settled: Codable, Sendable, Hashable {
        public var by: String
        public var name: String?
        public var at: Date
    }

    /// A message as a page draws it: one of the person's with its own stage.
    public struct Message: Codable, Sendable, Hashable {
        public var message: ItemMessage
        public var stage: String?
        public var why: String?
    }

    /// How many messages travel with an open or waiting item, and with a done one.
    public static let messagesOpen = 20, messagesDone = 4

    /// Why an answer that a newer question replaced is on no way.
    public static let standsNoMore = "It stands no more, and had not arrived."
    /// How much of its source's words travels.
    public static let filedKept = 400

    static let blockerPrefix = "attention:blocker:"

    static func blockerLeaf(_ identity: String) -> String? {
        identity.hasPrefix(blockerPrefix) ? String(identity.dropFirst(blockerPrefix.count)) : nil
    }

    /// «… holds 4 pieces of work»: the count lampd's own title says.
    static func blockerWeight(_ title: String) -> Int? {
        guard let range = title.range(of: #"holds (\d+) piece"#, options: .regularExpression) else { return nil }
        return Int(title[range].split(separator: " ")[1])
    }

    /// How long a decision can be undone after it is closed (§4.2).
    public static let undoWindow: TimeInterval = 7 * 24 * 3600
    /// How many lines travel with an open item, and with a closed one.
    public static let linesOpen = 20, linesClosed = 8
}

extension ItemFacts {

    static func of(_ entry: RegistroState.Entry, row: RegistroInbox.Row, _ context: RegistroInbox.Context, route: ItemRoute?, trip: ItemTrip?) -> ItemFacts {
        let item = entry.item
        let session = session(route)
        let verbs = Self.verbs(entry, row: row, session: session, context)
        let open = entry.isOpen
        var facts = ItemFacts(
            openedAt: entry.openedAt, owner: item.owner.role == nil && item.owner.chain.isEmpty ? item.author : ownerKey(item.owner),
            ownerName: route?.name ?? item.owner.role ?? (item.owner.chain.isEmpty ? item.author : item.owner.project),
            session: session, verbs: verbs.map(\.rawValue), hand: item.asksAHand)
        facts.route = route
        facts.delivery = row.delivery
        facts.trip = trip
        facts.request = context.request(entry)?.carried()
        facts.review = context.review(entry)
        if facts.review?.awaitsVerdict == true { facts.verbs += ItemReview.verbs.map(\.rawValue) }
        if facts.request?.state == RequestState.pending.rawValue, open { facts.verbs += [RegistroAction.Verb.respond, .skip, .dismiss].map(\.rawValue) }
        facts.version = entry.version
        // Who watches it, and where it comes from (A-M15).
        if let watch = context.watch(entry) { facts.watchedBy = watch.role; facts.watchWords = watch.words }
        facts.byWatchdog = item.source.via == "watchdog" ? true : nil
        // Each said only where it says something a reader could not work out: a line of the
        // Mac's link carries hundreds of rows.
        let source = AttentionSource.of(entry, request: facts.request?.kind)
        facts.source = source == AttentionSource.of(kind: item.kind, identity: nil, project: item.owner.project, request: facts.request?.kind) ? nil : source.rawValue
        facts.seenAt = entry.seenAt.flatMap { $0 < entry.cameBackAt ?? entry.openedAt ? nil : $0 }
        facts.unread = entry.markedUnread ? true : nil
        facts.changedAt = entry.changedAt == entry.openedAt ? nil : entry.changedAt
        facts.cameBackAt = entry.cameBackAt
        facts.archivedAt = entry.archive?.at
        facts.archivedBy = entry.archive?.by
        facts.archivedWhy = entry.archive?.why
        facts.archivedRun = entry.archive?.run
        facts.archivedHow = entry.archive?.how
        facts.kept = entry.keptAt == nil ? nil : true
        facts.archivesAt = entry.archivesAt.flatMap { context.now.timeIntervalSince(entry.changedAt) >= ItemArchive.agingAfter ? $0 : nil }
        facts.waiting = item.waiting?.rawValue
        facts.holder = entry.givenTo
        facts.decideBy = entry.triage.last
        if entry.triage.last?.isPersons == true { facts.agentSaid = entry.triage.last { !$0.isPersons } }
        if open {
            let owned = route.map { $0.kind != .none } ?? true
            // A decision's own time: its deadline, or a proposal's life (A-A05).
            let expires = item.deadline ?? (item.kind == .roleProposal ? entry.openedAt.addingTimeInterval(RegistroSweep.proposalLife) : nil)
            facts.stale = ItemStale.of(taskClosed: context.taskClosed(entry), createdAt: entry.askedAt, expires: expires,
                                       changedAt: entry.changedAt, owned: owned, now: context.now)?.rawValue
            facts.noWithdraw = entry.withdrawRefusal
            // A request is the engine's: Skip takes it back, never a Registro-only withdrawal.
            if facts.request?.state == RequestState.pending.rawValue {
                facts.verbs.removeAll { $0 == RegistroAction.Verb.withdraw.rawValue }
                facts.noWithdraw = ItemFacts.requestWithdraw
            }
            facts.holds = context.holds(entry) > 0 ? context.holds(entry) : nil
            // lampd's card of what holds blocked work (lane 8): which work, and how much it holds.
            if let leaf = item.identityKey.flatMap(Self.blockerLeaf) {
                facts.blocks = leaf
                facts.holds = Self.blockerWeight(item.title)
            }
        }
        facts.askedAt = entry.askedAt
        facts.estimate = item.estimate
        facts.notBetween = item.notBetween
        facts.signals = entry.signals.isEmpty ? nil : entry.signals
        let filed = SecretRedaction.diagnostic(item.source.text.trimmed)
        if !filed.isEmpty, filed != item.title, filed != item.detail, filed != PersonsWords.body(item) { facts.filed = filed.count > filedKept ? filed.prefix(filedKept) + "…" : filed }
        facts.settled = settled(entry, route: route)
        // What its agent said came of it; else what its turn ended on; else its last words.
        // Withdrawn by the person: what its agent said before is not what came of it.
        if facts.settled != nil, entry.closed?.reason != .withdrawn {
            facts.result = entry.result ?? entry.thread.last { $0.message.read == true }?.message.text
                ?? entry.thread.last { $0.message.by == "agent" }?.message.text
        }
        let done = row.place?.view == ItemPlace.View.done.rawValue
        facts.thread = messages(entry, route: route, trip: trip, last: done ? messagesDone : messagesOpen, now: context.now)
        // What it asked stays on a page whose words are still on their way.
        if open || !done {
            facts.steps = item.steps.map { steps in steps.enumerated().map { Step(step: $1, done: entry.ticks[$0]) } }
            facts.slots = item.slots
            facts.prior = item.prior
            facts.suggested = item.suggested
            facts.acts = item.acts
            facts.closesWhen = item.closesWhen
            facts.format = item.lacks
        }
        facts.intermittent = item.kind == .problem && entry.count > 1 ? true : nil
        let lines = entry.log.suffix(open ? linesOpen : linesClosed)
        facts.timeline = lines.isEmpty ? nil : Array(lines)
        if open {
            facts.why = item.why ?? (row.section == .needsYou ? ruleWhy(item) : nil)
            facts.step = item.step
            facts.link = item.link
            facts.links = item.links
            facts.ifNothing = item.ifNothing
            facts.give = verbs.contains(.give) ? GiveSuggestion.first(context.targets(item.owner.project), for: entry) : nil
            facts.check = check(entry)
            facts.act = item.act.map { act($0, entry, context) }
            facts.outcome = entry.deadlineOutcome?.rawValue
            if item.kind == .roleProposal, item.deadline == nil {
                facts.expires = entry.openedAt.addingTimeInterval(RegistroSweep.proposalLife)
            }
            facts.messageAt = entry.messageAt
            facts.proposal = item.proposal.map {
                Proposal(name: $0.name, agent: AgentChoice($0.agent).label, tokens: $0.tokens, estimated: $0.estimatedTokens,
                         reportsTo: $0.reportsTo, why: $0.why)
            }
        } else {
            facts.closedBy = entry.closedBy
            facts.answer = entry.answer.map { ItemLog.label($0, entry) }
            facts.onWord = entry.settledOnWord || (entry.closed?.reason == .done && entry.closedBy != nil && !entry.hasCheck) ? true : nil
            facts.link = item.link
        }
        if verbs.contains(.undo), entry.item.kind == .decided || entry.canReopen { facts.undoUntil = entry.closed.map { $0.at.addingTimeInterval(undoWindow) } }
        facts.givenTo = entry.givenTo.map { to in
            context.targets(item.owner.project).first { $0.id == to }?.name ?? GiveTarget.name(of: to)
        }
        if entry.givenTo != nil, !entry.gift.delivered {
            facts.givenNote = entry.gift.note ?? "waiting for its session to run"
        }
        return facts
    }

    /// Who or what made it done, or nil while nothing has.
    static func settled(_ entry: RegistroState.Entry, route: ItemRoute?) -> Settled? {
        guard !entry.isOpen, !entry.isPending, let closed = entry.closed else { return nil }
        func by(_ who: String, _ name: String? = nil) -> Settled { Settled(by: who, name: name, at: entry.settledAt ?? closed.at) }
        if closed.reason == .verified || closed.reason == .recovered { return by("check") }
        if entry.settledOnWord { return by("person") }
        if let agent = entry.settledBy { return by("agent", agent == "agent" ? entry.item.owner.role ?? route?.name ?? entry.item.owner.project : agent) }
        if closed.reason == .superseded { return by("agent", entry.closedBy == "agent" ? entry.item.owner.role : entry.closedBy) }
        switch ItemActor(entry.closedBy ?? "") {
        case .person: return by("person")
        case .agent(let name): return by("agent", name)
        case .commandLine: return by("person", "the command line")
        case .rule: return by("rule")
        }
    }

    static func messages(_ entry: RegistroState.Entry, route: ItemRoute?, trip: ItemTrip?, last: Int, now: Date) -> [Message]? {
        let words = entry.thread.suffix(last)
        guard !words.isEmpty else { return nil }
        let answer = entry.thread.last { $0.message.what == "answer" }?.message.id
        let gift = entry.giftWords.map { entry.thread[$0].message.id }
        return words.map { word in
            var message = word.message
            if message.text.count > ItemMessage.maxText { message.text = String(message.text.prefix(ItemMessage.maxText)) + "…" }
            // Said there, or carried with its answer: it has no way of its own.
            guard message.by == "you", message.what != "spoke", message.what != "files",
                  message.what != "stale", message.what != "late" else { return Message(message: message) }
            // The last answer's way is the item's; an earlier one was replaced.
            // One that stands no more keeps the stage it had.
            let way = message.what == "answer" && message.id == answer && entry.closed?.reason == .answered ? entry.delivery
                : message.id == gift ? entry.gift : word.way
            if way.dropped, !way.delivered, message.id != gift,
               message.what == ItemMessage.gift || message.what == "answer" && (entry.closed?.reason != .answered || message.id != answer) {
                return Message(message: message, stage: ItemTrip.Stage.sent.rawValue, why: standsNoMore)
            }
            if way.picked != nil { return Message(message: message, stage: ItemTrip.Stage.picked.rawValue) }
            let stand = ItemDelivery.waiting(way, since: message.at, route: route, now: now)
            switch stand.kind {
            case .delivered?: return Message(message: message, stage: ItemTrip.Stage.delivered.rawValue)
            case .stuck?: return Message(message: message, stage: ItemTrip.Stage.stuck.rawValue, why: stand.why)
            default: return Message(message: message, stage: ItemTrip.Stage.sent.rawValue, why: stand.why)
            }
        }
    }

    /// The route's conversation, as «Open session» reaches it.
    static func session(_ route: ItemRoute?) -> Session? {
        guard let route, let id = route.session else { return nil }
        return Session(id: id, live: route.kind == .live, folder: route.folder, name: route.kind == .live ? route.name : nil)
    }

    /// `project/role`, or the project with the head of its first id.
    static func ownerKey(_ owner: ItemOwner) -> String {
        if let role = owner.role { return "\(owner.project)/\(role)" }
        return owner.project + (owner.chain.first.map { "#" + $0.prefix(8) } ?? "")
    }

    /// Why it is the person's, when the author did not say: the rule's own words.
    static func ruleWhy(_ item: RegistroItem) -> String? {
        if let act = item.act, act.actClass.onlyYou { return "The rule calls it \(act.actClass.label): it never runs by default." }
        return nil
    }

    static func check(_ entry: RegistroState.Entry) -> Check? {
        guard entry.hasCheck || entry.item.kind == .problem else { return nil }
        let probe = entry.probe
        let problem = entry.item.kind == .problem
        return Check(last: probe.lastRun, ok: probe.lastRun == nil || probe.lastError != nil ? nil : probe.downSince == nil,
                     every: entry.item.probeEvery, good: problem ? probe.okStreak : 0, needed: problem ? ProbeTrack.watchRuns : 0,
                     command: entry.item.check, asked: entry.checkAskedAt, notYet: entry.notYet, note: entry.checkNote)
    }

    static func act(_ act: FrozenAct, _ entry: RegistroState.Entry, _ context: RegistroInbox.Context) -> Act {
        let parts = act.parts.map { part -> Act.Part in
            var text = part.summary
            if let command = part.command { text += ": \(command)" + (part.cwd.map { " in \($0)" } ?? "") }
            return Act.Part(kind: part.actClass.label, text: text)
        }
        let item = entry.item
        let runs = item.kind == .question && !RegistroRouting.isGesture(item) && item.recommended != nil && act.actClass == .reversible
            && !act.preconditions.isEmpty && context.runs.contains(item.owner.project) && entry.messageAt == nil
        let split = act.split()
        return Act(kind: act.actClass.label, hash: "sha:" + act.hash.prefix(5), parts: parts, preconditions: act.preconditions.map(\.summary),
                   splits: split.reversible != nil && split.rest != nil, runs: runs,
                   due: entry.deadlineOutcome == nil ? RegistroDeadline.due(entry) ?? item.deadline : nil)
    }

    /// The new Inbox's verbs on the item now.
    static func newVerbs(_ entry: RegistroState.Entry, row: RegistroInbox.Row) -> [RegistroAction.Verb] {
        var out: [RegistroAction.Verb] = [.say]
        let withAgent = entry.isPending
        if entry.isOpen {
            // A proposal's steps are the machine's, done on the yes.
            if entry.item.steps?.isEmpty == false, entry.item.proposal == nil { out.append(.tick) }
            if entry.snoozedUntil != nil { out.append(.wake) }
            if entry.item.kind != .problem || !entry.hasCheck { out.append(.close) }
            out.append(.join)
            out.append(entry.archive == nil ? .archive : .restore)
            if entry.keptAt == nil { out.append(.keep) }
            out += [.unread, .decideBy]
            if entry.withdrawRefusal == nil { out.append(.withdraw) }
        } else {
            if entry.closed?.reason == .answered, withAgent { out.append(.change) }
            if withAgent { out.append(.close) }
            if entry.canOpenAgain, !withAgent { out.append(.reopen) }
        }
        if withAgent { out.append(.retry) }
        return out
    }

    /// What this machine takes on the item now.
    static func verbs(_ entry: RegistroState.Entry, row: RegistroInbox.Row, session: Session?, _ context: RegistroInbox.Context)
        -> [RegistroAction.Verb] {
        let item = entry.item
        var out = newVerbs(entry, row: row)
        // Offered only where lampd sealed it, and where a press runs it (D346).
        if entry.isOpen, let step = CardStep.of(item), context.proven(item) {
            if step.runs { out.append(.step) }
            // «Drop it» beside the step of a run's card (mock 2).
            if step.drops { out.append(.drop) }
        }
        // An ask-first action is approved or declined, never done, given or answered in words (A-I30).
        if case .approve? = CardStep.of(item) {
            let undecided: Set<RegistroAction.Verb> = [.give, .done, .did, .answer, .snooze]
            out.removeAll { undecided.contains($0) }
            return out
        }
        let undoable = item.kind == .decided && session != nil
        switch row.section {
        case .needsYou where !entry.isOpen:
            // An answer that did not arrive: answered again, or put away.
            if entry.closed?.reason == .answered { out.append(.answer) }
            out.append(.clear)
        case .needsYou:
            out += [.answer, .done, .snooze]
            if item.options.isEmpty { out.append(.did) }
            if !context.targets(item.owner.project).isEmpty { out.append(.give) }
            if let act = item.act {
                let split = act.split()
                if split.reversible != nil, split.rest != nil { out.append(.split) }
                if entry.deadlineOutcome == .toCheck, act.actClass == .reversible { out.append(.run) }
            }
        case .broken:
            if item.asksAHand || item.check != nil { out += [.did, .snooze] }
            if !context.targets(item.owner.project).isEmpty { out.append(.give) }
        case .fyi:
            if undoable { out.append(.undo) }
            out.append(item.kind == .delivered && !item.verified ? .acceptUnverified : .clear)
        case .history:
            if undoable, let closed = entry.closed, closed.reason != .undone, context.now.timeIntervalSince(closed.at) <= undoWindow {
                out.append(.undo)
            } else if entry.canReopen, let closed = entry.closed, context.now.timeIntervalSince(closed.at) <= undoWindow {
                // Their word closed it, and they may take it back.
                out.append(.undo)
            }
        }
        return out
    }
}
