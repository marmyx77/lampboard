// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/services/inbox-dismissals.ts the unread count with no bodies;
// server/src/routes/inbox-mine.ts its bounds (100 tasks, 200 runs); server/src/services/inbox-mine-read.ts
// a part that failed is said, never «verified». MIT, Copyright (c) 2025 Paperclip AI. Changed:
// over the Registro's Inbox. See Ported/PAPERCLIP.md.
import Foundation

/// What a badge needs, and nothing more (A-A34).
public struct InboxCounts: Equatable, Sendable, Codable {
    public static let tasksMost = 100
    public static let runsMost = 200

    public var needsYou = 0
    public var broken = 0
    public var fyi = 0
    /// Not seen yet by the person.
    public var unread = 0
    /// The parts that could not be read: the counts are then a lower bound, said so.
    public var notRead: [String] = []

    public var complete: Bool { notRead.isEmpty }

    // theirs: server/src/services/inbox-dismissals.ts the unread count at dadbc495
    public static func of(_ inbox: RegistroInbox, state: RegistroState, notRead: [String] = []) -> InboxCounts {
        var out = InboxCounts(notRead: notRead.sorted())
        for row in inbox.rows {
            switch row.section {
            case .needsYou: out.needsYou += 1
            case .broken: out.broken += 1
            case .fyi: out.fyi += 1
            case .history: continue
            }
            if state[row.id]?.seenAt == nil { out.unread += 1 }
        }
        return out
    }

    /// A list the person reads at once: never more than its bound, the newest first.
    // theirs: server/src/routes/inbox-mine.ts its bounds at dadbc495
    public static func bounded<T>(_ items: [T], most: Int, newest: (T, T) -> Bool) -> (items: [T], more: Bool) {
        let sorted = items.sorted(by: newest)
        return (Array(sorted.prefix(most)), sorted.count > most)
    }

    public var line: String {
        "\(needsYou) need you, \(broken) broken, \(fyi) to know, \(unread) not seen" + (complete ? "" : "; at least: \(notRead.joined(separator: ", ")) could not be read")
    }
}
