import Foundation

/// The tabs at the foot of the app, in order: the one list of them (28/11/2026,
/// «a bar of icons at the bottom: sessions, messages, today, and then what we
/// add»). A new tab is a new case here, and its page in `RootView`.
enum AppTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    /// The lights: every session as a lamp, the way into the one that needs you.
    case sessions
    /// The Registro's Inbox: what waits on the person, every machine's (ADR-69).
    case inbox
    /// The day's readings and where the person left off. Never rings.
    case today

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sessions: return "Sessions"
        case .inbox: return "Inbox"
        case .today: return "Today"
        }
    }

    /// SF Symbols, as the mocks draw them: the lamps, the tray, the sun.
    var systemImage: String {
        switch self {
        case .sessions: return "circle.grid.2x2"
        case .inbox: return "tray"
        case .today: return "sun.max"
        }
    }

    var accessibilityIdentifier: String { "tab.\(rawValue)" }
}
