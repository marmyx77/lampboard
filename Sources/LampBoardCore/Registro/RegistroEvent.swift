import Foundation

/// A line of the Registro: something that happened to an item, or a new one.
/// The file is these, one per line, never rewritten (ADR-69, point 2).
public struct RegistroEvent: Codable, Sendable, Hashable {
    public var at: Date
    public var change: Change

    public init(at: Date, _ change: Change) {
        self.at = at
        self.change = change
    }

    public enum Change: Codable, Sendable, Hashable {
        /// A new item (or, with a known identity key, the same one again).
        case created(RegistroItem)
        /// A probe of a problem ran. `ok` nil means the probe itself erred. `confirmed`: a failure
        /// its check already held past a threshold of its own, broken at once with no grace (G5).
        case probe(identityKey: String, ok: Bool?, confirmed: Bool? = nil)
        /// An answer bound to the item's id: an option, the item's Reply…, the
        /// marker. `seq` is the conversation's position the person read.
        /// `version` is the one of what it asks the person read (D200).
        case answered(item: String, option: String?, text: String?, seq: Int?, device: String, version: Int? = nil)
        /// A message came into the conversation, bound to no item. Typed by the
        /// person or by something that types for them: a transcript does not say
        /// which (`promptSource` is `typed` for both). It closes the net's own
        /// questions there, touches no declared item, and no act runs by itself
        /// on one after it.
        case freeMessage(session: String)
        /// The agent says its question is settled, after a free message.
        /// With what came of it, the line its done row shows.
        case resolved(item: String, by: String, result: String? = nil)
        /// The agent takes its item back: it leaves as superseded.
        case withdrawn(item: String, by: String)
        /// Parked until a date; it comes back by itself.
        case snoozed(item: String, until: Date)
        /// Handed to an agent or the director.
        case given(item: String, to: String)
        /// Delivered and seen on one of the person's devices: a deadline counts
        /// from here (r5.1).
        case seen(item: String, device: String)
        /// What the deadline did.
        case deadline(item: String, outcome: DeadlineOutcome)
        /// Closed by the person or a rule: done, archived, not now, verified…
        case closed(item: String, reason: CloseReason, by: String)
        /// A conversation took a new id (`/clear`, a fork, a rotation): the
        /// items it owned follow it.
        case relinked(from: String, to: String)
        /// The owner is gone (a role removed, a session ended): its items pass
        /// to `to`, the director or the person.
        case ownerGone(owner: String, to: String)
        /// The director wrote its view on a blocked item, inside its window.
        case directorNote(item: String, text: String)
        /// A new deadline: after a STOP, all the passed ones come back with
        /// one, together (I13).
        case rescheduled(item: String, deadline: Date)
        /// The answer carried into the asking agent's conversation, through
        /// its session's message box: claimed before the send, then delivered
        /// or failed. A claim left without its result is never sent again.
        case delivery(item: String, session: String, outcome: DeliveryOutcome, detail: String?)
        /// The same trip for an item the person gave to an agent: the item
        /// leaves the list only when the agent's conversation has it. A piece of
        /// work (`work`) does not: carried, only its trip ends (G3, E-R16).
        case handed(item: String, session: String, outcome: DeliveryOutcome, detail: String?, work: Bool? = nil)
        /// «I did it», the person's word: its check runs now, or its own probe
        /// is waited for, or with neither the word closes it.
        case did(item: String, by: String)
        /// What the item's own check answered to «I did it»; nil, it could not run.
        case checked(item: String, ok: Bool?)
        /// The frozen act run by the person after «to check».
        case ran(item: String, by: String, ok: Bool, detail: String?)
        /// A mixed act split: the reversible parts stay, the rest is an item of its own.
        case split(item: String, by: String)
        /// Taken back by the person: an item closed on their word is open again.
        case reopened(item: String, by: String)
        /// A message in the item's conversation, the person's or an agent's.
        /// `back`, an agent's: it is the person's turn again.
        case said(item: String, message: ItemMessage, back: Bool?)
        /// The trip of a message of the person's, as `delivery` is an answer's.
        case carried(item: String, message: String, session: String, outcome: DeliveryOutcome, detail: String?)
        /// Their last words seen taken up: in the transcript, with the agent's work after them.
        case picked(item: String, session: String)
        /// The agent reminded, once, of words it took up and did not settle.
        case nudged(item: String, session: String)
        /// The person says it is settled, on their word; `reopened` takes it back.
        case settled(item: String, by: String)
        case ticked(item: String, step: Int, on: Bool, by: String)
        /// Put off no longer.
        case woken(item: String, by: String)
        /// The answer taken back: the item is open again.
        case changed(item: String, by: String)
        /// What did not arrive is sent again, to `to` when it is named.
        case retried(item: String, to: String?, by: String)
        /// The same as another item, which keeps it as a signal.
        case joined(item: String, into: String, by: String)
        /// The person sent a line of their own in the conversation they had opened
        /// from the item, in the Hub's own terminal: the app passed on the keys.
        case spoke(item: String, device: String)
        /// Put away until it changes, by the person or by the rule of time; and back.
        case archived(item: String, by: String)
        case restored(item: String, by: String)
        /// Put away by an agent under the person's policy, or by the person on an agent's
        /// proposal (D420): who, in which run, why, and by which road (`open`, `allowlist`,
        /// `proposal <decision>`). It comes back when it changes, as an archive does.
        case tidied(item: String, by: String, run: String?, why: String, how: String)
        /// Never put away by itself.
        case kept(item: String, by: String)
        /// By when the person wants to decide it, set by them or by an agent.
        case triaged(item: String, decideBy: String, by: String)
        /// Marked as not read: its dot is there again on every device.
        case unread(item: String, device: String)
    }
}

