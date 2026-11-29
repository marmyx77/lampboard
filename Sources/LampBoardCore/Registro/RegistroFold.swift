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
        /// Its conversation; each message of the person's with its own trip.
        public var thread: [Word] = []
        /// Settled by its agent after the person's words, and what came of it.
        public var settledAt: Date?
        public var result: String?
        public var settledOnWord = false
        /// Who settled it, when it was an agent's word.
        public var settledBy: String?
        /// The last words on it are the person's: answered, written to, given or
        /// undone since the last time it was asked. An agent's reply asks nothing;
        /// `say --back`, or the item asked again, does.
        public var personSpokeLast = false
        /// What it asks, as it was last asked.
        public var asked: ItemAsked
        /// The version of it, and when it was asked; what the ones before offered.
        public var version = 1
        public var askedAt: Date
        public var before: [Asked] = []
        /// When an agent last wrote here.
        public var wroteBackAt: Date?
        /// Steps done, by place: who ticked each.
        public var ticks: [Int: String] = [:]
        /// Sent to somebody else by the person, when it did not arrive.
        public var redirect: String?
        public var signals: [ItemSignal] = []
        /// The item it was joined to.
        public var joinedTo: String?
        /// What happened to it, as the page's timeline shows it.
        public var log: [ItemLine] = []
        /// A problem's probe history.
        public var probe = ProbeTrack()
        /// When this identity last opened (a reopening restarts it).
        public var openedAt: Date
        /// Put away until it changes (D350); the snooze ends the same way.
        public var archive: ItemArchive?
        public var snoozePrint: String?
        /// It changed while it was away, and is back since.
        public var cameBackAt: Date?
        public var keptAt: Date?
        /// By when it is to be decided: who said it, the last one standing.
        public var triage: [ItemTriage] = []
        public var markedUnread = false

        public static func == (a: Entry, b: Entry) -> Bool {
            a.item == b.item && a.count == b.count && a.closed?.reason == b.closed?.reason && a.closed?.at == b.closed?.at
                && a.ran == b.ran && a.snoozedUntil == b.snoozedUntil && a.givenTo == b.givenTo
                && a.seenAt == b.seenAt && a.deadlineOutcome == b.deadlineOutcome && a.ownerGoneTo == b.ownerGoneTo
                && a.directorNote == b.directorNote && a.answer == b.answer && a.delivery == b.delivery && a.probe == b.probe
                && a.openedAt == b.openedAt && a.givenAt == b.givenAt && a.gift == b.gift && a.messageAt == b.messageAt
                && a.checkAskedAt == b.checkAskedAt && a.notYet == b.notYet && a.checkNote == b.checkNote
                && a.closedBy == b.closedBy && a.settledOnWord == b.settledOnWord && a.settledBy == b.settledBy
                && a.personSpokeLast == b.personSpokeLast && a.asked == b.asked && a.version == b.version && a.log == b.log && a.thread == b.thread && a.settledAt == b.settledAt
                && a.result == b.result && a.wroteBackAt == b.wroteBackAt && a.ticks == b.ticks && a.redirect == b.redirect
                && a.signals == b.signals && a.joinedTo == b.joinedTo
                && a.archive == b.archive && a.snoozePrint == b.snoozePrint && a.cameBackAt == b.cameBackAt && a.keptAt == b.keptAt
                && a.triage == b.triage && a.markedUnread == b.markedUnread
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

        /// Closed in any way that can be opened again: not a problem, which its
        /// check opens, nor what ran, nor an undo, which is already somebody's work.
        public var canOpenAgain: Bool {
            guard let reason = closed?.reason, item.kind != .problem, !ran, joinedTo == nil else { return false }
            return reason != .expiredExecuted && reason != .undone
        }

        /// The person's last message, answer aside, when it is the last of their words.
        public var lastWord: Word? {
            guard let word = thread.last(where: { $0.message.by == "you" && $0.message.what == nil }), word.message.at >= openedAt else { return nil }
            let later = [answerAt, givenAt].compactMap { $0 }.max()
            return later.map { word.message.at > $0 } ?? true ? word : nil
        }

        /// When the person answered or undid it, while that stands.
        var answerAt: Date? { closed.flatMap { $0.reason == .answered || $0.reason == .undone ? $0.at : nil } }

        /// The person's last words are with an agent: it has not answered them back,
        /// and nothing has settled them.
        public var isWithAgent: Bool {
            guard settledAt == nil, let since = wordAt, way?.dropped != true else { return false }
            if let closed, ![.answered, .undone, .given].contains(closed.reason) { return false }
            // The net's closing words do not answer: only `lampd item say` does.
            return wroteBackAt.map { $0 < since } ?? true
        }

        /// Something of the person's waits on an agent: their last words not answered
        /// back, or an answer, a gift or an undo that nothing has settled. An agent's
        /// reply does not settle one: only its resolve, a check, or the person.
        public var isPending: Bool {
            guard let closed else { return isWithAgent }
            return [.answered, .undone, .given].contains(closed.reason) && settledAt == nil && way?.dropped != true
        }

        /// Why an agent may not settle it now, in words, or nil (D198).
        public var settleRefusal: String? {
            if item.kind == .problem { return "its check closes it, not a word" }
            if closed != nil, !isPending { return "it is closed already" }
            return personSpokeLast ? nil : "the person has said nothing since it was asked: take your own question back with item withdraw"
        }

        /// The way of the person's last words, and when they were said.
        public var way: AnswerDelivery? {
            if let word = lastWord { return word.way }
            if let answerAt, givenAt.map({ $0 <= answerAt }) ?? true { return delivery }
            return givenTo == nil || givenTo == "you" ? nil : gift
        }
        public var wordAt: Date? {
            if let word = lastWord { return word.message.at }
            if let answerAt, givenAt.map({ $0 <= answerAt }) ?? true { return answerAt }
            return givenTo == nil || givenTo == "you" ? nil : givenAt
        }
    }

    /// A message of an item's conversation, and how far it got when it is the person's.
    public struct Word: Sendable, Hashable {
        public var message: ItemMessage
        public var way = AnswerDelivery()
        public init(_ message: ItemMessage) { self.message = message }
    }

    /// An answer on its way into the asking agent's conversation: delivered
    /// once, a claim without its result never retried, failures counted.
    public struct AnswerDelivery: Sendable, Hashable {
        public var delivered = false
        /// Claimed and never settled: the send may or may not have happened.
        public var unknown = false
        public var failures = 0
        /// When it arrived, and in which conversation.
        public var at: Date?
        public var session: String?
        /// Sent again by the person from then: its patience starts over.
        public var from: Date?
        /// When the agent was seen at work after it.
        public var picked: Date?
        /// The agent was reminded, once.
        public var nudged: Date?
        /// The person looked at an answer that did not arrive and put it away.
        public var dropped = false
        /// What the last try said, when it did not deliver.
        public var note: String?
        public init() {}

        /// How many refusals before it is left.
        public static let maxFailures = 5

        mutating func take(_ outcome: DeliveryOutcome, _ detail: String?, at date: Date, session: String? = nil) {
            switch outcome {
            case .sending:
                unknown = true
                note = "Delivery not confirmed: check the conversation."
            case .delivered:
                delivered = true
                at = date
                self.session = session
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
              at.timeIntervalSince(closed.at) <= answerWindow, !entry.askedAnew(by: item, at: at) else { return false }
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
        let ids = touched(by: event)
        let before = ids.map { entries[$0] }
        change(event)
        for (id, was) in zip(ids, before) {
            guard var now = entries[id] else { continue }
            if now.archive != nil || now.snoozePrint != nil {
                now.comeBack(at: event.at)
                entries[id] = now
            }
            let lines = ItemLog.lines(event, was: was, now: now)
            if !lines.isEmpty { entries[id]?.log = Array((now.log + lines).suffix(ItemLog.kept)) }
        }
    }

    /// The items an event may change, before it does.
    func touched(by event: RegistroEvent) -> [String] {
        switch event.change {
        case .created(let item):
            if let key = item.idempotencyKey, byIdempotency[key] != nil { return [] }
            return [item.identityKey.flatMap { byIdentity[$0] } ?? item.id, item.id]
                .reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        case .probe(let key, _): return byIdentity[key].map { [$0] } ?? []
        case .answered(let id, _, _, _, _, _), .resolved(let id, _, _), .withdrawn(let id, _), .snoozed(let id, _), .given(let id, _),
             .seen(let id, _), .deadline(let id, _), .closed(let id, _, _), .directorNote(let id, _), .rescheduled(let id, _),
             .delivery(let id, _, _, _), .handed(let id, _, _, _), .did(let id, _), .checked(let id, _), .ran(let id, _, _, _),
             .split(let id, _), .reopened(let id, _),
             .said(let id, _, _), .carried(let id, _, _, _, _), .picked(let id, _), .nudged(let id, _), .settled(let id, _), .ticked(let id, _, _, _), .woken(let id, _),
             .changed(let id, _), .retried(let id, _, _), .spoke(let id, _), .archived(let id, _), .restored(let id, _), .kept(let id, _),
             .triaged(let id, _, _), .unread(let id, _):
            return [id]
        case .joined(let id, let into, _): return [id, into]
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
            if let into = joined(entry) {
                // The same cause: the item it was joined to is the one that is open.
                if ok == false { update(into) { Self.signal(&$0, entry.item, at: at) } }
                return
            }
            if entry.closed != nil {
                // A failure after the item closed is the same problem again.
                guard ok == false, at.timeIntervalSince(entry.closed!.at) <= Self.reopenWindow else { return }
                entry.closed = nil
                entry.count += 1
                entry.openedAt = at
                entry.probe = entry.probe.reopened(at: at)
                entry.closedBy = nil
                entry.freezeGift()
                entry.givenTo = nil
                entry.givenAt = nil
                entry.gift = AnswerDelivery()
            }
            Self.probed(&entry, ok: ok, at: at)
            entries[id] = entry
        case .answered(let item, let option, let text, let seq, let device, let version):
            update(item) { entry in
                // Open, or not arrived in its time, and not read before it changed (D206).
                guard entry.takesAnswer(seq: seq, at: at) else { return }
                // To an older version of what it asks: kept, and not an answer (D200).
                if entry.stale(option: option, version: version) != nil {
                    let words = entry.stale(option: option, text: text, version: version, at: at, device: device)
                    if !entry.thread.contains(where: { $0.message.what == "stale" && $0.message.text == words.text && $0.message.version == words.version }) {
                        entry.thread.append(Word(words))
                    }
                    return
                }
                let option = entry.read(option: option, version: version).option
                entry.answer = option ?? text
                entry.closed = (.answered, at)
                entry.closedBy = device
                entry.delivery = AnswerDelivery()
                entry.settledAt = nil
                entry.personSpokeLast = true
                entry.thread.append(Word(ItemMessage(id: "answer-\(entry.thread.count)", by: "you", text: ItemLog.label(option ?? text ?? "", entry),
                                                     at: at, device: device, what: "answer", version: entry.version > 1 ? entry.version : nil)))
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
        case .resolved(let item, let by, let result):
            update(item) { entry in
                guard entry.item.kind != .problem else { return }
                // Settled by its agent after the answer: the answer was read.
                if entry.closed?.reason == .answered, !entry.delivery.delivered { entry.delivery.take(.delivered, nil, at: at) }
                guard entry.isOpen || entry.isPending else { return }
                if entry.isOpen { entry.closed = (.resolved, at) }
                entry.settledAt = at
                entry.settledBy = by
                entry.result = result
                entry.personSpokeLast = false
            }
        case .withdrawn(let item, let by):
            update(item) { if $0.isOpen, $0.item.kind != .problem { $0.closed = (.superseded, at); $0.closedBy = by } }
        case .snoozed(let item, let until):
            update(item) { entry in
                entry.snoozedUntil = until
                entry.snoozePrint = entry.fingerprint
                entry.archive = nil
            }
        case .archived(let item, let by):
            update(item) { entry in
                guard entry.isOpen, entry.archive == nil else { return }
                entry.archive = ItemArchive(at: at, by: by, print: entry.fingerprint)
                entry.snoozedUntil = nil
                entry.snoozePrint = nil
                entry.markedUnread = false
            }
        case .restored(let item, _):
            update(item) { entry in
                guard entry.archive != nil else { return }
                entry.archive = nil
                entry.cameBackAt = at
            }
        case .kept(let item, _):
            update(item) { entry in
                guard entry.isOpen else { return }
                entry.keptAt = at
            }
        case .triaged(let item, let decideBy, let by):
            update(item) { entry in
                let said = ItemTriage(by: decideBy, at: at, who: by)
                // The person's stands: an agent's after it is in the history, under it.
                if !said.isPersons, let last = entry.triage.last, last.isPersons { entry.triage.insert(said, at: entry.triage.count - 1) }
                else { entry.triage.append(said) }
                entry.triage = Array(entry.triage.suffix(ItemTriage.kept))
            }
        case .unread(let item, _):
            update(item) { $0.markedUnread = true }
        case .given(let item, let to):
            update(item) { entry in
                guard entry.isOpen else { return }
                entry.freezeGift()
                entry.givenTo = to
                entry.givenAt = at
                entry.personSpokeLast = to != "you"
                entry.gift = AnswerDelivery()
            }
        case .seen(let item, _):
            update(item) { entry in
                if entry.seenAt == nil { entry.seenAt = at }
                entry.markedUnread = false
            }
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
                if reason == .undone { entry.delivery = AnswerDelivery(); entry.personSpokeLast = true }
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
        case .delivery(let item, let session, let outcome, let detail):
            update(item) { entry in
                // Of an answer that no longer stands: its own stage, in the conversation.
                if entry.isOpen, let i = entry.thread.lastIndex(where: { $0.message.what == "answer" }) {
                    entry.thread[i].way.take(outcome, detail, at: at, session: session)
                } else {
                    entry.delivery.take(outcome, detail, at: at, session: session)
                }
            }
        case .handed(let item, let session, let outcome, let detail):
            update(item) { entry in
                entry.gift.take(outcome, detail, at: at, session: session)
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
                guard entry.canOpenAgain else { return }
                Self.open(&entry, at: at)
            }
        case .changed(let item, _):
            update(item) { entry in
                guard entry.closed?.reason == .answered else { return }
                Self.open(&entry, at: at)
            }
        case .said(let item, let message, let back):
            update(item) { entry in
                guard !entry.thread.contains(where: { $0.message.id == message.id }) else { return }
                entry.thread.append(Word(message))
                // What came too late is only there to be read.
                if message.by == "you", message.what != "late" {
                    // Their words on a done item open it again.
                    if message.what == nil, entry.canOpenAgain { Self.open(&entry, at: at) }
                    entry.settledAt = nil
                    entry.settledBy = nil
                    if message.what == nil {
                        entry.personSpokeLast = true
                        // Their words hold what would run at its deadline, as an answer does.
                        entry.messageAt = at
                    }
                } else if message.by == "agent", message.read != true {
                    entry.wroteBackAt = at
                    if back == true {
                        if entry.canOpenAgain { Self.open(&entry, at: at) }
                        entry.personSpokeLast = false
                    }
                }
            }
        case .spoke(let item, let device):
            update(item) { entry in
                // It closes nothing, opens nothing and travels nowhere: it was said there.
                guard entry.isOpen || entry.isPending else { return }
                entry.personSpokeLast = true
                entry.messageAt = at
                guard entry.thread.last?.message.what != "spoke" else { return }
                entry.thread.append(Word(ItemMessage(id: "spoke-\(entry.thread.count)", by: "you", text: ItemMessage.spokeText,
                                                     at: at, device: device, what: "spoke")))
            }
        case .carried(let item, let message, let session, let outcome, let detail):
            update(item) { entry in
                guard let i = entry.thread.firstIndex(where: { $0.message.id == message }) else { return }
                entry.thread[i].way.take(outcome, detail, at: at, session: session)
            }
        case .picked(let item, _):
            update(item) { entry in
                if let word = entry.lastWord, let i = entry.thread.firstIndex(of: word) { entry.thread[i].way.picked = entry.thread[i].way.picked ?? at }
                else if entry.answerAt != nil { entry.delivery.picked = entry.delivery.picked ?? at }
                else { entry.gift.picked = entry.gift.picked ?? at }
            }
        case .nudged(let item, _):
            update(item) { entry in
                if let word = entry.lastWord, let i = entry.thread.firstIndex(of: word) { entry.thread[i].way.nudged = entry.thread[i].way.nudged ?? at }
                else if entry.answerAt != nil { entry.delivery.nudged = entry.delivery.nudged ?? at }
                else { entry.gift.nudged = entry.gift.nudged ?? at }
            }
        case .settled(let item, let by):
            update(item) { entry in
                // A problem leaves by its check, or by nothing but the word when nothing checks it.
                if entry.isOpen {
                    guard entry.item.kind != .problem || !entry.hasCheck else { return }
                    entry.closed = (.done, at)
                } else {
                    guard entry.settledAt == nil else { return }
                    entry.settledOnWord = true
                }
                if entry.closedBy == nil { entry.closedBy = by }
                entry.settledAt = at
            }
        case .ticked(let item, let step, let on, let by):
            update(item) { entry in
                guard entry.item.steps?.indices.contains(step) == true else { return }
                entry.ticks[step] = on ? by : nil
            }
        case .woken(let item, _):
            update(item) { $0.snoozedUntil = nil; $0.snoozePrint = nil }
        case .retried(let item, let to, _):
            update(item) { entry in
                if let to { entry.redirect = to }
                // Not arrived, sent again; arrived and with no word back, asked again.
                guard entry.isPending else { return }
                var again = AnswerDelivery()
                again.from = at
                if let word = entry.lastWord, let i = entry.thread.firstIndex(of: word) {
                    entry.thread[i].way = again
                } else if entry.answerAt != nil {
                    entry.delivery = again
                } else {
                    if let to { entry.givenTo = to }
                    entry.gift = again
                }
            }
        case .joined(let item, let into, let by):
            guard item != into, var entry = entries[item], var other = entries[into], entry.isOpen, other.isOpen else { skipped += 1; return }
            entry.closed = (.superseded, at)
            entry.closedBy = by
            entry.joinedTo = into
            entries[item] = entry
            Self.signal(&other, entry.item, count: entry.count, at: at)
            for mark in entry.signals where !other.signals.contains(where: { $0.identity == mark.identity }) { other.signals.append(mark) }
            entries[into] = other
        case .split(let item, _):
            update(item) { entry in
                guard entry.isOpen, let keep = entry.item.act?.split().reversible else { return }
                entry.item.act = keep
                entry.deadlineOutcome = nil
                if entry.item.deadline.map({ $0 <= at }) ?? true { entry.item.deadline = at.addingTimeInterval(3600) }
            }
        }
    }

    /// Open again, as it was asked: what the person did to it before stays in its
    /// conversation, not in its state. Nothing runs by itself on what was closed once.
    private static func open(_ entry: inout Entry, at: Date) {
        entry.messageAt = at
        entry.freezeAnswer()
        entry.freezeGift()
        entry.closed = nil
        entry.closedBy = nil
        entry.checkAskedAt = nil
        entry.snoozedUntil = nil
        entry.archive = nil
        entry.snoozePrint = nil
        entry.answer = nil
        entry.delivery = AnswerDelivery()
        entry.settledAt = nil
        entry.settledOnWord = false
        entry.settledBy = nil
        entry.result = nil
        entry.personSpokeLast = false
        entry.givenTo = nil
        entry.givenAt = nil
        entry.gift = AnswerDelivery()
    }

    private static func signal(_ entry: inout Entry, _ item: RegistroItem, count: Int = 1, at: Date) {
        let identity = item.identityKey ?? item.id
        if let i = entry.signals.firstIndex(where: { $0.identity == identity }) {
            entry.signals[i].count += 1
            entry.signals[i].last = at
        } else {
            entry.signals.append(ItemSignal(identity: identity, title: item.title, count: count, last: at))
        }
    }

    /// The open item a closed one was joined to.
    private func joined(_ entry: Entry) -> String? {
        guard let into = entry.joinedTo, entries[into]?.isOpen == true else { return nil }
        return into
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
            if let into = joined(entry) {
                update(into) { Self.signal(&$0, item, at: at) }
                if let ikey = item.idempotencyKey { byIdempotency[ikey] = id }
                return
            }
            entry.joinedTo = nil
            if entry.isOpen {
                entry.count += 1
                // Asked again only when what it asks changed: the same words from a
                // check that runs every hour ask nothing new.
                if entry.asked.changed(by: item) {
                    entry.personSpokeLast = false
                    if item.steps != nil, entry.asked.steps != ItemAsked(item).steps { entry.ticks = [:] }
                    // Put off, and it asks something else now: in front of the person again (D206).
                    if item.edition != nil, entry.asked.shapeChanged(by: item) { entry.snoozedUntil = nil }
                    if item.edition != nil { entry.ask(item, at: at) }
                }
                entry.asked = entry.asked.told(item)
                // Told again with more for the page: a step, a link, a reason.
                entry.item.gesture = entry.item.gesture || item.gesture
                entry.item.why = item.why ?? entry.item.why
                entry.item.step = item.step ?? entry.item.step
                entry.item.check = item.check ?? entry.item.check
                entry.item.link = item.link ?? entry.item.link
                entry.item.ifNothing = item.ifNothing ?? entry.item.ifNothing
                entry.item.take(item)
            } else if Self.answerStands(entry, again: item, at: at) {
                // Asked again after the person answered: not asked again — the
                // answer stands, and the agent reads it (§3.5, P16).
                entry.count += 1
            } else if at.timeIntervalSince(entry.closed!.at) <= Self.reopenWindow || entry.askedAnew(by: item, at: at), !Self.owedElsewhere(entry, item) {
                // Asked anew, what this writing does not say is as it was.
                let anew = entry.askedAnew(by: item, at: at)
                let (options, steps, slots) = (entry.item.options, entry.item.steps, entry.item.slots)
                let told = anew ? entry.asked.told(item) : ItemAsked(item)
                // The same thing again, a new episode: what the person did to
                // the last one does not carry over (review, finding 8).
                entry.freezeAnswer()
                entry.freezeGift()
                entry.closed = nil
                entry.count += 1
                entry.openedAt = at
                entry.ran = false
                entry.settledAt = nil
                entry.settledOnWord = false
                entry.settledBy = nil
                entry.personSpokeLast = false
                if item.edition != nil, entry.asked.changed(by: item) { entry.ask(item, at: at) }
                entry.asked = told
                entry.result = nil
                entry.wroteBackAt = nil
                entry.ticks = [:]
                entry.redirect = nil
                entry.deadlineOutcome = nil
                entry.seenAt = nil
                entry.snoozedUntil = nil
                entry.archive = nil
                entry.snoozePrint = nil
                entry.keptAt = nil
                entry.triage = []
                entry.cameBackAt = nil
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
                entry.item.options = anew && item.options.isEmpty ? options : item.options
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
                entry.item.steps = item.steps ?? (anew ? steps : nil)
                entry.item.slots = item.slots ?? (anew ? slots : nil)
                entry.item.estimate = item.estimate
                entry.item.notBetween = item.notBetween
                entry.item.prior = item.prior
                entry.item.suggested = item.suggested
                entry.item.closesWhen = item.closesWhen
                entry.item.links = item.links
                entry.item.rule = item.rule ?? entry.item.rule
                entry.item.lacks = item.lacks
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
        var entry = Entry(item: item, asked: ItemAsked(item), askedAt: at, openedAt: at)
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
