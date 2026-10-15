// W1: replace with LampBoardCore (ShortSpan, CompactDuration)
import Foundation

/// How long ago, in one number and one letter, never more than two digits.
/// A copy of the Mac's `ShortSpan`: `45s`, `12m`, `99m`, `1.5h`, `14h`, `3d`, `2w`, `1y`.
enum ShortSpan {

    static func label(seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        if total < 60 { return "\(total)s" }

        let minutes = total / 60
        if minutes < 100 { return "\(minutes)m" }

        if minutes < 600 {
            let tenths = (minutes * 10 + 30) / 60
            return "\(tenths / 10).\(tenths % 10)h"
        }

        let hours = minutes / 60
        if hours < 48 { return "\(hours)h" }

        let days = hours / 24
        if days < 14 { return "\(days)d" }

        let weeks = days / 7
        if weeks < 52 { return "\(weeks)w" }

        return "\(min(days / 365, 99))y"
    }

    /// A moment in the future is a clock skew of a few seconds, read as "now".
    static func label(since moment: Date, now: Date) -> String {
        label(seconds: max(0, now.timeIntervalSince(moment)))
    }
}
