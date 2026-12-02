// Ported from Paperclip (github.com/paperclipai/paperclip), ui/src/lib/blockedInbox.ts at
// dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: our eight reasons of waiting
// (`WaitingReason`) where theirs are six. See Ported/PAPERCLIP.md.
import Foundation

/// Somebody's work that is stopped, as Waiting lists it (A-U13).
public enum InboxBlocked {

    typealias Row = RegistroInboxJSON.RowPayload

    /// Waits for the person, who can end it now.
    public static func isYours(_ reason: WaitingReason?) -> Bool {
        switch reason {
        case .question?, .approval?, .credential?, .review?, .userStop?: return true
        case .dependency?, .providerLimit?, .budget?, nil: return false
        }
    }

    public static func label(_ reason: WaitingReason?) -> String {
        switch reason {
        case .question?: return "an answer"
        case .approval?: return "your yes"
        case .credential?: return "a key"
        case .review?: return "a review"
        case .userStop?: return "you, who stopped it"
        case .dependency?: return "other work"
        case .providerLimit?: return "its account's limit"
        case .budget?: return "its cap"
        case nil: return "its manager"
        }
    }

    /// «Waits for you: Payment keys», «Waits for work by writer».
    static func words(_ row: Row) -> (text: String, you: Bool) {
        let reason = row.facts?.waiting.flatMap(WaitingReason.init(rawValue:))
        // Passed up to a manager first: theirs until their window ends, then the person's (A-U13).
        if isYours(reason), let manager = row.facts?.passedTo { return ("Waits for \(manager): " + label(reason), false) }
        if isYours(reason) { return ("Waits for you: " + label(reason), true) }
        if let given = row.facts?.givenTo { return ("Waits for work by " + given, false) }
        return ("Waits for " + label(reason), false)
    }

    /// Yours first, then the longest stopped; the same by their ids.
    static func ordered(_ rows: [Row]) -> [Row] {
        rows.sorted { a, b in
            let x = words(a).you, y = words(b).you
            if x != y { return x }
            let s = a.facts?.openedAt ?? a.time, t = b.facts?.openedAt ?? b.time
            return s != t ? s < t : a.id < b.id
        }
    }
}
