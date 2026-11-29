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
        case .answer:
            // The first answer stands; only one that did not arrive is given again (D206).
            return entry.answerRefusal(option: action.option, text: action.text, seq: action.seq, device: device,
                                       stuck: stuck(entry, in: state, now: now), at: now)
        case .seen, .snooze, .done, .clear, .acceptUnverified:
            break
        }
        return nil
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
        guard let event = action.event(at: now, device: device) else { return [] }
        var events = [event]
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
        if let why = refusal(action, device: device, now: now) { throw Refused(why: why) }
        // The same answer from the same device, sent again because its reply was lost.
        let state = store.state()
        if let entry = state[action.item], entry.isRetry(option: action.option, text: action.text, device: device),
           !stuck(entry, in: state, now: now) { return [] }
        guard let event = action.event(at: now, device: device) else { return [] }
        try store.append(event)
        return [event]
    }

    /// What follows from an action already written.
    @discardableResult
    public func follow(_ action: RegistroAction, device: String, now: Date) -> [RegistroEvent] {
        let store = RegistroStore(paths: paths)
        switch action.verb {
        case .answer, .give, .undo:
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
        case .seen, .snooze, .done, .clear, .acceptUnverified, .split:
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
