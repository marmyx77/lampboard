import Foundation

/// The plan as it is shown and as `--json` says it (F17, F32).
extension TeamInstallPlan {

    public struct Payload: Codable, Sendable, Equatable {
        public var schema = 1
        public var name: String
        public var roles: [Step]
        public var projects: [Step]
        public var tasks: [Step]
        public var skills: [SkillNeed]
        public var routines: [TeamRoutine]
        public var inputs: [TeamNeeds.Need]
        public var files: [String]
        public var replaced: [String]
        public var warnings: [String]
        public var errors: [String]
    }

    public var payload: Payload {
        Payload(name: name, roles: roles, projects: projects, tasks: tasks, skills: skills, routines: routines, inputs: inputs, files: files.keys.sorted(), replaced: replaced, warnings: warnings, errors: errors)
    }

    /// In lines, for a person.
    public var lines: [String] {
        func one(_ kind: String, _ s: Step) -> String {
            switch s.action {
            case .create: return "+ \(kind) \(s.becomes)"
            case .rename: return "+ \(kind) \(s.slug), here \(s.becomes)"
            case .skip: return "= \(kind) \(s.slug): the one there stays"
            case .reuse: return "= \(kind) \(s.slug): the one there is used"
            case .replace: return "~ \(kind) \(s.slug): its own takes the place of the one there"
            }
        }
        return errors.map { "✗ \($0)" } + roles.map { one("role", $0) } + projects.map { one("project", $0) }
            + routines.map { r in "+ routine \(r.title)" + (r.schedules.first.map { ", \($0.cron) \($0.zone)" } ?? "") + (r.paused ? ", paused" : "") }
            + skills.map { "· skill \($0.ref) (\($0.type.rawValue))" } + inputs.filter { !$0.isSet }.map { "· \($0.input.required ? "needs" : "may have") \($0.input.key)" }
            + files.keys.sorted().map { "> \($0)" } + warnings.map { "· \($0)" }
    }
}
