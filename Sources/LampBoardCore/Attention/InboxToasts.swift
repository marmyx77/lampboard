// After Paperclip (github.com/paperclipai/paperclip) at dadbc495, doc/TOASTS.md: a toast for
// what involves the person themselves, never for the rest; none for what is on screen. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: a system notification of the Mac in a toast's place,
// asked of the rows the machines send. See Ported/PAPERCLIP.md.
import Foundation

/// Which of the Inbox's arrivals the person is told of (A-U19): what is addressed to them by
/// name, new in To do, told once; never the one on screen, never on the first look.
public struct InboxToasts: Sendable, Equatable {
    /// What was in To do at the last look; nil before the first one, when nothing is news.
    public private(set) var known: Set<String>?
    /// Told already.
    public private(set) var told: Set<String> = []

    public init() {}

    /// The reasons that are the person's own: somebody turned to them (`ItemAudience.Reason`).
    static let personal: Set<String> = ["addressee", "reviewer", "assignee", "requester", "conversation", "budget_owner"]

    public static func isPersonal(_ row: RegistroInboxJSON.RowPayload) -> Bool {
        row.facts?.whyYou.map(personal.contains) ?? false
    }

    /// The rows to tell of now.
    /// - Parameters:
    ///   - rows: To do as the machines send it.
    ///   - onScreen: the item open in front of the person, when the Inbox is visible.
    public mutating func arrived(_ rows: [RegistroInboxJSON.RowPayload], onScreen: String?) -> [RegistroInboxJSON.RowPayload] {
        let todo = rows.filter { $0.view == .todo && !$0.isQuiet }
        let ids = Set(todo.map(\.id))
        defer {
            known = ids
            // What left To do may be told again when it comes back.
            told.formIntersection(ids)
        }
        guard let known else { return [] }
        let due = todo.filter { !known.contains($0.id) && !told.contains($0.id) && $0.id != onScreen && Self.isPersonal($0) }
        told.formUnion(due.map(\.id))
        return due
    }
}
