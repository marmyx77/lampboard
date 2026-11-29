import Foundation

/// The items as they stand, read from the events in order.
///
/// The rules that make the Inbox quiet without a cap (§3): the same identity is
/// one item with a counter, reopened within seven days of closing; the same
/// write twice is one write; a message in the conversation touches no item an
/// agent declared; a problem is closed by its probe, never by an agent's word.
public struct RegistroState: Sendable {

    public struct Entry: Sendable, Hashable {
        public var item: RegistroItem
        public var count = 1
        public var closed: (reason: CloseReason, at: Date)?
        public var snoozedUntil: Date?
        public var givenTo: String?
        public var seenAt: Date?
        public var deadlineOutcome: DeadlineOutcome?
        public var ownerGoneTo: String?
        public var directorNote: String?
        public var answer: String?
        /// The answer's trip to the agent that asked.
        public var delivery = AnswerDelivery()
        /// Given by the person to an agent: when, and the trip of it.
        public var givenAt: Date?
        public var gift = AnswerDelivery()
        /// A message came into the conversation since, bound to no item: said
        /// nowhere, and no act runs by itself after it.
        public var messageAt: Date?
        /// «I did it» said and its check not answered yet.
        public var checkAskedAt: Date?
        /// What its check said after «I did it»: not yet, or why it could not say.
        public var notYet = false
        public var checkNote: String?
        /// Which device closed it, or which rule.
        public var closedBy: String?
        /// Its frozen act ran: what closed it cannot be taken back.
        public var ran = false
        /// What happened to it, as the page's timeline shows it.
        public var log: [ItemLine] = []
        /// A problem's probe history.
        public var probe = ProbeTrack()
        /// When this identity last opened (a reopening restarts it).
        public var openedAt: Date

        public static func == (a: Entry, b: Entry) -> Bool {
            a.item == b.item && a.count == b.count && a.closed?.reason == b.closed?.reason && a.closed?.at == b.closed?.at
                && a.ran == b.ran && a.snoozedUntil == b.snoozedUntil && a.givenTo == b.givenTo
                && a.seenAt == b.seenAt && a.deadlineOutcome == b.deadlineOutcome && a.ownerGoneTo == b.ownerGoneTo
                && a.directorNote == b.directorNote && a.answer == b.answer && a.delivery == b.delivery && a.probe == b.probe
                && a.openedAt == b.openedAt && a.givenAt == b.givenAt && a.gift == b.gift && a.messageAt == b.messageAt
                && a.checkAskedAt == b.checkAskedAt && a.notYet == b.notYet && a.checkNote == b.checkNote
                && a.closedBy == b.closedBy && a.log == b.log
        }

        public func hash(into hasher: inout Hasher) { hasher.combine(item.id) }

        public var isOpen: Bool { closed == nil }

        /// Whether anything but a word can say it is done: its own check, or a
        /// problem's probe.
        public var hasCheck: Bool {
            item.check != nil || (item.kind == .problem && item.probeEvery != nil)
        }

        /// Closed on the person's word, which they may take back.
        public var canReopen: Bool { closed?.reason == .done && !ran }
    }

    /// An answer on its way into the asking agent's conversation: delivered
    /// once, a claim without its result never retried, failures counted.
    public struct AnswerDelivery: Sendable, Hashable {
        public var delivered = false
        /// Claimed and never settled: the send may or may not have happened.
        public var unknown = false
        public var failures = 0
        /// When it arrived.
        public var at: Date?
        /// The person looked at an answer that did not arrive and put it away.
        public var dropped = false
        /// What the last try said, when it did not deliver.
        public var note: String?
        public init() {}

        /// How many refusals before it is left.
        public static let maxFailures = 5

        mutating func take(_ outcome: DeliveryOutcome, _ detail: String?, at date: Date) {
            switch outcome {
            case .sending:
                unknown = true
                note = "Delivery not confirmed: check the conversation."
            case .delivered:
                delivered = true
                at = date
                unknown = false
                note = nil
            case .failed:
                unknown = false
                failures += 1
                note = detail
            }
        }
    }

    /// Items by id, in the order they were born.
    public private(set) var entries: [String: Entry] = [:]
    public private(set) var order: [String] = []
    private var byIdempotency: [String: String] = [:]
    /// What the first writing under each idempotency key asked.
    private var saidUnder: [String: String] = [:]
    private var byIdentity: [String: String] = [:]
    /// Lines skipped: unreadable, or about an item nobody wrote.
    public private(set) var skipped = 0

