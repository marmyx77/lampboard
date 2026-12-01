import Foundation

/// One line of an item's timeline: when, what, and whether it is bad news or good.
public struct ItemLine: Codable, Sendable, Hashable {
    public var at: Date
    public var text: String
    /// `bad`, `good`, or nothing.
    public var tone: String?
    /// The date the words end with: what a snooze waits for.
    public var until: Date?

    public init(at: Date, _ text: String, tone: String? = nil, until: Date? = nil) {
        self.at = at
        self.text = text
        self.tone = tone
        self.until = until
    }
}

/// What an event says in an item's timeline, read off the item before and
/// after it: a probe that changes nothing is not a line, a change is.
public enum ItemLog {

    /// How many lines an item keeps, the newest.
    public static let kept = 40

    static func lines(_ event: RegistroEvent, was: RegistroState.Entry?, now: RegistroState.Entry) -> [ItemLine] {
        if case .snoozed(_, let until) = event.change { return [ItemLine(at: event.at, "Snoozed until", until: until)] }
        return line(event, was: was, now: now).map { [ItemLine(at: event.at, $0.0, tone: $0.1)] } ?? []
    }

    private static func line(_ event: RegistroEvent, was: RegistroState.Entry?, now: RegistroState.Entry) -> (String, String?)? {
        switch event.change {
        case .created:
            return created(was: was, now: now)
        case .probe(_, let ok, _):
            return probe(ok: ok, was: was, now: now)
        case .checked(_, let ok):
            if let was, was.item.kind == .problem, let line = probe(ok: ok, was: was, now: now) { return line }
            return checked(ok)
        case .answered(_, _, _, _, let device, _):
            if let was, was.thread.count < now.thread.count, now.thread.last?.message.what == "stale" {
                return ("You answered what it asked before: kept, not sent", "bad")
            }
            guard was?.closed?.at != now.closed?.at, now.closed?.reason == .answered, let answer = now.answer else { return nil }
            return ("Answered \"\(label(answer, now))\" from \(ItemWords.device(device))", nil)
        case .freeMessage:
            return was?.isOpen == true && now.closed?.reason == .seenInConversation ? ("A message came into its conversation after it", nil) : nil
        case .resolved(_, let by, _):
            return was?.isOpen == true && !now.isOpen ? ("Settled, says \(by)", "good") : nil
        case .withdrawn(_, let by):
            return was?.isOpen == true && !now.isOpen ? ("Withdrawn by \(by)", nil) : nil
        case .given(_, let to):
            return was?.isOpen == true ? ("Given to \(GiveTarget.name(of: to))", nil) : nil
        case .handed(_, _, let outcome, let detail, _):
            switch outcome {
            case .sending: return nil
            case .delivered: return ("The agent's conversation has it", "good")
            case .failed: return (detail ?? "Not delivered yet", "bad")
            }
        case .deadline(_, let outcome):
            switch outcome {
            case .executed: return ("The deadline ran the act", nil)
            case .held: return ("The deadline fell: nothing ran", nil)
            case .toCheck: return ("The deadline fell: to check, nothing ran for certain", "bad")
            }
        case .closed(_, let reason, let by):
            if was?.delivery.dropped == false, now.delivery.dropped { return ("Put away by you, not delivered", nil) }
            guard was?.closed?.reason != now.closed?.reason else { return nil }
            return (CloseText.word(reason) + " " + ItemWords.who(by), nil)
        case .said(_, let message, _):
            return message.by == "you" ? ("You wrote" + (message.device.map { ", from \(ItemWords.device($0))" } ?? ""), nil)
                : ("\(message.name ?? "The agent") wrote" + (message.read == true ? ", read from its conversation" : ""), nil)
        case .carried(_, _, _, let outcome, let detail):
            switch outcome {
            case .sending: return nil
            case .delivered: return ("The agent's conversation has your message", "good")
            case .failed: return (detail ?? "Not delivered yet", "bad")
            }
        case .picked: return was?.way?.picked == nil && now.way?.picked != nil ? ("Picked up", "good") : nil
        case .nudged: return ("Its agent was reminded", nil)
        case .settled(_, let by): return was?.settledAt == nil && now.settledAt != nil ? ("Closed on your word, from \(ItemWords.device(by))", nil) : nil
        case .ticked(_, let step, let on, _): return now.ticks != was?.ticks ? ("Step \(step + 1) \(on ? "done" : "not done")", nil) : nil
        case .woken: return was?.snoozedUntil != nil ? ("Brought back by you", nil) : nil
        case .changed: return was?.isOpen == false && now.isOpen ? ("You took your answer back", nil) : nil
        case .retried(_, let to, _): return ("Sent again" + (to.map { " to \(GiveTarget.name(of: $0))" } ?? ""), nil)
        case .joined(_, let into, _): return now.item.id == into ? ("Another sign of the same cause", nil) : ("The same as \(into)", nil)
        case .spoke: return was?.thread.count != now.thread.count ? ("You wrote in the conversation", nil) : nil
        case .reopened(_, let by):
            return was?.isOpen == false && now.isOpen ? ("Opened again " + (ItemActor(by).by ?? "by a rule"), nil) : nil
        case .ownerGone(_, let to):
            return was?.ownerGoneTo != now.ownerGoneTo ? ("Its owner is gone: passed to \(to)", nil) : nil
        case .directorNote(_, let text):
            return ("The manager: \(text)", nil)
        case .rescheduled:
            return was?.item.deadline != now.item.deadline ? ("A new deadline after the stop", nil) : nil
        case .delivery(_, _, let outcome, let detail):
            switch outcome {
            case .sending: return nil
            case .delivered: return was?.delivery.delivered == true ? nil : ("The agent's conversation has it", "good")
            case .failed: return (detail ?? "Not delivered yet", "bad")
            }
        case .did(_, let by):
            return was?.isOpen == true ? ("You said you did it, from \(ItemWords.device(by))", nil) : nil
        case .ran(_, _, let ok, let detail):
            // An ask-first action's says what came of it (A-I30); «Run it now» says nothing more.
            return ok ? (detail ?? "You ran the act", detail == nil ? nil : "good") : ("You ran the act: \(detail ?? "it failed")", "bad")
        case .split:
            return was?.item.act != now.item.act ? ("Split: the reversible parts keep the deadline, the rest is yours", nil) : nil
        case .archived(_, let by):
            guard was?.archive == nil, now.archive != nil else { return nil }
            return (by == ItemArchive.rule ? "Archived by itself: nothing for 90 days" : "Archived " + ItemWords.who(by), nil)
        case .tidied(_, let by, _, let why, let how):
            guard was?.archive == nil, now.archive != nil else { return nil }
            // On an agent's proposal it is the person's yes; else the agent's own hand, with why.
            let who = how.hasPrefix(ItemArchive.proposal) ? "Archived " + ItemWords.who(by) + " on " + String(how.dropFirst(ItemArchive.proposal.count)) + "'s proposal"
                : "Archived by " + ItemWords.device(by)
            return (who + ": " + why, nil)
        case .restored(_, let by):
            guard was?.archive != nil else { return nil }
            return (by.hasPrefix(ItemActor.agentPrefix) ? "Brought back by " + ItemWords.device(by) : "Brought back by you", nil)
        case .kept: return was?.keptAt == nil ? ("Kept: never archived by itself", nil) : nil
        case .triaged(_, let when, let by): return ("\(ItemActor(by).isAgent ? ItemWords.device(by) : "You"): \(ItemTriage.label(when))", nil)
        case .seen, .relinked, .snoozed, .unread:
            return nil
        }
    }

