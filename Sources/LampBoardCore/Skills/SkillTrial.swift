// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/company-skills.ts at dadbc495 (the skill test: its built-in
// template, `validateSkillTestTemplatePlaceholders`, `renderSkillTestTemplate`,
// `buildHarnessIssueDescription`, `normalizeTestRunStatus`; a run pinned to its
// version, superseded by the next of the same input, cancelled only while it goes,
// deleted only when it is over). MIT, Copyright (c) 2025 Paperclip AI. Changed: the
// answer is the run's own last words, not an issue document; the run works in a
// hidden folder of the project. See Ported/PAPERCLIP.md.
// T-S14.
import Foundation

/// One try of a skill (T-S14): a hidden task with the skill on one version, run by a role's
/// agent, and what it came to. The Mac reads it as it is kept.
public struct SkillTrial: Codable, Equatable, Sendable, Identifiable {
    // theirs: server/src/services/company-skills.ts#normalizeTestRunStatus at dadbc495
    public enum State: String, Codable, Sendable { case queued, running, succeeded, failed, cancelled
        public var isOver: Bool { self == .succeeded || self == .failed || self == .cancelled }
    }

    public var id: String
    /// The skill's id on the shelf, its name, and the version it is pinned to.
    public var skill: String
    public var slug: String
    public var version: Int
    public var hash: String
    /// `project/role`: whose agent runs it, as that role's runs are made.
    public var role: String
    public var input: String
    /// The template as it was rendered for it; nil for none.
    public var template: String?
    /// The executor's task: hidden, its own folder.
    public var task: String
    public var folder: String
    public var state: State
    public var output: String?
    public var error: String?
    public var tokens: TaskTokens?
    public var costUsd: Double?
    public var at: Date
    public var endedAt: Date?
    /// A newer try of the same skill and input came after it.
    public var superseded: Bool?

    public init(id: String, skill: String, slug: String, version: Int, hash: String, role: String, input: String, template: String?,
                task: String, folder: String, state: State = .queued, at: Date) {
        self.id = id; self.skill = skill; self.slug = slug; self.version = version; self.hash = hash; self.role = role
        self.input = input; self.template = template; self.task = task; self.folder = folder; self.state = state; self.at = at
    }

    /// What its task is told: the input, then the template under a rule.
    // theirs: server/src/services/company-skills.ts#buildHarnessIssueDescription at dadbc495
    public var instructions: String {
        let input = self.input.trimmingCharacters(in: .whitespacesAndNewlines), template = (self.template ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return template.isEmpty ? input : input + "\n\n---\n\n" + template
    }

    /// A task id of its own, never one a person or an agent gives.
    public static func taskId(_ id: String) -> String { "skilltry-" + id }

    public static let inputLimit = 20_000
}

/// The words a try is given around its input: LampBoard's own, or the person's with the same placeholders.
public enum SkillTrialTemplate {

    // theirs: server/src/services/company-skills.ts#BUILT_IN_SKILL_TEST_RUN_TEMPLATE_BODY at dadbc495
    public static let builtIn = [
        "You are running a test of the skill `{{skillName}}` (`{{skillKey}}`), version {{skillVersion}}.",
        "",
        "Invoke and use the skill under test: `{{skillInvocation}}`. The version LampBoard gave you is the one under test, whatever other skills you have.",
        "",
        "This is a test run, in a folder of its own. Do not make durable changes outside it. Do not change unrelated work, push, publish, send messages, or affect real work.",
        "",
        "If the skill would make documents, images, files or other things, make test versions in this folder.",
        "",
        "End with the result of the test, in words: it is what the person reads.",
    ].joined(separator: "\n")

    // theirs: server/src/services/company-skills.ts#ALLOWED_SKILL_TEST_TEMPLATE_PLACEHOLDERS at dadbc495
    public static let placeholders: Set<String> = ["skillName", "skillKey", "skillInvocation", "skillVersion", "runId", "issueId", "outputDocumentKey"]
    static let pattern = #"\{\{\s*([A-Za-z][A-Za-z0-9]*)\s*\}\}"#

    public struct Problem: Error, Equatable, CustomStringConvertible {
        public var description: String
    }

    // theirs: server/src/services/company-skills.ts#validateSkillTestTemplatePlaceholders at dadbc495
    public static func check(_ body: String) throws {
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(body.startIndex..., in: body)
        var unknown = Set<String>()
        for match in regex.matches(in: body, range: range) {
            if let r = Range(match.range(at: 1), in: body), !placeholders.contains(String(body[r])) { unknown.insert(String(body[r])) }
        }
        let rest = regex.stringByReplacingMatches(in: body, range: range, withTemplate: "")
        if rest.contains("{{") || rest.contains("}}") {
            throw Problem(description: "Malformed template placeholder. Use explicit placeholders like {{skillName}}.")
        }
        if !unknown.isEmpty {
            throw Problem(description: "Unknown template placeholder\(unknown.count == 1 ? "" : "s"): \(unknown.sorted().joined(separator: ", "))")
        }
    }

    // theirs: server/src/services/company-skills.ts#renderSkillTestTemplate at dadbc495
    public static func render(_ body: String, _ values: [String: String]) throws -> String {
        try check(body)
        let regex = try NSRegularExpression(pattern: pattern)
        var out = "", last = body.startIndex
        for match in regex.matches(in: body, range: NSRange(body.startIndex..., in: body)) {
            guard let whole = Range(match.range, in: body), let key = Range(match.range(at: 1), in: body) else { continue }
            out += body[last..<whole.lowerBound] + (values[String(body[key])] ?? "")
            last = whole.upperBound
        }
        return out + body[last...]
    }
}

/// What a try's box says (mock 7, «Try it»): how it stands, and what it took.
public enum SkillTrialWords {
    public static func title(_ t: SkillTrial) -> String {
        let took = t.endedAt.map { max(0, Int($0.timeIntervalSince(t.at).rounded())) }
        switch t.state {
        case .queued: return "Waiting to start"
        case .running: return "Trying…"
        case .cancelled: return t.error == "Superseded by newer run" ? "Replaced by a newer try" : "Stopped by you"
        case .succeeded: return took.map { "Finished in \(duration($0))" } ?? "Finished"
        case .failed: return took.map { "Failed after \(duration($0))" } ?? "Failed"
        }
    }

    static func duration(_ seconds: Int) -> String { seconds < 60 ? "\(seconds) s" : seconds < 3600 ? "\(seconds / 60) min \(seconds % 60) s" : "\(seconds / 3600) h \(seconds / 60 % 60) min" }

    /// «12k tokens, $0.02, version 3, as shop/qa».
    public static func footer(_ t: SkillTrial) -> String {
        var parts: [String] = []
        if let total = t.tokens?.total, total > 0 { parts.append(total >= 1000 ? "\(total / 1000)k tokens" : "\(total) tokens") }
        if let cost = t.costUsd { parts.append(String(format: "$%.2f", cost)) }
        parts += ["version \(t.version)", "as \(t.role)"]
        return parts.joined(separator: ", ")
    }
}