    /// How long after closing the same identity reopens the old item.
    public static let reopenWindow: TimeInterval = 7 * 24 * 3600
    /// How long an answer stands for the same question asked again.
    public static let answerWindow: TimeInterval = 14 * 24 * 3600

    /// Whether a question asked again gets the old answer instead of the
    /// person: only an asking agent that can read it back (`lampd item`, not
    /// the net or a block, which read nothing), and within two weeks (second
    /// review, finding 7).
    public static func answerStands(_ entry: Entry, again item: RegistroItem, at: Date) -> Bool {
        guard let closed = entry.closed, closed.reason == .answered,
              item.kind == .question || item.kind == .onlyYou,
              item.source.via != "net", item.source.via != "block",
              at.timeIntervalSince(closed.at) <= answerWindow else { return false }
        return true
    }

    public init() {}

    public init(events: [RegistroEvent]) {
        self.init()
        for event in events { apply(event) }
    }

    public subscript(id: String) -> Entry? { entries[id] }

    /// The item of this identity now, and what an idempotency key already wrote.
    public func current(identity key: String) -> Entry? { byIdentity[key].flatMap { entries[$0] } }
    public func written(under key: String) -> (entry: Entry, saying: String)? {
        guard let entry = byIdempotency[key].flatMap({ entries[$0] }), let saying = saidUnder[key] else { return nil }
        return (entry, saying)
    }

    public var all: [Entry] { order.compactMap { entries[$0] } }

    public mutating func apply(_ event: RegistroEvent) {
        let ids = subjects(event)
        let before = ids.map { entries[$0] }
        change(event)
        for (id, was) in zip(ids, before) {
            guard let now = entries[id] else { continue }
            let lines = ItemLog.lines(event, was: was, now: now)
            if !lines.isEmpty { entries[id]?.log = Array((now.log + lines).suffix(ItemLog.kept)) }
        }
    }

    /// The items an event may change, before it does.
    private func subjects(_ event: RegistroEvent) -> [String] {
        switch event.change {
        case .created(let item):
            if let key = item.idempotencyKey, byIdempotency[key] != nil { return [] }
            return [item.identityKey.flatMap { byIdentity[$0] } ?? item.id, item.id]
                .reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        case .probe(let key, _): return byIdentity[key].map { [$0] } ?? []
        case .answered(let id, _, _, _, _), .resolved(let id, _), .withdrawn(let id, _), .snoozed(let id, _), .given(let id, _),
             .seen(let id, _), .deadline(let id, _), .closed(let id, _, _), .directorNote(let id, _), .rescheduled(let id, _),
             .delivery(let id, _, _, _), .handed(let id, _, _, _), .did(let id, _), .checked(let id, _), .ran(let id, _, _, _),
             .split(let id, _), .reopened(let id, _):
            return [id]
        case .freeMessage, .relinked, .ownerGone: return order.filter { entries[$0]?.isOpen == true }
        }
    }

