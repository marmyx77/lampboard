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
        /// A probe of a problem ran. `ok` nil means the probe itself erred.
        case probe(identityKey: String, ok: Bool?)
        /// An answer bound to the item's id: an option, the item's Reply…, the
        /// marker. `seq` is the conversation's position the person read.
        case answered(item: String, option: String?, text: String?, seq: Int?, device: String)
        /// A message the person typed in the conversation, not bound to an item:
        /// it may answer, it does not close (B3).
        case freeMessage(session: String)
        /// The agent says its question is settled, after a free message.
        case resolved(item: String, by: String)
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
    }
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
