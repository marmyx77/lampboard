import Foundation

/// A run's log held whole, paged as lampd pages it: its end first and what came before
/// a click away, only the kinds and words asked for, each try its own log. The machine
/// «test» answers the Log tab with it, so its controls show what they do (verifier five).
public enum CrewLogServe {

    /// Entries in a page, as the Log tab is given them.
    public static let size = 10

    /// - Returns: nil when no page of that run, and of that try, is held.
    public static func page(_ pages: [RunLogPage], _ query: RunLogQuery, size: Int = CrewLogServe.size) -> RunLogPage? {
        let ofRun = pages.filter { $0.run == query.run }
        guard let held = query.attempt.flatMap({ want in ofRun.first { $0.attempt == want } }) ?? ofRun.max(by: { $0.attempt < $1.attempt }) else { return nil }
        let find = query.find?.lowercased()
        let taken = held.entries.filter { entry in
            (query.show ?? .all).takes(entry.kind)
                && (find.map { (entry.text + " " + (entry.tool ?? "")).lowercased().contains($0) } ?? true)
        }
        var window: [RunLogEntry]
        if let from = query.from { window = taken.filter { $0.seq >= from } }
        else if let before = query.before { window = Array(taken.filter { $0.seq < before }.suffix(size)) }
        else { window = Array(taken.suffix(size)) }
        if query.from != nil { window = Array(window.prefix(size)) }
        var out = held
        out.entries = window
        out.unfinished = query.from == nil && query.before == nil ? held.unfinished : []
        let first = window.first?.seq ?? query.before ?? 0
        out.start = taken.contains { $0.seq < first } ? first : 0
        out.earlier = out.start > 0
        out.next = max(held.next, (held.entries.last?.seq ?? 0) + 1)
        return out
    }
}
