import Foundation

/// A button of the new Inbox: what it says, and what pressing it does. Every screen
/// draws these, and none is drawn that does nothing.
public struct ItemButton: Sendable, Equatable, Identifiable {

    public enum Act: Sendable, Equatable {
        // Said to its agent: held six seconds.
        case option(String), prior, pictures, give(String), already, notMine
        // Done at once.
        case did, step, drop, tick(Int, Bool), snooze(Date), wake, restore, keep, reopen, undo, change, retry(String?), close, clear, putAway, accept, split, run, join(String)
        // The person's verdict on work in review (A-A18); changes carry the words written below.
        case approve, askChanges, sendBack
        // Here, and nowhere else.
        case cancel, sendNow, next, resend, discard, again(String), copy(Int), popGive, popSnooze, popMore, popJoin
        // Out of the Inbox.
        case link(URL), conversation, start, resume, show(String)
    }

    public enum Style: Sendable { case primary, plain, ghost }

    public var act: Act
    public var title: String
    /// The small words beside or under it.
    public var small: String?
    public var style: Style
    public var enabled: Bool

    public init(_ act: Act, _ title: String, small: String? = nil, style: Style = .plain, enabled: Bool = true) {
        self.act = act
        self.title = title
        self.small = small
        self.style = style
        self.enabled = enabled
    }

    /// One of several of the same kind, as it is drawn.
    public var drawn: String { id + "|" + title }

    public var id: String {
        switch act {
        case .option(let id): return "option." + id
        case .prior: return "prior"
        case .pictures: return "pictures"
        case .give(let to): return "give." + GiveTarget.name(of: to)
        case .already: return "already"
        case .notMine: return "notmine"
        case .did: return "did"
        case .step: return "step"
        case .drop: return "drop"
        case .tick(let n, _): return "tick.\(n)"
        case .snooze: return "snooze.\(title)"
        case .wake: return "wake"
        case .restore: return "restore"
        case .keep: return "keep"
        case .reopen: return "reopen"
        case .undo: return "undo"
        case .change: return "change"
        case .retry(nil): return "retry"
        case .retry(let to?): return "retry." + GiveTarget.name(of: to)
        case .close: return "close"
        case .clear: return "clear"
        case .putAway: return "putAway"
        case .accept: return "acceptUnverified"
        case .split: return "split"
        case .run: return "run"
        case .join(let to): return "join." + to
        case .approve: return "approve"
        case .askChanges: return "requestChanges"
        case .sendBack: return "sendBack"
        case .cancel: return "cancel"
        case .sendNow: return "sendNow"
        case .next: return "next"
        case .resend: return "resend"
        case .discard: return "discard"
        case .again: return "again"
        case .copy(let n): return "copy.\(n)"
        case .popGive: return "give"
        case .popSnooze: return "snooze"
        case .popMore: return "more"
        case .popJoin: return "join"
        case .link: return "link"
        case .conversation: return "open"
        case .start: return "start"
        case .resume: return "resume"
        case .show(let id): return "show." + id
        }
    }
}

/// The box that says where the person's words are, or how the item ended.
public struct InboxTripBox: Sendable, Equatable {

    public enum Tone: String, Sendable { case plain, bad, good }
    public enum Icon: Sendable { case check, moon, box }

    /// One of the rail's four.
    public struct Stop: Sendable, Equatable {
        public enum Tone: String, Sendable { case none, on, no }
        public var text: String
        public var tone: Tone
        /// The one being waited for.
        public var now: Bool
        public init(_ text: String, _ tone: Tone = .none, now: Bool = false) {
            self.text = text
            self.tone = tone
            self.now = now
        }
    }

    public var tone: Tone
    public var icon: Icon?
    public var title: String
    /// Quiet, after the title: on whose word.
    public var aside: String?
    public var buttons: [ItemButton]
    public var text: String?
    public var rail: [Stop]

    public init(_ tone: Tone = .plain, icon: Icon? = nil, title: String, aside: String? = nil, buttons: [ItemButton] = [], text: String? = nil,
                rail: [Stop] = []) {
        self.tone = tone
        self.icon = icon
        self.title = title
        self.aside = aside
        self.buttons = buttons
        self.text = text
        self.rail = rail
    }
}
