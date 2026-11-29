import Foundation

/// What the pickers of a role offer, in one vocabulary (the mock's): the team's
/// sheet and *Add role* on the project page drew the same form in two (P41).
/// `TeamChange.runs` and `TeamLive.how` keep their own words: they are sentences.
public enum TeamPickers {

    public struct Choice<Value: Equatable & Sendable>: Equatable, Sendable {
        public let label: String
        public let value: Value
    }

    /// When a role wakes: when asked (0), or every so many minutes.
    public static let whens: [Choice<Int>] = [
        Choice(label: "When you ask", value: 0), Choice(label: "Every 10 min", value: 10), Choice(label: "Every hour", value: 60),
        Choice(label: "Every 2 hours", value: 120), Choice(label: "Every night", value: 1440),
    ]

    public static func runs(_ runs: RoleSettings.Runs) -> String {
        switch runs {
        case .task: return "Per task, then ends"
        case .tmux: return "Keeps running in tmux"
        case .terminal: return "Ends when its terminal closes"
        }
    }

    public static let runs: [Choice<RoleSettings.Runs>] = RoleSettings.Runs.allCases.map { Choice(label: runs($0), value: $0) }

    /// `attended`: a session open in front of the person, the only one that can ask.
    public static func permissions(attended: Bool) -> [Choice<RoleSettings.Permissions>] {
        [Choice(label: "Skip permissions", value: .skip),
         Choice(label: attended ? "Settings' mode" : "Settings' mode, deny instead of asking", value: .deny)]
            + (attended ? [Choice(label: "Ask every time", value: .ask)] : [])
    }
}
