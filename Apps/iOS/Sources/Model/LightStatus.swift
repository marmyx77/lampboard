// W1: replace with LampBoardCore (SessionStatus)
import Foundation

/// The six states of a lamp, as the Mac's `SessionStatus` defines them.
///
/// A copy, kept word for word where it matters (labels, ranks, which one
/// blinks), because the phone shows the same lamps and must never disagree
/// with the panel about what a colour means. Green does not mean "all good":
/// it means there is an answer nobody has read yet.
enum LightStatus: String, CaseIterable, Codable, Sendable, Equatable {
    case idle
    case working
    case waiting
    case awaiting
    case ready
    case failed

    /// The words a person reads (the 1.1 glossary, D128).
    var label: String {
        switch self {
        case .idle: return "resting"
        case .working: return "working"
        case .waiting: return "paused"
        case .awaiting: return "needs you"
        case .ready: return "done"
        case .failed: return "stopped"
        }
    }

    /// Lower is more urgent. Used to pick a project's lamp, never to order rows (D23).
    var urgencyRank: Int {
        switch self {
        case .awaiting: return 0
        case .ready: return 1
        case .failed: return 2
        case .working: return 3
        case .waiting: return 4
        case .idle: return 5
        }
    }

    /// Only the state that blocks the work blinks.
    var shouldBlink: Bool { self == .awaiting }

    /// The turn is over and the next move is the person's.
    var isWaitingOnPerson: Bool {
        switch self {
        case .ready, .awaiting, .failed, .idle: return true
        case .working, .waiting: return false
        }
    }

    /// Something the person has not seen yet, which opening the session consumes.
    var clearsOnFocus: Bool {
        switch self {
        case .ready, .awaiting, .failed: return true
        case .idle, .working, .waiting: return false
        }
    }

    /// The legend's order: what needs you, then what is busy, then what is quiet.
    static let legendOrder: [LightStatus] = [.ready, .awaiting, .working, .waiting, .idle, .failed]

    /// One sentence per state, from the Mac's legend.
    var meaning: String {
        switch self {
        case .ready:
            return "There is an answer here you have not read. Opening the row consumes it."
        case .awaiting:
            return "Claude is blocked on a decision of yours: a permission, or a dialog. This one blinks, and it is the only one that does."
        case .working:
            return "Thinking, or running a tool. The time on the right is how long it has been at it."
        case .waiting:
            return "The turn is over and nothing needs you: background work is still registered and will wake the session when it lands."
        case .idle:
            return "Resting: a grey ring. Nothing to read, nothing to answer. After twelve hours at rest a row folds into the «Resting» line at the foot of the column."
        case .failed:
            return "The turn ended without an answer: interrupted, or it hit an error. The right-hand cell says which."
        }
    }
}
