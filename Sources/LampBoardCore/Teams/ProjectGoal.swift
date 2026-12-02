// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/goals.ts and packages/shared/src/runner-goal.ts at dadbc495
// (the record, the objective's bounds). MIT, Copyright (c) 2025 Paperclip AI. Changed:
// one measurable goal per project, no hierarchy; a measure with its target and where
// it stands. See Ported/PAPERCLIP.md.
import Foundation

// theirs: server/src/services/goals.ts#goalService at dadbc495
/// A project's one goal (T-G01): what it is for, how it is measured, where it stands.
public struct ProjectGoal: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable, CaseIterable { case planned, active, achieved, cancelled }

    public static let maxWords = 4000
    public static let maxMeasure = 200

    public var text: String
    public var measure: String?
    public var target: Double?
    public var current: Double?
    /// The day it is wanted by, `yyyy-MM-dd`.
    public var by: String?
    public var status: Status
    /// The role that answers for it.
    public var owner: String?
    public var updatedAt: Date
    /// Grows at every change: a word on an older one is refused.
    public var revision: Int
    /// The project whose goal this one serves, on the same machine (T-G05).
    public var parent: String?

    public init(text: String, measure: String? = nil, target: Double? = nil, current: Double? = nil, by: String? = nil,
                status: Status = .active, owner: String? = nil, updatedAt: Date, revision: Int = 1, parent: String? = nil) {
        self.parent = parent
        self.text = text
        self.measure = measure
        self.target = target
        self.current = current
        self.by = by
        self.status = status
        self.owner = owner
        self.updatedAt = updatedAt
        self.revision = revision
    }

    // theirs: packages/shared/src/validators/goal.ts#createGoalSchema at dadbc495
    /// What is wrong with it; empty when nothing.
    public func problems(roles: [String]? = nil) -> [String] {
        var out: [String] = []
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if words.isEmpty { out.append("a goal says what it is") }
        // It is said on one line, also to the director: a line of its own could be taken for another's.
        for (name, value) in [("the goal", text), ("the measure", measure ?? "")] where value.contains(where: \.isNewline) || value.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            out.append("\(name) is one line")
        }
        if words.count > Self.maxWords { out.append("a goal is \(Self.maxWords) characters at most") }
        if (measure ?? "").count > Self.maxMeasure { out.append("the measure is \(Self.maxMeasure) characters at most") }
        if target != nil, ProbeEnvironment.blank(measure) { out.append("a target needs its measure") }
        if current != nil, target == nil { out.append("where it stands needs its target") }
        for number in [target, current].compactMap({ $0 }) where !number.isFinite { out.append("\(number) is not a number") }
        if let by, Self.day(by) == nil { out.append("\(by) is not a day (yyyy-MM-dd)") }
        if let owner, let roles, !roles.contains(owner) { out.append("\(owner) is not a role of the project") }
        return out
    }

    static func day(_ text: String) -> Date? {
        guard text.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        f.isLenient = false
        return f.date(from: text)
    }

    /// A change of some fields; `nil` leaves one, an empty text clears it.
    public struct Edit: Equatable, Sendable {
        public var text: String?
        public var measure: String?
        public var target: String?
        public var current: String?
        public var by: String?
        public var status: Status?
        public var owner: String?
        /// The project whose goal it serves; empty: none.
        public var parent: String?
        /// The revision it was read at.
        public var expecting: Int?
        public init(text: String? = nil, measure: String? = nil, target: String? = nil, current: String? = nil, by: String? = nil,
                    status: Status? = nil, owner: String? = nil, parent: String? = nil, expecting: Int? = nil) {
            self.parent = parent
            self.text = text
            self.measure = measure
            self.target = target
            self.current = current
            self.by = by
            self.status = status
            self.owner = owner
            self.expecting = expecting
        }
    }

    public enum Change: Equatable, Sendable { case goal(ProjectGoal), unchanged(ProjectGoal), refused([String]) }

    /// The goal after the edit, checked whole before anything is kept.
    public static func applying(_ edit: Edit, to goal: ProjectGoal?, roles: [String]? = nil, now: Date) -> Change {
        if let wanted = edit.expecting, wanted != goal?.revision ?? 0 {
            return .refused(["the goal was changed meanwhile (revision \(goal?.revision ?? 0), not \(wanted))"])
        }
        func text(_ new: String?, _ old: String?) -> String? {
            guard let new = new?.trimmingCharacters(in: .whitespacesAndNewlines) else { return old }
            return new.isEmpty ? nil : new
        }
        var out = goal ?? ProjectGoal(text: "", updatedAt: now, revision: 0)
        var wrong: [String] = []
        func number(_ new: String?, _ old: Double?) -> Double? {
            guard let new = new?.trimmingCharacters(in: .whitespacesAndNewlines) else { return old }
            if new.isEmpty { return nil }
            guard new.range(of: #"^[+-]?[0-9]+(\.[0-9]+)?([eE][+-]?[0-9]+)?$"#, options: .regularExpression) != nil, let value = Double(new), value.isFinite else { wrong.append("\(new) is not a number"); return old }
            return value
        }
        out.text = text(edit.text, out.text) ?? ""
        out.measure = text(edit.measure, out.measure)
        out.target = number(edit.target, out.target)
        out.current = number(edit.current, out.current)
        out.by = text(edit.by, out.by)
        out.owner = text(edit.owner, out.owner)
        out.parent = text(edit.parent, out.parent)
        out.status = edit.status ?? out.status
        wrong += out.problems(roles: roles)
        guard wrong.isEmpty else { return .refused(wrong) }
        if let goal, out == goal { return .unchanged(goal) }
        out.revision += 1
        out.updatedAt = now
        return .goal(out)
    }

    // theirs: server/src/services/goals.ts#assertParentCompany at dadbc495
    /// Why `parent` cannot be the goal `project`'s serves on this machine, or nil: it is
    /// another project's goal here, and not one under `project` already (a brake of ours).
    public static func parentProblem(_ parent: String, of project: String, in goals: [String: ProjectGoal]) -> String? {
        if parent == project { return "a goal cannot be under itself" }
        guard goals[parent] != nil else { return "\(parent) has no goal on this machine: a parent goal is another project's" }
        var above = parent, seen: Set<String> = [parent]
        while let next = goals[above]?.parent, seen.insert(next).inserted {
            if next == project { return "\(parent) is under \(project) already: a goal cannot be under its own" }
            above = next
        }
        return nil
    }

    /// «10 customers: 4 of 10 by 2027-01-31».
    public var line: String {
        var out = text
        func short(_ value: Double) -> String { value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value) }
        if let measure {
            out += " (\(measure)"
            if let target { out += ": " + (current.map { short($0) + " of " } ?? "") + short(target) }
            out += ")"
        }
        if let by { out += ", by \(by)" }
        return out
    }
}

