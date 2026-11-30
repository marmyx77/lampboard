import Foundation
import LampBoardCore

/// The team pages' and Usage's now: the real one, or, under a fake home, the moment a
/// test set with the wish `{"clock": "<ISO 8601>"}`, so that a picture is drawn at the
/// mock's morning and «Monday 00:00» reads as it does there, whatever day it is run.
enum HubClock {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var fixed: Date?

    static func now() -> Date {
        lock.lock(); defer { lock.unlock() }
        return fixed ?? Date()
    }

    /// Only a fake home may stop the clock; nil lets it go again.
    static func set(_ date: Date?) {
        guard AppConfig.isUsingHomeOverride else { return }
        lock.lock(); defer { lock.unlock() }
        fixed = date
    }
}
