import Foundation

/// The last four terminals opened (H1.1-5, D162 «the Hub keeps the last four
/// attached»), as the phone keeps them: each with its own view, so its screen is
/// there at once when it comes back, while only the one on screen holds a tmux
/// client. Off screen a terminal is parked: its client gives the size back and
/// detaches, as the background does (Q7), and it attaches again when it is shown.
/// A fifth closes the one used longest ago. One per session, shared by the windows.
@MainActor
final class TerminalPool {
    static let capacity = 4

    private var held: [String: TerminalSession] = [:]
    /// The sessions, the one used longest ago first.
    private(set) var order: [String] = []

    /// The session's terminal: the one kept, back from being parked, or a new one
    /// from `make` (nil when there can be none). One that ended is replaced.
    func checkout(_ sessionId: String, make: () -> TerminalTransport?) -> TerminalSession? {
        if let kept = held[sessionId] {
            if kept.closedReason == nil {
                touch(sessionId)
                kept.unpark()
                return kept
            }
            close(sessionId)
        }
        guard let transport = make() else { return nil }
        let session = TerminalSession(transport: transport)
        held[sessionId] = session
        touch(sessionId)
        while order.count > Self.capacity, let oldest = order.first(where: { $0 != sessionId }) {
            close(oldest)
        }
        return session
    }

    /// Off screen: kept, its client given back.
    func park(_ sessionId: String) {
        held[sessionId]?.park()
    }

    func close(_ sessionId: String) {
        held.removeValue(forKey: sessionId)?.close()
        order.removeAll { $0 == sessionId }
    }

    func closeAll() {
        for id in order { close(id) }
    }

    func session(_ sessionId: String) -> TerminalSession? { held[sessionId] }

    private func touch(_ sessionId: String) {
        order.removeAll { $0 == sessionId }
        order.append(sessionId)
    }
}