// theirs: server/src/services/issue-goal-fallback.ts#resolveIssueGoalId at dadbc495
/// A task's own goal (T-G02, T-G03): its words, kept by the node; a task without one
/// carries its project's. There is no company above a project here, so nothing further.
public struct TaskGoal: Codable, Equatable, Sendable {
    public var text: String
    /// The project of its item: a goal is of its own project's task, never another's.
    public var project: String
    public var updatedAt: Date

    public init(text: String, project: String, updatedAt: Date) {
        (self.text, self.project, self.updatedAt) = (text, project, updatedAt)
    }

    /// What is wrong with these words for a task's goal: one line, not too long. Empty clears.
    public static func problems(_ text: String) -> [String] {
        var out: [String] = []
        if text.contains(where: \.isNewline) || text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) { out.append("the goal is one line") }
        if text.count > ProjectGoal.maxWords { out.append("a goal is \(ProjectGoal.maxWords) characters at most") }
        return out
    }

    /// Which a task carries, and whose: its own first, else its project's; nil with neither.
    public static func carried(own: TaskGoal?, project: String?) -> (line: String, own: Bool)? {
        if let own, !own.text.isEmpty { return (own.text, true) }
        return project.map { ($0, false) }
    }

    /// As a run is told it: its own, with its project's beside it.
    public static func told(own: TaskGoal?, project: String?) -> String? {
        guard let carried = carried(own: own, project: project) else { return nil }
        guard carried.own else { return carried.line }
        return carried.line + " (this task's own goal" + (project.map { "; the project's: \($0)" } ?? "") + ")"
    }
}
