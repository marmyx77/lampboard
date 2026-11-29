import Foundation
import LampBoardCore

/// What the person does to an item, carried out on this machine, whichever way
/// it came — the Mac's link, the phone's `v1`, `lampd item` — so that a button
/// does the same thing everywhere: written to the Registro first, then what
/// follows from it (the answer or the gift carried, the check run, the act run).
public struct ItemDesk {

    public let paths: LampDPaths
    /// How a check is run: its command, and whether it exits 0; nil, it could
    /// not run. Injected by the tests.
    var check: (String) -> Bool?
    var act: (FrozenAct) -> ActRunner.Outcome

    public static let checkDeadline: TimeInterval = 30

    public init(paths: LampDPaths, check: @escaping (String) -> Bool? = ItemDesk.look, act: @escaping (FrozenAct) -> ActRunner.Outcome = ActRunner.run) {
        self.paths = paths
        self.check = check
        self.act = act
    }

    /// The item's own check, as `ItemCheck` lets it be: exit 0, done.
    public static func look(_ command: String) -> Bool? {
        guard ItemCheck.refusal(command) == nil,
              let result = try? Command.run("/bin/sh", ["-c", command], deadline: checkDeadline) else { return nil }
        // 126 and 127: the shell could not run it, which says nothing of the item.
        return result.status == 126 || result.status == 127 ? nil : result.status == 0
    }

    /// Why this machine does not take the action now, or nil.
    public func refusal(_ action: RegistroAction, device: String, now: Date) -> String? {
        if let problem = action.problem { return problem }
        let state = RegistroStore(paths: paths).state()
        guard let entry = state[action.item] else { return "no such item: \(action.item)" }
        switch action.verb {
        case .give:
            guard entry.isOpen else { return "\(action.item) is closed already" }
            // A name nobody answers to would take the item away and tell no one.
            guard let to = action.to, to != "you" else { return nil }
            let reach = ItemReach(paths: paths, state: state)
            guard reach.conversation(of: to, project: entry.item.owner.project) != nil || reach.wakes(to) else {
                return "no conversation of \(GiveTarget.name(of: to)) is known on this machine"
            }
        case .did:
            guard entry.isOpen else { return "\(action.item) is closed already" }
        case .undo:
            guard entry.canReopen || (entry.item.kind == .decided && entry.closed?.reason != .undone) else { return "nothing to undo in \(action.item)" }
            if let closed = entry.closed, now.timeIntervalSince(closed.at) > ItemFacts.undoWindow { return "its week to undo has passed" }
        case .run:
            guard entry.isOpen, entry.deadlineOutcome == .toCheck, let act = entry.item.act, act.actClass == .reversible else {
                return "\(action.item) has no act the person may run from here"
            }
            let switches = RegistroSwitches(paths: paths)
            if switches.stopped(project: entry.item.owner.project) { return "STOP is on: lampd resume first" }
        case .split:
            guard entry.isOpen, let split = entry.item.act?.split(), split.reversible != nil, split.rest != nil else {
                return "\(action.item) has no mixed act to split"
            }
        case .say, .answer:
            let files = ItemFiles(paths: paths)
            if (action.files ?? []).contains(where: { files.path(item: action.item, file: $0) == nil }) { return "a picture that is not here: send it again" }
            guard action.verb == .answer else { return nil }
            // The first answer stands; only one that did not arrive is given again
            // (D206), and neither that one nor the first to what it asked before (D200).
            let stuck = stuck(entry, in: state, now: now)
            if entry.isOpen || stuck, let why = entry.stale(option: action.option, version: action.version) { return why }
            return entry.answerRefusal(option: entry.read(option: action.option, version: action.version).option, text: action.text,
                                       files: action.files ?? [], seq: action.seq, device: device, stuck: stuck, at: now)
        case .tick:
            guard entry.isOpen, entry.item.steps?.indices.contains(action.step ?? -1) == true else { return "\(action.item) has no such step" }
        case .wake:
            guard entry.isOpen, entry.snoozedUntil != nil else { return "\(action.item) is not put off" }
        case .reopen:
            guard entry.canOpenAgain else { return "\(action.item) cannot be opened again" }
        case .change:
            guard entry.closed?.reason == .answered, entry.isPending else { return "\(action.item) has no answer to take back" }
        case .retry:
            guard entry.isPending else { return "nothing of \(action.item) is on its way" }
            if let to = action.to, ItemReach(paths: paths, state: state).conversation(of: to, project: entry.item.owner.project) == nil {
                return "no conversation of \(GiveTarget.name(of: to)) is known on this machine"
            }
        case .join:
            guard entry.isOpen, let to = action.to, state[to]?.isOpen == true else { return "both items have to be open" }
        case .spoke:
            guard entry.isOpen || entry.isPending else { return "\(action.item) is closed already" }
        case .close:
            guard entry.isOpen || entry.isPending else { return "\(action.item) is closed already" }
            if entry.isOpen, entry.item.kind == .problem, entry.hasCheck { return "its check closes it, not a word" }
        case .seen, .snooze, .done, .clear, .acceptUnverified:
            break
        }
        return nil
    }