    private mutating func change(_ event: RegistroEvent) {
        let at = event.at
        switch event.change {
        case .created(let item):
            create(item, at: at)
        case .probe(let key, let ok):
            guard let id = byIdentity[key], var entry = entries[id], entry.item.kind == .problem else { skipped += 1; return }
            if entry.closed != nil {
                // A failure after the item closed is the same problem again.
                guard ok == false, at.timeIntervalSince(entry.closed!.at) <= Self.reopenWindow else { return }
                entry.closed = nil
                entry.count += 1
                entry.openedAt = at
                entry.probe = entry.probe.reopened(at: at)
                entry.closedBy = nil
                entry.givenTo = nil
                entry.givenAt = nil
                entry.gift = AnswerDelivery()
            }
            Self.probed(&entry, ok: ok, at: at)
            entries[id] = entry
        case .answered(let item, let option, let text, let seq, let device):
            update(item) { entry in
                // Open, or not arrived in its time, and not read before it changed (D206).
                guard entry.takesAnswer(seq: seq, at: at) else { return }
                entry.answer = option ?? text
                entry.closed = (.answered, at)
                entry.closedBy = device
                entry.delivery = AnswerDelivery()
            }
        case .freeMessage(let session):
            for id in order {
                guard var entry = entries[id], entry.isOpen, entry.openedAt <= at,
                      entry.item.kind == .question || entry.item.kind == .onlyYou,
                      entry.item.owner.chain.contains(session) else { continue }
                if entry.item.source.via == "net" {
                    // The net's question was the last words of a turn; what came
                    // into the conversation after it saw it there.
                    entry.closed = (.seenInConversation, at)
                } else {
                    entry.messageAt = at
                }
                entries[id] = entry
            }
        case .resolved(let item, _):
            update(item) { entry in
                if entry.isOpen, entry.item.kind != .problem { entry.closed = (.resolved, at) }
                // Settled by its agent after the answer: the answer was read.
                if entry.closed?.reason == .answered, !entry.delivery.delivered { entry.delivery.take(.delivered, nil, at: at) }
            }
        case .withdrawn(let item, let by):
            update(item) { if $0.isOpen, $0.item.kind != .problem { $0.closed = (.superseded, at); $0.closedBy = by } }
        case .snoozed(let item, let until):
            update(item) { $0.snoozedUntil = until }
        case .given(let item, let to):
            update(item) { entry in
                guard entry.isOpen else { return }
                entry.givenTo = to
                entry.givenAt = at
                entry.gift = AnswerDelivery()
            }
        case .seen(let item, _):
            update(item) { if $0.seenAt == nil { $0.seenAt = at } }
        case .deadline(let item, let outcome):
            update(item) { entry in
                entry.deadlineOutcome = outcome
                if outcome == .executed, entry.isOpen { entry.closed = (.expiredExecuted, at) }
            }
        case .closed(let item, let reason, let by):
            update(item) { entry in
                // A problem is never closed on a word: only the person clearing
                // it, or a rule's recovery, takes it away.
                if entry.item.kind == .problem, reason != .archived, reason != .recovered { return }
                // Put away by the person: an answer that did not arrive.
                if reason == .archived, Self.undelivered(entry) {
                    entry.delivery.dropped = true
                    return
                }
                guard entry.isOpen || (reason == .undone && entry.closed?.reason != .undone) else { return }
                entry.closed = (reason, at)
                entry.closedBy = by
                // An undo travels to the agent as an answer does.
                if reason == .undone { entry.delivery = AnswerDelivery() }
            }
        case .relinked(let from, let to):
            for id in order {
                guard var entry = entries[id], entry.item.owner.chain.last == from else { continue }
                entry.item.owner.chain.append(to)
                entries[id] = entry
            }
        case .ownerGone(let owner, let to):
            for id in order {
                // By its stable name, or by any of its conversation's ids: after
                // a rotation the live id is the one a caller knows.
                guard var entry = entries[id], entry.isOpen, Self.owned(entry.item, by: owner) else { continue }
                entry.ownerGoneTo = to
                entries[id] = entry
            }
        case .directorNote(let item, let text):
            update(item) { $0.directorNote = text }
        case .rescheduled(let item, let deadline):
            update(item) { entry in
                guard entry.isOpen else { return }
                entry.item.deadline = deadline
                entry.deadlineOutcome = nil
            }
        case .delivery(let item, _, let outcome, let detail):
            update(item) { $0.delivery.take(outcome, detail, at: at) }
        case .handed(let item, _, let outcome, let detail):
            update(item) { entry in
                entry.gift.take(outcome, detail, at: at)
                // It leaves the list when the agent's conversation has it, not
                // before. A problem stays: only its check takes it away (§3.3).
                if outcome == .delivered, entry.isOpen, entry.item.kind != .problem {
                    entry.closed = (.given, at)
                    entry.closedBy = "you"
                }
            }
        case .did(let item, let by):
            update(item) { entry in
                guard entry.isOpen else { return }
                if entry.hasCheck {
                    entry.checkAskedAt = at
                    entry.notYet = false
                    entry.checkNote = nil
                } else {
                    // Nothing checks it: the person's word closes it, and the
                    // page says it was their word.
                    entry.closed = (.done, at)
                    entry.closedBy = by
                }
            }
        case .checked(let item, let ok):
            update(item) { entry in
                guard entry.isOpen else { return }
                if entry.item.kind == .problem { return Self.probed(&entry, ok: ok, at: at) }
                Self.checkAnswered(&entry, ok: ok)
                if ok == true { entry.closed = (.verified, at); entry.closedBy = "its check" }
            }
        case .ran(let item, let by, let ok, let detail):
            update(item) { entry in
                guard entry.isOpen else { return }
                if ok { entry.closed = (.done, at); entry.closedBy = by; entry.ran = true } else { entry.checkNote = detail }
            }
        case .reopened(let item, _):
            update(item) { entry in
                guard entry.canReopen else { return }
                entry.closed = nil
                entry.closedBy = nil
                entry.checkAskedAt = nil
                entry.snoozedUntil = nil
            }
        case .split(let item, _):
            update(item) { entry in
                guard entry.isOpen, let keep = entry.item.act?.split().reversible else { return }
                entry.item.act = keep
                entry.deadlineOutcome = nil
                if entry.item.deadline.map({ $0 <= at }) ?? true { entry.item.deadline = at.addingTimeInterval(3600) }
            }
        }
    }

