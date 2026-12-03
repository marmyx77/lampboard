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
    /// A yes to a role proposal carried out.
    public var hire: (String) -> Void
    /// Who asks. A phone's and the Mac's words come through processes no agent is above.
    var caller: () -> Caller = { .current() }

    /// What answers a proposed role, or opens or closes it.
    static let roleVerbs: Set<RegistroAction.Verb> = [.answer, .close, .did, .done, .undo, .change, .reopen, .clear, .acceptUnverified, .respond, .skip, .dismiss]

    /// Whether the verb is the person's alone on this item, as `RoleHireDesk.refusal` has it for the command.
    static func persons(_ item: RegistroItem, _ verb: RegistroAction.Verb) -> Bool {
        if item.kind == .roleProposal || [TeamEdits.via, TeamRegistration.via].contains(item.source.via) { return roleVerbs.contains(verb) }
        return RoleProposal.isRouted(item) && [.answer, .change, .undo, .reopen].contains(verb)
    }
    /// An answer about a change of a team's files carried out.
    public var edits: (String) -> Void
    /// Who acts: the person, from a device or a terminal, unless it is said.
    public var actor: RoleAssignment.Actor = .person

    public static let checkDeadline: TimeInterval = 30

    public init(paths: LampDPaths, check: @escaping (String) -> Bool? = ItemDesk.look, act: @escaping (FrozenAct) -> ActRunner.Outcome = ActRunner.run) {
        self.paths = paths
        self.check = check
        self.act = act
        hire = { item in
            guard RegistroStore(paths: paths).state()[item]?.item.proposal != nil else { return }
            RoleHireDesk.live(paths).run(item)
        }
        edits = { item in
            TeamEdits(paths: paths).answered(item)
            TeamRegistration(paths: paths).answered(item)
        }
    }

    /// The item's own check, as `ItemCheck` lets it be: exit 0, done.
    public static func look(_ command: String) -> Bool? {
        guard ItemCheck.refusal(command) == nil,
              let result = try? Command.run("/bin/sh", ["-c", command], deadline: checkDeadline) else { return nil }
        // 126 and 127: the shell could not run it, which says nothing of the item.
        return result.status == 126 || result.status == 127 ? nil : result.status == 0
    }

    /// Why this machine does not take the action now, in words, or nil.
    public func refusal(_ action: RegistroAction, device: String = "", now: Date) -> String? { refuse(action, device: device, now: now)?.why }

    /// Why this machine does not take the action now, with its code, or nil.
    public func refuse(_ action: RegistroAction, device: String, now: Date) -> ItemRefusal? {
        func no(_ code: ItemRefusal.Code, _ why: String) -> ItemRefusal { ItemRefusal(item: action.item, why: why, code: code) }
        if let problem = action.problem { return no(.invalid, problem) }
        if ItemReserved.isCard(action.item) || action.to.map(ItemReserved.isCard) == true,
           let why = PersonOnly.refusal(caller(), to: "answer for a cap") { return no(.invalid, why) }
        let state = RegistroStore(paths: paths).state()
        guard let entry = state[action.item] else { return no(.notFound, "no such item: \(action.item)") }
        // A role is the person's to add, on whichever road the word comes (D232, D234).
        if Self.persons(entry.item, action.verb), let why = PersonOnly.refusal(caller(), to: "answer a role proposal, or a change of the team's files") { return no(.invalid, why) }
        switch action.verb {
        case .give:
            guard entry.isOpen else { return no(.closed, "\(action.item) is closed already") }
            // Given by somebody else since it was read: the first stands (A-A09).
            if let holder = action.holder, let has = entry.givenTo, has != holder, has != action.to {
                return no(.alreadyGiven, "it was given to \(GiveTarget.name(of: has)) first" + (entry.givenAt.map { ", at " + ItemWords(now: now).when($0) } ?? "") + ". It stays there")
            }
            // Work for a role that cannot take it, or not from who gives it.
            let reach = ItemReach(paths: paths, state: state)
            if let why = RoleAssignDesk(paths: paths).refusal(give: entry, to: action.to ?? "you", by: actor, in: state, reach: reach) { return no(.invalid, why) }
            // A name nobody answers to would take the item away and tell no one; a role of the
            // team that has never run is somebody all the same: it waits for its first run (A-A06).
            guard let to = action.to, to != "you" else { return nil }
            let project = entry.item.owner.project
            guard reach.conversation(of: to, project: project) != nil || reach.wakes(to) || reach.isTeamRole(to, project: project) else {
                return no(.nobodyToTell, "no conversation of \(GiveTarget.name(of: to)) is known on this machine")
            }
        case .did:
            guard entry.isOpen else { return no(.closed, "\(action.item) is closed already") }
        // Taken before the desk's step (`ItemDesk+Step`).
        case .step, .drop: return nil
        case .undo:
            guard entry.canReopen || (entry.item.kind == .decided && entry.closed?.reason != .undone) else { return no(.nothingToUndo, "nothing to undo in \(action.item)") }
            if let closed = entry.closed, now.timeIntervalSince(closed.at) > ItemFacts.undoWindow { return no(.undoExpired, "its week to undo has passed") }
        case .run:
            guard entry.isOpen, entry.deadlineOutcome == .toCheck, let act = entry.item.act, act.actClass == .reversible else {
                return no(.noAct, "\(action.item) has no act the person may run from here")
            }
            let switches = RegistroSwitches(paths: paths)
            if switches.stopped(project: entry.item.owner.project) { return no(.stopped, "STOP is on: lampd resume first") }
        case .split:
            guard entry.isOpen, let split = entry.item.act?.split(), split.reversible != nil, split.rest != nil else {
                return no(.notSplittable, "\(action.item) has no mixed act to split")
            }
        case .say, .answer:
            let files = ItemFiles(paths: paths)
            if (action.files ?? []).contains(where: { files.path(item: action.item, file: $0) == nil }) { return no(.missingFile, "a picture that is not here: send it again") }
            guard action.verb == .answer else { break }
            // The first answer stands; only one that did not arrive is given again
            // (D206), and neither that one nor the first to what it asked before (D200).
            let stuck = stuck(entry, in: state, now: now)
            if entry.isOpen || stuck, let why = entry.stale(option: action.option, version: action.version) { return no(.stale, why) }
            return answering(action, entry, device: device, stuck: stuck, now: now)
        case .tick:
            guard entry.isOpen, entry.item.proposal == nil, entry.item.steps?.indices.contains(action.step ?? -1) == true else { return no(.noSuchStep, "\(action.item) has no such step") }
        case .wake:
            guard entry.isOpen, entry.snoozedUntil != nil else { return no(.notPutOff, "\(action.item) is not put off") }
        case .reopen:
            guard entry.canOpenAgain else { return no(.cannotReopen, "\(action.item) cannot be opened again") }
        case .change:
            guard entry.closed?.reason == .answered, entry.isPending else { return no(.nothingToTakeBack, "\(action.item) has no answer to take back") }
        case .retry:
            guard entry.isPending else { return no(.nothingOnItsWay, "nothing of \(action.item) is on its way") }
            guard let to = action.to else { break }
            let reach = ItemReach(paths: paths, state: state)
            // Sent again to another is giving it to that one.
            if let why = RoleAssignDesk(paths: paths).refusal(give: entry, to: to, by: actor, in: state, reach: reach) { return no(.invalid, why) }
            if reach.conversation(of: to, project: entry.item.owner.project) == nil {
                return no(.nobodyToTell, "no conversation of \(GiveTarget.name(of: to)) is known on this machine")
            }
        case .join:
            guard entry.isOpen, let to = action.to, state[to]?.isOpen == true else { return no(.bothOpen, "both items have to be open") }
        case .spoke:
            guard entry.isOpen || entry.isPending else { return no(.closed, "\(action.item) is closed already") }
        case .close:
            guard entry.isOpen || entry.isPending else { return no(.closed, "\(action.item) is closed already") }
            if entry.isOpen, entry.item.kind == .problem, entry.hasCheck { return no(.checkCloses, "its check closes it, not a word") }
            // Closed here, its work is done in the engine too (CheckoutDesk.follow): what the engine would
            // refuse is refused here, in the person's words, so that the two never disagree (J4).
            if entry.isOpen, let why = Self.closeRefusal(paths, action.item) { return no(.invalid, why) }
        case .snooze:
            if let until = action.until, until <= now { return no(.past, "that day has passed") }
        case .archive:
            guard entry.isOpen else { return no(.closed, "\(action.item) is closed already") }
            guard entry.archive == nil else { return no(.notArchived, "\(action.item) is put away already") }
        case .restore:
            guard entry.archive != nil else { return no(.notArchived, "\(action.item) is not put away") }
        case .keep, .unread, .decideBy:
            guard entry.isOpen else { return no(.closed, "\(action.item) is closed already") }
        case .withdraw:
            guard entry.isOpen else {
                return ItemRefusal.settledFirst(entry) ?? no(.closed, "\(action.item) is closed already")
            }
            if let why = entry.withdrawRefusal { return no(.cannotWithdraw, why) }
            // A request is the engine's: taken back for everyone by Skip, with its reason (D286), never
            // only in the Registro, where its row would stay pending (p-ui-lists × p-requests).
            if let request = try? RequestDesk(paths: paths).load(action.item), request.row.state == .pending {
                return no(.cannotWithdraw, ItemFacts.requestWithdraw)
            }
        case .seen, .done, .clear, .acceptUnverified, .respond, .skip, .dismiss:
            break
        // Judged with the store's rows, in its own write (`ItemDesk+Review`, `MadeStars`).
        case .approve, .requestChanges, .sendBack, .star:
            break
        }
        return nil
    }

    /// Why the person's Close would leave the engine's work as it is: its review is wanting. Nil
    /// when there is no work, it is over already, or it needs nothing more.
    static func closeRefusal(_ paths: LampDPaths, _ item: String) -> String? {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return nil }
        return (try? store.read { tx -> String? in
            guard let work = try tx.get(Engine.Work.self, item), !work.state.isOver, let review = try RequiredReviewDesk.requirement(item, tx) else { return nil }
            let missing = try RequiredReviewDesk.missing(item, review, tx, TargetReader())
            return missing.isEmpty ? nil : RequiredReview.personWords(missing)
        }) ?? nil
    }

    /// Why the answer does not go: the first one stands.
    private func answering(_ action: RegistroAction, _ entry: RegistroState.Entry, device: String, stuck: Bool, now: Date) -> ItemRefusal? {
        ItemRefusal.answering(entry, option: entry.read(option: action.option, version: action.version).option, text: action.text,
                              files: action.files ?? [], seq: action.seq, device: device, stuck: stuck, now: now)
    }

    /// Asked and written as one: of two devices that answer in the same instant,
    /// one is first and the other is told (A-A11). Nothing slow in here.
    /// - Returns: why it was not taken; nil when it is written.
    public func take(_ action: RegistroAction, device: String, now: Date) throws -> ItemRefusal? {
        if Self.requestVerbs.contains(action.verb) { return try take(request: action, device: device, now: now).refused }
        if Self.reviewVerbs[action.verb] != nil { return try review(action, device: device, now: now) }
        if action.verb == .star { return try star(action, now: now) }
        // Outside the desk's lock: what a step starts writes the Registro itself.
        if action.verb == .step { return step(action, now: now) }
        if action.verb == .drop { return drop(action, device: device, now: now) }
        try LampDPaths.makeDirectory((RegistroStore(paths: paths).path as NSString).deletingLastPathComponent)
        return try FileLock.with(RegistroStore(paths: paths).path + ".desk.lock") {
            if let refused = refuse(action, device: device, now: now) {
                keep(action, device: device, now: now)
                return refused
            }
            do { _ = try write(action, device: device, now: now) } catch let refused as Refused { return refused.refusal }
            return nil
        }
    }

    /// The words of an answer refused — the question changed, or another was
    /// first: kept in the item's conversation, and sent nowhere.
    public func keep(_ action: RegistroAction, device: String, now: Date) {
        let store = RegistroStore(paths: paths)
        let state = store.state()
        guard action.verb == .answer, let entry = state[action.item] else { return }
        let stuck = stuck(entry, in: state, now: now)
        if entry.isOpen || stuck, entry.stale(option: action.option, version: action.version) != nil {
            if let event = action.event(at: now, device: device) { try? store.append(event) }
        } else if !entry.isOpen, answering(action, entry, device: device, stuck: stuck, now: now) != nil,
                  let words = entry.late(option: action.option, text: action.text, at: now, device: device) {
            try? store.append(RegistroEvent(at: now, .said(item: action.item, message: words, back: nil)))
        }
    }

    /// Refused between the question and the write: another device's answer came first.
    public struct Refused: Error, Equatable, CustomStringConvertible {
        public let refusal: ItemRefusal
        public var description: String { refusal.why }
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
        if action.verb == .withdraw {
            // Its agent is told first, then it closes: closed with nobody told would be a silence.
            var events = [message(ItemMessage.withdrawn, action.text?.trimmed ?? "")]
            if let close = action.event(at: now, device: device) { events.append(close) }
            try store.append(events)
            return events
        }
        // A line after a line is one word: the second says nothing the first did not.
        if action.verb == .spoke, let entry = store.state()[action.item], entry.personSpokeLast, entry.thread.last?.message.what == "spoke" { return [] }
        guard let event = action.event(at: now, device: device) else { return [] }
        var events = [event]
        // What they said as they gave it, in its conversation.
        if action.verb == .give, action.to != "you", let words = action.text?.trimmed, !words.isEmpty { events.insert(message(ItemMessage.gift, words), at: 0) }
        // Its agent was told it was withdrawn, or may have been: it is told that it is asked again.
        if action.verb == .reopen, let entry = store.state()[action.item], entry.closed?.reason == .withdrawn,
           let told = entry.thread.last(where: { $0.message.what == ItemMessage.withdrawn }), told.way.delivered || told.way.unknown {
            events.append(message(ItemMessage.askedBack, ""))
        }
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
        if let refused = refuse(action, device: device, now: now) {
            // Asked anew since the caller looked: the words are kept here too (D200).
            keep(action, device: device, now: now)
            throw Refused(refusal: refused)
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
        case .answer, .give, .undo, .say, .change, .retry, .respond, .skip, .dismiss, .withdraw, .reopen:
            // A question that said a word may take its place is over with it (A-I11).
            if action.verb == .say { _ = try? RequestDesk(paths: paths).supersede(store.state(), only: [action.item], now: now) }
            let carried = AnswerCourier(paths: paths).run(now: now, only: [action.item])
            // A yes to a role proposal makes the role (D234).
            if action.verb == .answer { hire(action.item); edits(action.item) }
            return carried
        case .step, .drop: return []
        case .did:
            guard let entry = store.state()[action.item], entry.isOpen, entry.checkAskedAt != nil, let command = entry.item.check else { return [] }
            let ok = check(command)
            let answer = RegistroEvent(at: max(now, Date()), .checked(item: action.item, ok: ok))
            return (try? store.append(answer)) != nil ? [answer] : []
        case .run:
            // One run at a time: a second press finds the first one's lock, then its result.
            return (try? FileLock.with(store.path + ".run.lock") { () -> [RegistroEvent] in
                guard refuse(action, device: device, now: now) == nil, let act = store.state()[action.item]?.item.act else { return [] }
                let event: RegistroEvent
                switch self.act(act) {
                case .ran: event = RegistroEvent(at: now, .ran(item: action.item, by: device, ok: true, detail: nil))
                case .failed(let why): event = RegistroEvent(at: now, .ran(item: action.item, by: device, ok: false, detail: why))
                }
                return (try? store.append(event)) != nil ? [event] : []
            }) ?? []
        case .seen, .snooze, .done, .clear, .acceptUnverified, .split, .tick, .wake, .join, .close, .spoke, .archive, .restore, .keep, .unread, .decideBy:
            return []
        // Its role's wake is in the same write as the verdict; a star wakes nobody.
        case .approve, .requestChanges, .sendBack, .star:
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
