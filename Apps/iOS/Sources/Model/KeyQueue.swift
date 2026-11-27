import Foundation

/// What needs you, worked from an iPad's keyboard as the Mac's panel works its
/// queue (D74, L.I3): `J` and `K` move along it, `O` opens, `A` and `D` answer
/// a permission the phone can answer (Allow, Deny) or else open the session's
/// terminal, where the person answers (no answer goes over the network in v1).
/// A session can be acted on only 600 ms after it came into the queue: the one
/// accident a queue invites is a card appearing the instant before a key meant
/// for another.
struct KeyQueue: Equatable, Sendable {
    static let armDelay: TimeInterval = 0.6

    enum Key: String, CaseIterable, Sendable {
        case next = "j", previous = "k", open = "o", allow = "a", deny = "d"
    }

    /// The session the keys are on.
    private(set) var cursor: String?
    /// The queue as last seen, in its order.
    private(set) var ids: [String] = []
    /// When each session of the queue was first seen in it.
    private var since: [String: Date] = [:]

    /// The queue changed (or not): the cursor stays on its session while it is
    /// queued, and otherwise goes to the first.
    mutating func update(_ queue: [String], now: Date) {
        for id in queue where since[id] == nil { since[id] = now }
        since = since.filter { queue.contains($0.key) }
        ids = queue
        if let cursor, queue.contains(cursor) { return }
        cursor = queue.first
    }

    /// `J` or `K`: the next or the previous session, without wrapping.
    mutating func move(_ step: Int) {
        guard !ids.isEmpty else { cursor = nil; return }
        let at = cursor.flatMap { ids.firstIndex(of: $0) } ?? 0
        cursor = ids[min(max(at + step, 0), ids.count - 1)]
    }

    /// Whether the cursor's session has been in the queue long enough to act on.
    func armed(now: Date) -> Bool {
        guard let cursor, let first = since[cursor] else { return false }
        return now.timeIntervalSince(first) >= Self.armDelay
    }

    /// 1-based place of the cursor, for «2 of 3».
    var place: (index: Int, of: Int)? {
        guard let cursor, let index = ids.firstIndex(of: cursor) else { return nil }
        return (index + 1, ids.count)
    }
}
