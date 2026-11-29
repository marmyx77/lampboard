import Foundation

/// A request where there is no form: the options a plain page can draw, and what a press
/// of one, or a word, answers.
extension ItemRequest {

    public static let acceptOption = "accept"
    public static let rejectOption = "reject"

    /// The plain choices it comes to, or none when a form is the only way.
    public var plainOptions: [ItemOption] {
        func fits(_ text: String) -> Bool { !text.trimmed.isEmpty && !text.contains("\n") }
        switch payload {
        case .questions(let set):
            guard set.questions.count == 1, let question = set.questions.first, question.mode == .single, question.options.count <= 8,
                  question.options.allSatisfy({ fits($0.name) && fits($0.id) && !$0.id.contains("=") }) else { return [] }
            return question.options.map { ItemOption(id: $0.id, label: $0.name, detail: $0.description?.trimmed.nilIfEmpty) }
        case .confirmation(let ask) where !ask.rejectRequiresReason:
            return [ItemOption(id: Self.acceptOption, label: ask.acceptLabel ?? "Yes"), ItemOption(id: Self.rejectOption, label: ask.rejectLabel ?? "No")]
        // What each does is in the words; one that stops work, or wants words of its own, is
        // chosen only where its form is drawn.
        case .decision(let decision) where !decision.inputs.contains(where: \.required) && !decision.options.contains { $0.style == .destructive }
            && decision.options.allSatisfy { fits($0.label) && fits($0.id) && !$0.id.contains("=") }:
            return decision.options.map { ItemOption(id: $0.id, label: $0.label, detail: $0.description?.trimmed.nilIfEmpty) }
        default:
            return []
        }
    }

    /// What a press or a word on a plain page answers; nil when it answers nothing of the form.
    public func plainAnswer(option: String?, text: String, by: String, at: Date, earlier: Engine.JSON?) -> (RequestState.Event, Engine.JSON)? {
        var response: Engine.JSON?
        switch payload {
        case .questions(let set):
            guard set.questions.count == 1, let question = set.questions.first else { return nil }
            var row: [String: Engine.JSON] = ["questionId": .string(question.id)]
            if let option, question.mode != .text { row["optionIds"] = .array([.string(option)]) } else { row["otherText"] = .string(text) }
            response = .object(["answers": .array([.object(row)])])
        case .confirmation:
            if option == Self.acceptOption || option == Self.rejectOption { response = .object(["decision": .string(option!)]) }
        case .decision:
            if let option, plainOptions.contains(where: { $0.id == option }) { response = .object(["optionId": .string(option)]) }
        case .checkbox, .verdicts, .tasks:
            response = nil
        }
        guard let response, case .taken(let outcome, let checks) = take(response, by: by, at: at, earlier: earlier), checks.isEmpty,
              let event = outcome.event else { return nil }
        return (event, outcome.result)
    }
}
