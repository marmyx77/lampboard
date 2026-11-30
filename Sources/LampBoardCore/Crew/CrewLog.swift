import Foundation

/// A run's log as the Log tab draws it (approved mock 4).
public enum CrewLog {

    public enum Look: String, Sendable { case say, tool, error, quiet }

    public struct Line: Equatable, Sendable, Identifiable {
        public var id: String
        public var time: String
        public var look: Look
        public var text: String
    }

    /// How many are kept on the page: what came before is asked for again.
    public static let kept = 2_000

    public static func line(_ entry: RunLogEntry, clock: CrewWords.Clock = .init()) -> Line {
        let words = entry.tool.map { entry.text.isEmpty ? $0 : "\($0) \(entry.text)" } ?? entry.text
        let look: Look
        switch entry.kind {
        case .tool: look = .tool
        case .error, .stderr: look = .error
        case .given, .start, .note, .thinking: look = .quiet
        case .say, .output, .out, .result: look = .say
        }
        return Line(id: "\(entry.seq).\(entry.part)", time: clock.hms(entry.at), look: look, text: words + (entry.cut.map { " … \($0) characters more" } ?? ""))
    }

    /// Under the log: what it is now.
    public static func foot(_ page: RunLogPage, reachable: Bool, clock: CrewWords.Clock = .init()) -> String {
        if !reachable { return "As of \(clock.hm(page.asOf))." }
        switch page.state {
        case .live: return "Live, kept for \(page.keptDays) days."
        case .complete: return "Complete. Kept for \(page.keptDays) days."
        case .cut: return "It ended without a last word" + (page.lastAt.map { ", at \(clock.hm($0))" } ?? "") + "."
        case .none: return ""
        case .gone: return "The log was kept for \(page.keptDays) days."
        case .unknown: return "As of \(clock.hm(page.asOf))."
        }
    }

    /// What cannot be read of it.
    public static func damage(_ page: RunLogPage, clock: CrewWords.Clock = .init()) -> String? {
        guard let first = page.damaged.first else { return nil }
        return "Part of it cannot be read" + (first.at.map { ", after \(clock.hm($0))" } ?? "") + "."
    }

    static let ordinals = ["First", "Second", "Third", "Fourth", "Fifth", "Sixth", "Seventh", "Eighth"]

    /// «First try», «Second try».
    public static func tryLabel(_ n: Int) -> String { n >= 1 && n <= ordinals.count ? ordinals[n - 1] + " try" : "Try \(n)" }

    public static let empty = "Nothing written yet."
    public static let noMatch = "Nothing matches."
}