/// Where an answer's trip to the asking agent stands, one event at a time.
public enum DeliveryOutcome: String, Codable, Sendable {
    /// Written before the message goes, so that a run cut short never sends twice.
    case sending
    case delivered
    case failed
}

/// What a deadline did. Three outcomes, never mistaken for a yes or a no.
public enum DeadlineOutcome: String, Codable, Sendable {
    /// The frozen act was reversible by rule, the checks held, it ran.
    case executed
    /// It may not run on its own: it stays with the person.
    case held
    /// A check failed (a precondition, the conversation moved on): nothing ran.
    case toCheck = "to_check"
}

/// What the person does to an item from a device (§7): seen, answered with an
/// option or words, parked to a date, done, accepted unverified, handed on,
/// cleared. It travels as one small value — over `v1` from the phone, on the
/// tunnel's link from the Mac — and becomes one event in the Registro.
public struct RegistroAction: Codable, Equatable, Sendable {
    public enum Verb: String, Codable, Sendable, CaseIterable {
        case seen, answer, snooze, done, give, clear
        case acceptUnverified = "accept_unverified"
        /// «I did it», «Undo», «Run it now», «Split»: an older `lampd` refuses them.
        case did, undo, run, split
        /// The new Inbox's: an older `lampd` refuses them (`payload.can`).
        case say, tick, wake, reopen, change, retry, join
        /// Settled on the person's word.
        case close
        /// They wrote in the conversation opened from the item (`RegistroEvent.Change.spoke`).
        case spoke
        /// The person's answer to a request, in its shape (D237), or none to it.
        case respond, skip, dismiss
        /// The one step `lampd` wrote on a card of its own, run by it (`CardStep`).
        case step
        /// Put away until it changes, brought back, never put away by itself, not read
        /// yet, by when, taken back from everyone (D350–D352).
        case archive, restore, keep, unread, withdraw
        case decideBy = "decide_by"
        /// The task of a card of `lampd`'s own, dropped on the person's word: «Drop it» (`CardStep.task`).
        case drop
        /// The person's verdict on work in review and what it made (A-A18): approved, changes asked
        /// with a note in `text`, or sent back to its role (`ReviewVerdict`).
        case approve
        case requestChanges = "request_changes"
        case sendBack = "send_back"
        /// What an item made, starred on «Made» by the person; with `on` false, unstarred (A-W11).
        case star
    }

    public var item: String
    public var verb: Verb
    public var option: String?
    public var text: String?
    public var until: Date?
    public var to: String?
    /// The conversation's position the person read: an answer to an older one
    /// does not go (loopjacking).
    public var seq: Int?
    /// The pictures that go with the words, by id (`ItemFile`).
    public var files: [String]?
    /// For `tick`: which step, and whether it is done.
    public var step: Int?
    public var on: Bool?
    /// For `answer`: the version the person read (`facts.version`).
    public var version: Int?
    /// For `respond`: the response's JSON. For `skip`, `cancel` true ends questions.
    public var response: Engine.JSON?
    public var cancel: Bool?
    /// For `give`: who had it when the person read it, as `facts.givenTo` said; empty, nobody.
    public var holder: String?

    public init(item: String, verb: Verb, option: String? = nil, text: String? = nil, until: Date? = nil,
                to: String? = nil, seq: Int? = nil, files: [String]? = nil, step: Int? = nil, on: Bool? = nil, version: Int? = nil,
                response: Engine.JSON? = nil, cancel: Bool? = nil, holder: String? = nil) {
        self.item = item
        self.verb = verb
        self.option = option
        self.text = text
        self.until = until
        self.to = to
        self.seq = seq
        self.files = files
        self.step = step
        self.on = on
        self.version = version
        self.response = response
        self.cancel = cancel
        self.holder = holder
    }

    /// Bytes of a response: the longest form, every answer written.
    public static let maxResponse = 512 * 1024

