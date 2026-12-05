import Foundation

/// What the Hub shows of one machine's link, from how it is heard (items 45, 80, 99): whether it
/// answers, whether it is connecting, and the «can't check» the link itself puts on the Inbox past
/// the minute — taken back the moment the link is heard again, not left until the next Inbox.
public struct LinkShown: Equatable, Sendable {

    /// What to carry out now.
    public struct Said: Equatable, Sendable {
        /// The Inbox says «Connecting to lampd…».
        public var connecting: Bool
        /// The machine answers: what is asked of it can be sent.
        public var healthy: Bool
        /// Set the Inbox's «can't check» to this; nil leaves it as it is.
        public var cantCheck: Bool?
    }

    public private(set) var hearing: LinkHearing
    /// This link set the Inbox's «can't check», and nothing has said otherwise since.
    public private(set) var markedCantCheck = false

    public init(startedAt: Date) { hearing = LinkHearing(startedAt: startedAt) }

    public mutating func heard(_ healthy: Bool, at: Date) { hearing.heard(healthy, at: at) }

    /// A new Inbox came from the machine: its own word on checking replaces the link's.
    public mutating func inboxArrived() { markedCantCheck = false }

    /// The state now, and what changes on the Inbox. `inbox` is what the machine's last Inbox says
    /// of checking: the link marks «can't check» only over an Inbox that said it could.
    public mutating func settle(now: Date, inbox cantCheck: Bool? = false) -> Said {
        switch hearing.state(now: now) {
        case .heard:
            let undo = markedCantCheck && hearing.quietSince == nil
            if undo { markedCantCheck = false }
            return Said(connecting: false, healthy: true, cantCheck: undo ? false : nil)
        case .connecting:
            return Said(connecting: true, healthy: false, cantCheck: nil)
        case .silent:
            let mark = !markedCantCheck && cantCheck == false
            if mark { markedCantCheck = true }
            return Said(connecting: false, healthy: false, cantCheck: mark ? true : nil)
        }
    }

    /// When to settle again if nothing is heard.
    public func nextChange(now: Date) -> Date? { hearing.nextChange(now: now) }
}