    /// The words of an answer refused because the question changed: kept in the
    /// item's conversation, and sent nowhere.
    public func keep(_ action: RegistroAction, device: String, now: Date) {
        let store = RegistroStore(paths: paths)
        let state = store.state()
        guard action.verb == .answer, let entry = state[action.item], entry.isOpen || stuck(entry, in: state, now: now),
              entry.stale(option: action.option, version: action.version) != nil, let event = action.event(at: now, device: device) else { return }
        try? store.append(event)
    }

    /// Refused between the question and the write: another device's answer came first.
    public struct Refused: Error, Equatable, CustomStringConvertible {
        public let why: String
        public var description: String { why }
    }

    /// The action written. The slow part (a message, a check, an act) is
    /// `follow`'s, on a thread of the caller's: the reply never waits on it.
    public func write(_ action: RegistroAction, device: String, now: Date) throws -> [RegistroEvent] {
        let store = RegistroStore(paths: paths)
        // Closed on the person's word, it opens again: there is no agent to tell.
        if action.verb == .undo, store.state()[action.item]?.canReopen == true {
            let event = RegistroEvent(at: now, .reopened(item: action.item, by: device))
            try store.append(event)
            return [event]
        }
        // One answer at a time: of two devices that press together, the second is told.
        if action.verb == .answer { return try FileLock.with(store.path + ".answer.lock") { try answer(action, device: device, now: now, in: store) } }
        let files = action.files.map { ids in ids.compactMap { ItemFiles(paths: paths).file(item: action.item, id: $0) } }
        func message(_ what: String?, _ text: String) -> RegistroEvent {
            RegistroEvent(at: now, .said(item: action.item, message: ItemMessage(
                id: "m-" + UUID().uuidString.lowercased(), by: "you", text: text, at: now, device: device, files: files, what: what), back: nil))
        }
        if action.verb == .say {
            let event = message(nil, action.text?.trimmed ?? "")
            try store.append(event)
            return [event]
        }
        // A line after a line is one word: the second says nothing the first did not.
        if action.verb == .spoke, let entry = store.state()[action.item], entry.personSpokeLast, entry.thread.last?.message.what == "spoke" { return [] }
        guard let event = action.event(at: now, device: device) else { return [] }
        var events = [event]
        // What they said as they gave it, in its conversation.
        if action.verb == .give, action.to != "you", let words = action.text?.trimmed, !words.isEmpty { events.insert(message(ItemMessage.gift, words), at: 0) }
        // The agent has the answer, or may have: it is told that it was taken back.
        if action.verb == .change, let way = store.state()[action.item]?.delivery, way.delivered || way.unknown { events.append(message("takeback", "")) }
        if action.verb == .split, let entry = store.state()[action.item], let rest = Self.rest(of: entry, now: now) {
            events.append(RegistroEvent(at: now, .created(rest)))
        }
        try store.append(events)
        return events
    }

