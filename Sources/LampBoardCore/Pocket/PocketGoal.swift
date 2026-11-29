import Foundation

/// A project's one goal: its card, its sheets, and what they refuse.
extension Pocket {

    public struct GoalCard: Equatable, Sendable {
        public var text: String
        public var current: String?
        public var of: String?
        /// 0…1; nil with no number to draw.
        public var bar: Double?
        public var state: String
        public var tone: Tone
        public var foot: String

        public enum Tone: String, Sendable { case plain, info, good }
    }

    public static func words(_ state: Goal.State) -> String {
        switch state {
        case .planned: return "Planned"
        case .active: return "Going"
        case .achieved: return "Reached"
        case .cancelled: return "Dropped"
        }
    }

    public static func card(_ goal: Goal) -> GoalCard {
        let foot = [goal.by.map { "by " + Clock.day($0) }, goal.owner.map { "\($0) looks after it" }].compactMap { $0 }.joined(separator: " · ")
        let of = goal.target.map { "of " + number($0) + (goal.measure.map { " \($0)" } ?? "") }
        return GoalCard(text: goal.text, current: goal.current.map(number), of: of ?? goal.measure, bar: share(goal), state: words(goal.state),
                        tone: goal.state == .achieved ? .good : goal.state == .active ? .info : .plain, foot: foot)
    }

    static func share(_ goal: Goal) -> Double? {
        guard let current = goal.current, let target = goal.target, target > 0, current.isFinite else { return nil }
        return min(1, max(0, current / target))
    }

    /// Beside the project's name in the column: «72%»; nothing when it is not known.
    public static func percent(_ goal: Goal) -> String? { share(goal).map { "\(Int(($0 * 100).rounded()))%" } }

    public static let noGoal = (title: "No goal yet", text: "One sentence and one number. Every role reads it before it works.", button: "Add a goal")
    public static let noWork = "Nothing yet. A task can name it, or takes it from the project."
    /// Under Save.
    public static let readNext = "Roles read it from their next run."

    public enum Entry: Equatable, Sendable {
        case ok(Double)
        case refused(String)
    }

    /// A new number: the one that stands when nothing is written.
    public static func reading(_ text: String, _ goal: Goal) -> Entry {
        let words = text.trimmed
        if words.isEmpty { return goal.current.map(Entry.ok) ?? .refused("A number.") }
        guard let value = plain(words) else { return .refused("A number.") }
        return .ok(value)
    }

    /// Reached by itself, when the number is there.
    public static func after(_ value: Double, _ goal: Goal) -> (state: Goal.State, said: String) {
        if let target = goal.target, value >= target { return (.achieved, "Reached") }
        return (goal.state, "Saved")
    }

    /// Digits, one point: what a person writes, and nothing a machine reads as something else.
    static func plain(_ text: String) -> Double? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }), let value = Double(text), value.isFinite else { return nil }
        return value
    }

    /// The sheet that makes or changes one.
    public struct GoalDraft: Equatable, Sendable {
        public var text: String
        public var measure: String
        public var target: String
        /// `yyyy-MM-dd`, or empty.
        public var by: String
        public var state: Goal.State
        /// Empty for nobody.
        public var owner: String

        public init(_ goal: Goal? = nil) {
            text = goal?.text ?? ""
            measure = goal?.measure ?? ""
            target = goal?.target.map(number) ?? ""
            by = goal?.by ?? ""
            state = goal?.state ?? .planned
            owner = goal?.owner ?? ""
        }

        public static let maxText = 4000, maxMeasure = 200

        /// Why it cannot be saved, or nil: the engine's own rules, said before it is asked.
        public var problem: String? {
            let said = text.trimmed, counted = measure.trimmed, upTo = target.trimmed
            if said.isEmpty { return "Say it in one sentence." }
            if said.contains(where: \.isNewline) || counted.contains(where: \.isNewline) { return "One line." }
            if said.count > Self.maxText { return "At most \(Self.maxText) characters." }
            if counted.count > Self.maxMeasure { return "At most \(Self.maxMeasure) characters for what it is counted in." }
            if !upTo.isEmpty, plain(upTo) == nil { return "A number." }
            if !upTo.isEmpty, counted.isEmpty { return "A number needs what it is counted in." }
            return nil
        }
    }
}
