import Foundation
import LampBoardCore

/// The six states of a lamp: the Mac's own `SessionStatus`, from the Core (D173),
/// so the phone can never disagree with the panel about what a colour means.
/// Green does not mean "all good": it means there is an answer nobody has read yet.
typealias LightStatus = SessionStatus

/// What the phone's legend adds to the Core's states.
extension SessionStatus {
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
