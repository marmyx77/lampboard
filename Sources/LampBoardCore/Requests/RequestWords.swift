// Follows Paperclip's server/src/services/question-response-delivery.ts at dadbc495,
// `formatQuestionResponseSummary`, and the checkbox and confirmation lines of
// packages/adapter-utils/src/server-utils.ts. MIT, Copyright (c) 2025 Paperclip AI. See
// Ported/PAPERCLIP.md.
import Foundation

/// What the agent reads of a response (A-I25), and what the person reads of a request
/// where there is no form to draw it.
public enum RequestWords {

    private static func line(_ text: String?) -> String? {
        text?.split(whereSeparator: \.isWhitespace).joined(separator: " ").nilIfEmpty
    }

    // MARK: to the agent

    // theirs: server/src/services/question-response-delivery.ts#formatQuestionResponseSummary at dadbc495
    static func answered(_ set: QuestionSet, _ given: (String) -> (options: [String], text: String?)?) -> String {
        let lines = set.questions.map { question -> String in
            let answer = given(question.id)
            var values = question.options.filter { answer?.options.contains($0.id) == true }.map(\.name)
            if let text = line(answer?.text) { values.append(text) }
            let header = line(question.header), prompt = line(question.prompt)
            let label = header != nil && prompt != nil && header != prompt ? "\(header!) — \(prompt!)" : header ?? prompt ?? question.id
            return "- \(label): \(values.isEmpty ? "No answer" : values.joined(separator: ", "))"
        }
        return (["Resolved questions and answers:"] + lines).joined(separator: "\n")
    }

    static func accepted(_ ask: Confirmation) -> String { "Accepted: \(line(ask.prompt) ?? "")" }
    static func rejected(_ ask: Confirmation) -> String { "Rejected: \(line(ask.prompt) ?? "")" }

    public static func with(reason: String?, _ words: String) -> String { reason.map { "\(words)\nReason: \($0)" } ?? words }

    static func selected(_ box: CheckboxConfirmation, _ chosen: [String]) -> String {
        // The agent acts on the ids: each with its label.
        let lines = box.options.filter { chosen.contains($0.id) }.map { "- \($0.id) (\($0.label))" + (line($0.description).map { " - \($0)" } ?? "") }
        return ([accepted(box.ask), lines.isEmpty ? "Selected: none selected" : "Selected:"] + lines).joined(separator: "\n")
    }

    static func verdicts(_ list: ItemVerdicts, rows: [String: Engine.JSON], new: [String], complete: Bool) -> String {
        let lines = list.things.filter { new.contains($0.id) }.map { thing -> String in
            guard case .object(let row)? = rows[thing.id], case .string(let verdict)? = row["verdict"] else { return "- \(thing.id) (\(thing.label))" }
            var out = "- \(thing.id) (\(thing.label)): \(verdict)"
            if case .string(let reason)? = row["reason"] { out += " — \(line(reason) ?? "")" }
            return out
        }
        let left = list.things.count - rows.count
        let head = complete ? "Verdicts, all given:" : "Verdicts given now, \(left) still to come:"
        return ([head] + lines).joined(separator: "\n")
    }

    static func tasks(_ kept: [SuggestedTasks.Draft], skipped: [SuggestedTasks.Draft]) -> String {
        var out = "Accepted tasks:\n" + kept.map { "- \($0.key): \($0.title)" }.joined(separator: "\n")
        if !skipped.isEmpty { out += "\nNot accepted:\n" + skipped.map { "- \($0.key): \($0.title)" }.joined(separator: "\n") }
        return out
    }

    /// Left without an answer: skipped, set aside, withdrawn, replaced, closed with its work.
    public static func left(_ outcome: String, reason: String?) -> String {
        let words: String
        switch outcome {
        case "skipped": words = "Skipped: decide under the project's rules, or drop it. Do not ask it again."
        case "cancelled": words = "Cancelled: no answer is coming. Do not ask it again."
        case "dismissed": words = "Set aside: it may be answered later. Go on without it; do not repeat it, reopen it or insist."
        default: words = outcome.replacingOccurrences(of: "_", with: " ")
        }
        return with(reason: reason, words)
    }

    // MARK: to the person, where no form is drawn

    /// The request in plain words, for a page that knows only text.
    public static func plain(_ request: ItemRequest) -> String? {
        var lines: [String] = []
        if let summary = request.summary { lines.append(summary) }
        switch request.payload {
        case .questions(let set):
            if let text = line(set.description) { lines.append(text) }
            if set.questions.count > 1 || set.questions.first?.mode != .single { lines += set.questions.enumerated().flatMap { question($1, number: $0 + 1) } }
        case .confirmation(let ask):
            if request.title != nil { lines.append(ask.prompt) }
            if let details = ask.details { lines.append(details) }
        case .checkbox(let box):
            if request.title != nil { lines.append(box.ask.prompt) }
            if let details = box.ask.details { lines.append(details) }
            lines += box.options.map { "\(box.defaults.contains($0.id) ? "☑" : "☐") \($0.label)" + ($0.description.map { " — \($0)" } ?? "") }
        case .verdicts(let list):
            if request.title != nil { lines.append(list.prompt) }
            if let details = list.details { lines.append(details) }
            lines += list.things.map { "· \($0.label)" + ($0.description.map { " — \($0)" } ?? "") }
        case .decision(let decision):
            lines += decision.plain
        case .tasks(let tasks):
            lines += tasks.drafts.map { ($0.parent == nil ? "· " : "    · ") + $0.title }
        }
        return lines.joined(separator: "\n").nilIfEmpty
    }

    private static func question(_ q: QuestionSet.Question, number: Int) -> [String] {
        var out = ["\(number). \(line(q.prompt) ?? "")" + (q.required ? "" : " (optional)")]
        if let help = line(q.help) { out.append("   \(help)") }
        out += q.options.map { "   – \($0.name)" + ($0.recommended ? " (proposed)" : "") }
        return out
    }
}