    /// One answer of a problem's check, from its probe or from «I did it».
    private static func probed(_ entry: inout Entry, ok: Bool?, at: Date) {
        entry.probe.record(ok: ok, at: at)
        checkAnswered(&entry, ok: ok)
        if ok == true, entry.probe.recovered(grace: ProbeTrack.grace) {
            entry.closed = (.recovered, at)
            entry.closedBy = "its check"
        }
    }

    private static func checkAnswered(_ entry: inout Entry, ok: Bool?) {
        guard entry.checkAskedAt != nil else { return }
        entry.checkAskedAt = nil
        entry.notYet = ok == false
        entry.checkNote = ok == nil ? "The check could not run." : nil
    }

    /// Whether `owner` names this item's owner: by its stable name, or by any of
    /// its conversation's ids — after a rotation the live id is the one a caller knows.
    public static func owned(_ item: RegistroItem, by owner: String) -> Bool {
        item.owner.key == owner || item.owner.chain.contains { "\(item.owner.project)#\($0)" == owner }
    }

    private mutating func create(_ item: RegistroItem, at: Date) {
        if let key = item.idempotencyKey {
            if byIdempotency[key] != nil { return }
            saidUnder[key] = item.saying
        }
        if let key = item.identityKey, let id = byIdentity[key], var entry = entries[id] {
            // Words already read, by another road or a later reading: nothing is asked.
            if Self.readAgain(entry, item, at: at) { return }
            if entry.isOpen {
                entry.count += 1
                // Told again with more for the page: a step, a link, a reason.
                entry.item.gesture = entry.item.gesture || item.gesture
                entry.item.why = item.why ?? entry.item.why
                entry.item.step = item.step ?? entry.item.step
                entry.item.check = item.check ?? entry.item.check
                entry.item.link = item.link ?? entry.item.link
                entry.item.ifNothing = item.ifNothing ?? entry.item.ifNothing
            } else if Self.answerStands(entry, again: item, at: at) {
                // Asked again after the person answered: not asked again — the
                // answer stands, and the agent reads it (§3.5, P16).
                entry.count += 1
            } else if at.timeIntervalSince(entry.closed!.at) <= Self.reopenWindow, !Self.owedElsewhere(entry, item) {
                // The same thing again, a new episode: what the person did to
                // the last one does not carry over (review, finding 8).
                entry.closed = nil
                entry.count += 1
                entry.openedAt = at
                entry.ran = false
                entry.deadlineOutcome = nil
                entry.seenAt = nil
                entry.snoozedUntil = nil
                entry.answer = nil
                entry.delivery = AnswerDelivery()
                entry.givenTo = nil
                entry.givenAt = nil
                entry.gift = AnswerDelivery()
                entry.messageAt = nil
                entry.checkAskedAt = nil
                entry.notYet = false
                entry.checkNote = nil
                entry.closedBy = nil
                entry.directorNote = nil
                entry.ownerGoneTo = nil
                entry.item.deadline = item.deadline
                entry.item.act = item.act
                entry.item.options = item.options
                entry.item.seq = item.seq
                entry.item.createdAt = item.createdAt
                entry.item.title = item.title
                entry.item.detail = item.detail
                entry.item.owner = item.owner
                entry.item.source = item.source
                // The page's words are those of the episode that is open now.
                entry.item.why = item.why
                entry.item.step = item.step
                entry.item.check = item.check
                entry.item.link = item.link
                entry.item.ifNothing = item.ifNothing
                if item.kind == .problem { entry.probe = entry.probe.reopened(at: at) }
            } else {
                byIdentity[key] = nil
                insert(item, at: at)
                return
            }
            entries[id] = entry
            if let ikey = item.idempotencyKey { byIdempotency[ikey] = id }
            return
        }
        insert(item, at: at)
    }

