import Foundation
import LampBoardCore

/// The causes that are not in a director's digest, at each look (lane C): dependencies,
/// children, stalls, timers, and the wakes of the other roles.
extension TeamWaker {
    /// Whether lampd runs the roles that are not directors: a word of its own, off (lane C).
    static func runsRoles(_ paths: LampDPaths) -> Bool { false }

    func roles(now: Date, enabled: Set<String>, teams: TeamsConfig, stopped: Bool, projectStopped: (String) -> Bool) -> [String: Wake] { [:] }
}

extension WakeDesk {
    /// The next moment a timer of a role is due (E-W21).
    static func nextTimer(_ tx: StoreTransaction, after: Date) throws -> Date? { nil }
}
