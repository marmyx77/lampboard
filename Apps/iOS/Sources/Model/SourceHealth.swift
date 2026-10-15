import Foundation

/// How one source stands, as the store last heard it.
struct SourceStatus: Sendable, Equatable {
    let sourceId: String
    let name: String
    /// When the state the phone holds was true on the source.
    let stateAt: Date?
    let reachable: Bool
    /// Since when it has not answered, when it does not.
    let unreachableSince: Date?
}

/// One line of the problem strip.
struct SourceIssue: Identifiable, Sendable, Equatable {
    enum Kind: Sendable, Equatable { case unreachable, stale }
    let sourceId: String
    let kind: Kind
    let text: String
    var id: String { sourceId + ":" + (kind == .unreachable ? "u" : "s") }
}

/// The problem strip (L.F10): a source that cannot be reached, or a state too old
/// to trust. A silent machine keeps its rows, grey with their age, never an empty list (D21).
enum SourceHealth {

    /// A ping every 15 s; one lost ping lights nothing, two do (E13: 2 × interval + 5 s).
    static let pingInterval: TimeInterval = 15
    static var staleAfter: TimeInterval { 2 * pingInterval + 5 }

    static func issues(_ sources: [SourceStatus], now: Date, calendar: Calendar = .current) -> [SourceIssue] {
        sources.compactMap { source in
            if !source.reachable {
                let since = source.unreachableSince ?? source.stateAt ?? now
                var text = "\(source.name) unreachable for \(ShortSpan.label(since: since, now: now))"
                if let at = source.stateAt { text += " · rows from \(clock(at, calendar: calendar))" }
                return SourceIssue(sourceId: source.sourceId, kind: .unreachable, text: text)
            }
            if let at = source.stateAt, now.timeIntervalSince(at) > staleAfter {
                return SourceIssue(sourceId: source.sourceId, kind: .stale,
                                   text: "\(source.name): state is \(ShortSpan.label(since: at, now: now)) old")
            }
            return nil
        }
    }

    /// Sources whose rows are drawn grey: what they show may no longer be true.
    static func dimmed(_ sources: [SourceStatus], now: Date) -> Set<String> {
        Set(issues(sources, now: now).map(\.sourceId))
    }

    private static func clock(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}