    private static func created(was: RegistroState.Entry?, now: RegistroState.Entry) -> (String, String?)? {
        guard let was else {
            switch now.item.source.via {
            case "net", "block": return ("Caught in the text", nil)
            default: return (now.item.kind == .problem ? "Reported" : "Written", nil)
            }
        }
        if was.isOpen { return ("Said again: \(now.count)×", nil) }
        guard now.isOpen else { return ("Asked again: the answer stands", nil) }
        return now.item.kind == .problem ? ("Down again: the same item reopens, \(now.count)×", "bad")
            : ("Asked again: the same item reopens, \(now.count)×", nil)
    }

    private static func probe(ok: Bool?, was: RegistroState.Entry?, now: RegistroState.Entry) -> (String, String?)? {
        guard let was else { return nil }
        if was.closed != nil, now.isOpen { return ("Down again: the same item reopens, \(now.count)×", "bad") }
        guard was.isOpen else { return nil }
        guard let ok else { return was.probe.lastError == nil ? ("The check itself did not run", "bad") : nil }
        if ok {
            if !now.isOpen { return now.probe.confirmedBroken ? ("Passed again: it held", "good") : ("The check passed", "good") }
            return was.probe.downSince != nil ? ("The check passes again: back, watching", "good") : nil
        }
        if was.checkAskedAt != nil { return ("You said done; the check says not yet", "bad") }
        if was.probe.downSince == nil {
            return now.probe.confirmedBroken && !was.probe.confirmedBroken ? ("The check fails, past its own threshold: Broken", "bad") : ("The check fails", "bad")
        }
        if !was.probe.confirmedBroken, now.probe.confirmedBroken { return ("Still failing after the wait: Broken", "bad") }
        return nil
    }

