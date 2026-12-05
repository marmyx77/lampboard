import Foundation

/// The Hub column's foot (decided 5 December 2026): Routines, Made and Usage as
/// icons, each named on hover and to VoiceOver, and «I'm away» apart on the
/// right as a pill with a moon. The identifiers stay what the UI tests find.
public enum ColumnFootWords {
    public struct Link: Equatable, Sendable {
        /// Said on hover and to VoiceOver; never drawn.
        public let name: String
        /// An SF Symbol.
        public let symbol: String
        public let id: String
    }

    /// «Recurring» until 5 December 2026: the place keeps its old identifier.
    public static let routines = Link(name: "Routines", symbol: "arrow.triangle.2.circlepath", id: "hub.column.recurring")
    public static let made = Link(name: "Made", symbol: "tray.full", id: "hub.column.made")
    public static let usage = Link(name: "Usage", symbol: "chart.bar", id: "hub.column.usage")
    /// In the order they stand, left to right.
    public static let all = [routines, made, usage]

    public struct Away: Equatable, Sendable {
        public let text: String
        public let symbol: String
        /// Filled with the accent while away.
        public let filled: Bool
    }

    public static let awayID = "hub.column.away"

    public static func away(_ isAway: Bool) -> Away {
        isAway ? Away(text: "Away · I'm back", symbol: "moon.fill", filled: true) : Away(text: "I'm away", symbol: "moon", filled: false)
    }
}