    /// Why it cannot be taken, or nil.
    public var problem: String? {
        if item.isEmpty || item.count > 200 { return "not an item id" }
        if let files, files.count > ItemFile.maxPerMessage || !files.allSatisfy(ItemFile.isId) {
            return "at most \(ItemFile.maxPerMessage) pictures, by their ids"
        }
        switch verb {
        case .say:
            if (text ?? "").trimmed.isEmpty && (files ?? []).isEmpty { return "a message carries words or pictures" }
            if let text, text.count > ItemMessage.maxText { return "a message is at most \(ItemMessage.maxText) characters" }
        case .tick:
            if step == nil || step! < 0 { return "tick says which step" }
        case .join:
            if (to ?? "").isEmpty || to == item { return "join says with which other item" }
        case .answer:
            if option == nil && (text ?? "").isEmpty && (files ?? []).isEmpty { return "an answer carries an option or words" }
            if let text, text.count > 4000 { return "an answer is at most 4000 characters" }
        case .snooze:
            if until == nil { return "a snooze carries its date" }
        case .respond:
            guard let response else { return "an answer to a request carries its response" }
            if ((try? JSONEncoder().encode(response).count) ?? .max) > Self.maxResponse { return "a response is at most \(Self.maxResponse / 1024) KB" }
        case .decideBy:
            if !ItemTriage.isWhen(to ?? "") { return "by when is today, this_week, whenever or a day (yyyy-MM-dd)" }
        case .skip, .dismiss, .withdraw:
            if let text, text.count > 4000 { return "a reason is at most 4000 characters" }
        case .requestChanges:
            if (text ?? "").trimmed.isEmpty { return "say what to change: a request for changes has a note" }
            if let text, text.count > 4000 { return "a note is at most 4000 characters" }
        case .give:
            if (to ?? "").isEmpty { return "give says to whom" }
            if let text, text.count > ItemMessage.maxText { return "a message is at most \(ItemMessage.maxText) characters" }
        default:
            break
        }
        return nil
    }

    /// The event it writes, from `device`; nil for one that writes what it did after doing it.
    public func event(at now: Date, device: String) -> RegistroEvent? {
        switch verb {
        case .seen: return RegistroEvent(at: now, .seen(item: item, device: device))
        case .answer: return RegistroEvent(at: now, .answered(item: item, option: option, text: text, seq: seq, device: device, version: version))
        case .snooze: return RegistroEvent(at: now, .snoozed(item: item, until: until ?? now))
        case .done: return RegistroEvent(at: now, .closed(item: item, reason: .done, by: device))
        case .give: return RegistroEvent(at: now, .given(item: item, to: to ?? "you"))
        case .clear: return RegistroEvent(at: now, .closed(item: item, reason: .archived, by: device))
        case .acceptUnverified: return RegistroEvent(at: now, .closed(item: item, reason: .acceptedUnverified, by: device))
        case .did: return RegistroEvent(at: now, .did(item: item, by: device))
        case .undo: return RegistroEvent(at: now, .closed(item: item, reason: .undone, by: device))
        // What ran is written after it ran; asking is not an event.
        case .run: return nil
        case .split: return RegistroEvent(at: now, .split(item: item, by: device))
        case .close: return RegistroEvent(at: now, .settled(item: item, by: device))
        case .spoke: return RegistroEvent(at: now, .spoke(item: item, device: device))
        case .tick: return RegistroEvent(at: now, .ticked(item: item, step: step ?? 0, on: on ?? true, by: device))
        case .wake: return RegistroEvent(at: now, .woken(item: item, by: device))
        case .reopen: return RegistroEvent(at: now, .reopened(item: item, by: device))
        case .change: return RegistroEvent(at: now, .changed(item: item, by: device))
        case .retry: return RegistroEvent(at: now, .retried(item: item, to: to, by: device))
        case .join: return RegistroEvent(at: now, .joined(item: item, into: to ?? "", by: device))
        // Written with its pictures, which are the machine's to name (`ItemDesk`).
        case .say: return nil
        // Written with the request's own row, in one write (`RequestDesk`).
        case .respond, .skip, .dismiss: return nil
        // What it made is the run's own, or the role's.
        case .step, .drop: return nil
        // The work, what it made and the note, in one write of the store (`ReviewVerdict`).
        case .approve, .requestChanges, .sendBack: return nil
        // A row of the store's own (`MadeStars`).
        case .star: return nil
        case .archive: return RegistroEvent(at: now, .archived(item: item, by: device))
        case .restore: return RegistroEvent(at: now, .restored(item: item, by: device))
        case .keep: return RegistroEvent(at: now, .kept(item: item, by: device))
        case .unread: return RegistroEvent(at: now, .unread(item: item, device: device))
        case .decideBy: return RegistroEvent(at: now, .triaged(item: item, decideBy: to ?? "whenever", by: device))
        // Written after what its agent is told of it (`ItemDesk`).
        case .withdraw: return RegistroEvent(at: now, .closed(item: item, reason: .withdrawn, by: device))
        }
    }
}