    private static func checked(_ ok: Bool?) -> (String, String?) {
        switch ok {
        case true?: return ("The check sees it done", "good")
        case false?: return ("You said done; the check says not yet", "bad")
        case nil: return ("The check could not run", "bad")
        }
    }

    /// An option's words for its id, else the words themselves.
    static func label(_ answer: String, _ entry: RegistroState.Entry) -> String {
        entry.item.options.first { $0.id == answer }?.label ?? answer
    }
}

/// How an item left, in a word.
public enum CloseText {
    public static func word(_ reason: CloseReason) -> String {
        switch reason {
        case .answered: return "Answered"
        case .done: return "Done"
        case .resolved: return "Settled by its agent"
        case .superseded: return "Withdrawn"
        case .recovered: return "Back"
        case .expiredExecuted: return "Ran at its deadline"
        case .expiredHeld: return "Expired, nothing ran"
        case .notNow: return "Not now"
        case .archived: return "Cleared"
        case .acceptedUnverified: return "Accepted unverified"
        case .verified: return "Verified"
        case .undone: return "Undone"
        case .seenInConversation: return "Seen in the conversation"
        case .given: return "Given to an agent"
        case .taskClosed: return "Closed with its task"
        case .staleTarget: return "What it was about changed"
        case .lapsed: return "Expired: nothing happened"
        case .withdrawn: return "Withdrawn"
        }
    }
}

/// An agent an item can be given to: a role of the project's team, or one of
/// the project's conversations running on the machine that keeps the item.
public struct GiveTarget: Codable, Sendable, Hashable {
    /// `project/role`, or `project#session`: as an owner's key.
    public var id: String
    public var name: String
    /// Its conversation runs now: it has the item within seconds. Otherwise it
    /// gets it when it next runs, and the item stays until then.
    public var live: Bool

    public init(id: String, name: String, live: Bool) {
        self.id = id
        self.name = name
        self.live = live
    }

    /// The name an id carries by itself: the role, or the conversation's head.
    public static func name(of id: String) -> String {
        if let hash = id.firstIndex(of: "#") { return "conversation " + id[id.index(after: hash)...].prefix(8) }
        return id.split(separator: "/").last.map(String.init) ?? id
    }
}