    private mutating func insert(_ item: RegistroItem, at: Date) {
        guard entries[item.id] == nil else { skipped += 1; return }
        var entry = Entry(item: item, openedAt: at)
        if item.kind == .problem { entry.probe.downSince = at }
        entries[item.id] = entry
        order.append(item.id)
        if let key = item.idempotencyKey { byIdempotency[key] = item.id }
        if let key = item.identityKey { byIdentity[key] = item.id }
    }

    private mutating func update(_ id: String, _ change: (inout Entry) -> Void) {
        guard var entry = entries[id] else { skipped += 1; return }
        change(&entry)
        entries[id] = entry
    }
}

/// A problem's probe runs, enough to say its phase at any moment.
public struct ProbeTrack: Sendable, Hashable {
    /// Silent checking before a failure shows (§3.3).
    public static let grace: TimeInterval = 15 * 60
    /// Probe runs that must pass in a row before Back becomes History.
    public static let watchRuns = 2
    /// Down more than this share of a window is Broken even when no episode
    /// outlasts the grace (I2).
    public static let flapShare = 0.2
    public static let flapWindow: TimeInterval = 2 * 3600

    public var downSince: Date?
    public var confirmedBroken = false
    public var okStreak = 0
    public var lastRun: Date?
    public var lastError: Date?
    /// Past down episodes, for the flapping rule and «intermittent».
    public var episodes: [Episode] = []

    public struct Episode: Sendable, Hashable {
        public var start: Date
        public var end: Date
    }

    public init() {}

    /// The same problem again: a new episode starts, the past ones stay, so
    /// that drops shorter than the grace still add up (I2).
    func reopened(at: Date) -> ProbeTrack {
        var next = ProbeTrack()
        next.episodes = episodes
        next.downSince = at
        return next
    }

    mutating func record(ok: Bool?, at: Date) {
        lastRun = at
        guard let ok else { lastError = at; return }
        lastError = nil
        if ok {
            if let since = downSince {
                episodes.append(Episode(start: since, end: at))
                if at.timeIntervalSince(since) >= Self.grace { confirmedBroken = true }
                downSince = nil
            }
            okStreak += 1
        } else {
            okStreak = 0
            if downSince == nil { downSince = at }
            if let since = downSince, at.timeIntervalSince(since) >= Self.grace { confirmedBroken = true }
            if flapping(now: at) { confirmedBroken = true }
        }
    }

    /// A probe passed and the item may leave: either it never showed (still
    /// inside the grace, not flapping) or it passed `watchRuns` in a row after
    /// showing.
    func recovered(grace: TimeInterval) -> Bool {
        guard downSince == nil else { return false }
        if !confirmedBroken && !flapping(now: lastRun ?? .distantPast) { return true }
        return okStreak >= Self.watchRuns
    }

    /// Down time in the last window, as a share of it.
    public func downShare(now: Date) -> Double {
        let from = now.addingTimeInterval(-Self.flapWindow)
        var down: TimeInterval = 0
        for episode in episodes where episode.end > from {
            down += episode.end.timeIntervalSince(max(episode.start, from))
        }
        if let since = downSince { down += now.timeIntervalSince(max(since, from)) }
        return down / Self.flapWindow
    }

    public func flapping(now: Date) -> Bool { downShare(now: now) > Self.flapShare }

    /// The phase at `now`, given how often the probe should run.
    public func phase(now: Date, every: TimeInterval?, closed: Bool) -> ProblemPhase {
        if closed { return .history }
        if lastError != nil { return .cantTell }
        if let every, let last = lastRun ?? downSince, now.timeIntervalSince(last) > every + max(60, every * 0.5) {
            return .cantTell
        }
        if let since = downSince {
            if confirmedBroken || now.timeIntervalSince(since) >= Self.grace || flapping(now: now) { return .broken }
            return .checking
        }
        return confirmedBroken || flapping(now: now) ? .back : .checking
    }
}
