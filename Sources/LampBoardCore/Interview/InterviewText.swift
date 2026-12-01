// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/onboarding-first-task-assets.ts and its texts in
// server/src/onboarding-assets/first-task/, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: the texts are in the program, not read from disk; LampBoard's name and its own
// words; the persona without Paperclip's tools. See Ported/PAPERCLIP.md.
import Foundation

/// What the first agent of a project says before any model is called: fixed
/// words, with two names filled in.
public enum InterviewText {

    static let greetingTemplate = """
    Welcome to LampBoard! I'm {{agentName}}, your first agent teammate. Pick how you'd like to start and I'll take it from there.
    """

    static let personaTemplate = """
    You are {{agentName}}, chief of staff for {{organizationName}}. You are the person's main point of contact for carrying out requests and coordinating the project's work.

    Speak to the person in plain language: say what happened, what it means for them, and what comes next. Never narrate internal mechanics (receipts, policies, runs, commands) or show raw ids; name an item by its title.
    """

    /// The two names in place. With no name for the agent its place goes with the
    /// separator after it; an organization with no name is «your organization».
    public static func filled(_ template: String, agent: String?, organization: String?) -> String {
        var out = template
        let name = agent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty {
            for place in ["{{agentName}}, ", "{{agentName}} ", "{{agentName}}"] { out = out.replacingOccurrences(of: place, with: "", options: .literal) }
        } else {
            out = out.replacingOccurrences(of: "{{agentName}}", with: name, options: .literal)
        }
        let org = organization?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return out.replacingOccurrences(of: "{{organizationName}}", with: org.isEmpty ? "your organization" : org, options: .literal)
    }

    /// The greeting: no model wrote it.
    public static func greeting(agent: String?, organization: String? = nil) -> String {
        filled(greetingTemplate, agent: agent, organization: organization).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The greeting where the person picked how to start already, as the Mac's New project
    /// does: its first sentence, with the project for an organization; still no model's.
    public static func greeting(agent: String?, project: String, picked: Bool) -> String {
        let whole = greeting(agent: agent, organization: project)
        guard picked, let end = whole.range(of: "teammate.") else { return whole }
        return String(whole[..<end.upperBound]).replacingOccurrences(of: "your first agent teammate.", with: "your first agent teammate for \(project).")
    }

    /// The first agent's instructions, by file: one, its entry.
    public static func persona(agent: String?, organization: String?) -> [String: String] {
        ["AGENTS.md": filled(personaTemplate, agent: agent, organization: organization)]
    }
}

/// The card after the greeting: one question, two ways to start. The ids are
/// fixed, because what follows reads them; the words may change.
public struct OpeningQuestion: Codable, Sendable, Equatable {

    public struct Option: Codable, Sendable, Equatable {
        public var id: String
        public var label: String
        public var description: String?
        /// The person writes their own words with it.
        public var freeText: Bool?

        public init(id: String, label: String, description: String? = nil, freeText: Bool? = nil) {
            self.id = id
            self.label = label
            self.description = description
            self.freeText = freeText
        }
    }

    public static let identity = "first-task-opening"
    public static let interview = "interview"
    public static let task = "task"

    public var prompt: String
    /// A line under the question.
    public var helpText: String?
    public var submitLabel: String?
    public var options: [Option]

    public init(prompt: String, helpText: String? = nil, submitLabel: String? = nil, options: [Option]) {
        self.prompt = prompt
        self.helpText = helpText
        self.submitLabel = submitLabel
        self.options = options
    }

    public static let standard = OpeningQuestion(
        prompt: "What would you like to do?", submitLabel: "Continue",
        options: [
            Option(id: interview, label: "Interview me and propose a plan and an agent team to execute it.",
                   description: "A few questions about what you're building, then a short plan and the team to carry it out, for you to approve."),
            Option(id: task, label: "I have a task in mind", description: "Describe it and I'll propose how to get it done.", freeText: true),
        ])

    /// What is wrong with it, or nothing: a broken card is refused, never shown.
    public var problems: [String] {
        var out: [String] = []
        if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append("the question needs its words") }
        if prompt.utf16.count > 4000 || (helpText ?? "").utf16.count > 4000 { out.append("the question is longer than 4000 characters") }
        if (submitLabel ?? "").utf16.count > 120 { out.append("the button is longer than 120 characters") }
        if Set(options.map(\.id)).count != options.count { out.append("two options have the same id") }
        if options.count != 2 { out.append("the question has two options, not \(options.count)") }
        for option in options where option.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            out.append("the option \"\(option.id)\" needs its words")
        }
        if !options.contains(where: { $0.id == Self.interview }) { out.append("an option must keep the id \"\(Self.interview)\"") }
        if let task = options.first(where: { $0.id == Self.task }) {
            if task.freeText != true { out.append("the \"\(Self.task)\" option must take the person's own words (freeText)") }
        } else {
            out.append("an option must keep the id \"\(Self.task)\"")
        }
        return out
    }

    /// A card read from its file; every problem at once.
    public static func read(_ data: Data) -> (question: OpeningQuestion?, problems: [String]) {
        guard var question = try? JSONDecoder().decode(OpeningQuestion.self, from: data) else {
            return (nil, ["is not a question with a prompt and its options"])
        }
        question.prompt = question.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let problems = question.problems
        return (problems.isEmpty ? question : nil, problems)
    }

    /// What the person chose, from the option and the words they sent. The task
    /// with no words is no answer yet, and words alone are a task.
    public enum Choice: Sendable, Equatable { case interview, task(String) }

    public static func choice(option: String?, text: String?) -> Choice? {
        let words = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch option {
        case interview: return .interview
        case task, nil: return words.isEmpty ? nil : .task(words)
        default: return nil
        }
    }
}