    /// Whether its page says the answer it has did not arrive.
    private func stuck(_ entry: RegistroState.Entry, in state: RegistroState, now: Date) -> Bool {
        !entry.isOpen && ItemDelivery.of(entry, route: ItemReach(paths: paths, state: state).route(entry), now: now)?.kind == .stuck
    }

    private func answer(_ action: RegistroAction, device: String, now: Date, in store: RegistroStore) throws -> [RegistroEvent] {
        if let why = refusal(action, device: device, now: now) {
            // Asked anew since the caller looked: the words are kept here too (D200).
            keep(action, device: device, now: now)
            throw Refused(why: why)
        }
        // The same answer from the same device, sent again because its reply was lost.
        let state = store.state()
        if let entry = state[action.item], entry.isRetry(option: entry.read(option: action.option, version: action.version).option, text: action.text,
                                                           files: action.files ?? [], device: device),
           !stuck(entry, in: state, now: now) { return [] }
        guard let event = action.event(at: now, device: device) else { return [] }
        let files = (action.files ?? []).compactMap { ItemFiles(paths: paths).file(item: action.item, id: $0) }
        let pictures = files.isEmpty ? [] : [RegistroEvent(at: now, .said(item: action.item, message: ItemMessage(
            id: "m-" + UUID().uuidString.lowercased(), by: "you", text: "", at: now, device: device, files: files, what: "files"), back: nil))]
        try store.append(pictures + [event])
        return pictures + [event]
    }

    /// What follows from an action already written.
    @discardableResult
    public func follow(_ action: RegistroAction, device: String, now: Date) -> [RegistroEvent] {
        let store = RegistroStore(paths: paths)
        switch action.verb {
        case .answer, .give, .undo, .say, .change, .retry:
            return AnswerCourier(paths: paths).run(now: now, only: [action.item])
        case .did:
            guard let entry = store.state()[action.item], entry.isOpen, entry.checkAskedAt != nil, let command = entry.item.check else { return [] }
            let ok = check(command)
            let answer = RegistroEvent(at: max(now, Date()), .checked(item: action.item, ok: ok))
            return (try? store.append(answer)) != nil ? [answer] : []
        case .run:
            // One run at a time: a second press finds the first one's lock, then its result.
            return (try? FileLock.with(store.path + ".run.lock") { () -> [RegistroEvent] in
                guard refusal(action, device: device, now: now) == nil, let act = store.state()[action.item]?.item.act else { return [] }
                let event: RegistroEvent
                switch self.act(act) {
                case .ran: event = RegistroEvent(at: now, .ran(item: action.item, by: device, ok: true, detail: nil))
                case .failed(let why): event = RegistroEvent(at: now, .ran(item: action.item, by: device, ok: false, detail: why))
                }
                return (try? store.append(event)) != nil ? [event] : []
            }) ?? []
        case .seen, .snooze, .done, .clear, .acceptUnverified, .split, .tick, .wake, .reopen, .join, .close, .spoke:
            return []
        }
    }

    /// The part of a split act that is the person's: a question of its own,
    /// with no default and no deadline.
    static func rest(of entry: RegistroState.Entry, now: Date) -> RegistroItem? {
        guard let rest = entry.item.act?.split().rest else { return nil }
        let words = rest.parts.map(\.summary).joined(separator: "; ")
        return RegistroItem(
            id: entry.item.id + "-rest", kind: .question, title: words.prefix(1).uppercased() + words.dropFirst() + "?",
            detail: "Split from «\(entry.item.title)».", owner: entry.item.owner, account: entry.item.account, author: entry.item.author,
            source: ItemSource(session: entry.item.source.session, text: words, via: "split"), createdAt: now,
            idempotencyKey: "split:" + entry.item.id + ":" + rest.hash.prefix(16),
            options: [ItemOption(id: "keep", label: "Keep as it is"), ItemOption(id: "do", label: "Do it", onlyYou: true)], act: rest,
            why: "The rule calls it \(rest.actClass.label): it never runs by default.")
    }
}
