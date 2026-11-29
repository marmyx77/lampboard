// Follows Paperclip's server/src/services/issue-thread-interactions.ts at dadbc495:
// `normalizeQuestionAnswers`, `resolveSelectedCheckboxConfirmationOptions`,
// `resolveRequestItemVerdictSubmissions`, `resolveSelectedSuggestedTasks`. MIT, Copyright
// (c) 2025 Paperclip AI. See Ported/PAPERCLIP.md.
import Foundation

/// What the person's response to a request comes to.
public struct RequestOutcome: Sendable, Equatable {
    /// The state's event; nil while some of it is still to be answered.
    public var event: RequestState.Event?
    public var result: Engine.JSON
    /// What the agent reads (A-I25).
    public var words: String
    /// What this response resolved, when a request is answered in more than one sitting.
    public var resolved: [String]
}

/// A pattern to check where it can be stopped: `(question, pattern, text)`.
public struct PatternCheck: Codable, Sendable, Equatable {
    public var question: String
    public var pattern: String
    public var text: String
    public init(question: String, pattern: String, text: String) { self.question = question; self.pattern = pattern; self.text = text }
}

extension ItemRequest {

    public enum Answered: Sendable, Equatable {
        /// And the patterns left to check, where a process can be stopped.
        case taken(RequestOutcome, checks: [PatternCheck])
        /// Why, every reason.
        case refused([RequestProblem])
    }

    /// The response against what was asked, and against what was resolved before.
    /// - Parameters:
    ///   - by: the person's device.
    ///   - earlier: the result so far, for a request answered in more than one sitting.
    public func take(_ response: Engine.JSON, by: String, at: Date, earlier: Engine.JSON? = nil) -> Answered {
        var problems: [RequestProblem] = []
        guard let shape = RequestShape(response, "", strict: true, into: &problems) else { return .refused(problems) }
        let out: (RequestOutcome, [PatternCheck])?
        switch payload {
        case .questions(let set): out = answers(set, shape)
        case .confirmation(let ask): out = decide(ask, shape, earlier: earlier).map { ($0, []) }
        case .checkbox(let box): out = boxes(box, shape, earlier: earlier).map { ($0, []) }
        case .verdicts(let list): out = verdicts(list, shape, by: by, at: at, earlier: earlier).map { ($0, []) }
        case .tasks(let tasks): out = drafts(tasks, shape).map { ($0, []) }
        case .decision(let decision):
            out = decision.choose(shape).map { choice in
                let result = Self.result("decided", ["optionId": .string(choice.option), "inputs": .object(choice.inputs.mapValues(Engine.JSON.string))])
                return (RequestOutcome(event: .answer, result: result, words: "Decided: \(decision.option(choice.option)?.label ?? choice.option)", resolved: []), [])
            }
        }
        shape.finish()
        guard shape.problems.isEmpty, let out else { return .refused(shape.problems) }
        return .taken(out.0, checks: out.1)
    }

    public static func result(_ outcome: String, _ more: [String: Engine.JSON] = [:]) -> Engine.JSON {
        .object(["version": .number(1), "outcome": .string(outcome)].merging(more) { _, new in new })
    }

    static func names(_ list: [String]) -> Engine.JSON { .array(list.map(Engine.JSON.string)) }

    // MARK: the form

    private struct Given {
        var options: [String] = []
        var text: String?
    }

    // theirs: server/src/services/issue-thread-interactions.ts#normalizeQuestionAnswers at dadbc495
    private func answers(_ set: QuestionSet, _ shape: RequestShape) -> (RequestOutcome, [PatternCheck])? {
        let questions = Dictionary(set.questions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var given: [String: Given] = [:]
        _ = shape.objects("answers", 0...64) { a, _ -> Void? in
            let id = a.text("questionId", max: 160, min: 1, needed: true, verbatim: true) ?? ""
            let picked = a.names("optionIds", 0...129, max: 160) ?? []
            let written = a.text("otherText", max: 100_000, verbatim: true)
            guard let question = questions[id] else { a.fail("questionId", "Unknown questionId: \(id)"); return nil }
            if given[id] != nil { a.fail("questionId", "Duplicate answer for questionId: \(id)"); return nil }
            // Folded, in the question's order.
            for option in picked where !question.options.contains(where: { $0.id == option }) { a.fail("optionIds", "Unknown optionId for question \(id): \(option)") }
            let options = question.options.map(\.id).filter(picked.contains)
            if question.mode == .single, options.count > 1 { a.fail("optionIds", "Question \(id) only allows one answer") }
            if question.mode != .text, written?.trimmed.isEmpty == false, question.custom == nil { a.fail("otherText", "Question \(id) takes no written answer") }
            // A text field may hold code, its spaces meant; a written alternative is trimmed.
            let text = question.mode == .text ? written : written?.trimmed
            given[id] = Given(options: options, text: text?.isEmpty == false ? text : nil)
            return ()
        }
        var checks: [PatternCheck] = []
        for question in set.questions {
            let answer = given[question.id]
            if question.required, answer.map({ $0.options.isEmpty && ($0.text ?? "").trimmed.isEmpty }) ?? true {
                shape.fail("answers", "Question \(question.id) requires an answer")
            }
            guard let text = answer?.text, let rule = question.validation else { continue }
            if let why = Self.problem(text, rule) { shape.fail("answers", "Question \(question.id) \(why)") }
            if let pattern = rule.pattern { checks.append(PatternCheck(question: question.id, pattern: pattern, text: text)) }
        }
        guard shape.problems.isEmpty else { return nil }
        let rows = set.questions.compactMap { question -> Engine.JSON? in
            guard let answer = given[question.id] else { return nil }
            var row: [String: Engine.JSON] = ["questionId": .string(question.id), "optionIds": Self.names(answer.options)]
            if let text = answer.text { row["otherText"] = .string(text) }
            return .object(row)
        }
        let words = RequestWords.answered(set) { id in given[id].map { ($0.options, $0.text) } }
        return (RequestOutcome(event: .answer, result: .object(["version": .number(1), "answers": .array(rows)]), words: words, resolved: []), checks)
    }

    /// What a written answer lacks of its question's rule, its pattern apart.
    static func problem(_ text: String, _ rule: QuestionSet.Validation) -> String? {
        if let min = rule.minLength, text.utf16.count < min { return "needs at least \(min) characters" }
        if let max = rule.maxLength, text.utf16.count > max { return "takes at most \(max) characters" }
        guard let input = rule.input, input != .text else { return bounds(Double(text.trimmed), rule, asked: false) }
        guard let n = Double(text.trimmed), n.isFinite else { return "takes a number" }
        if input == .integer, n.rounded() != n { return "takes a whole number" }
        return bounds(n, rule, asked: true)
    }

    private static func bounds(_ n: Double?, _ rule: QuestionSet.Validation, asked: Bool) -> String? {
        guard asked, let n else { return nil }
        func said(_ value: Double) -> String { value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : String(value) }
        if let min = rule.minimum, n < min { return "takes \(said(min)) or more" }
        if let max = rule.maximum, n > max { return "takes \(said(max)) or less" }
        return nil
    }

    // MARK: yes or no

    /// `revise` sends it back for changes: no yes, no no, and the same question again (A-D14).
    private enum Decision: String, CaseIterable { case accept, reject, revise }

    private func reason(_ ask: Confirmation, _ shape: RequestShape) -> String? {
        let reason = Self.note(shape)
        if reason == nil, ask.rejectRequiresReason { shape.fail("reason", "a reason is needed to say no") }
        return reason
    }

    private static func note(_ shape: RequestShape) -> String? { shape.text("reason", max: 4000).map(Multiline.normalize)?.nilIfEmpty }

    // theirs: server/src/services/approvals.ts#requestRevision at dadbc495
    /// Once: asked again in the same words it is said already, in others it is refused, until it
    /// is sent again. A yes or a no may still come.
    private func revise(_ prompt: String, _ shape: RequestShape, earlier: Engine.JSON?) -> RequestOutcome? {
        guard let reason = Self.note(shape) else { shape.fail("reason", "say what to change"); return nil }
        let result = Self.result(Self.revisionAsked, ["reason": .string(reason)])
        if Self.isRevisionAsked(earlier) {
            guard earlier == result else { shape.fail("decision", "changes are asked already, and not made yet"); return nil }
            return RequestOutcome(event: nil, result: result, words: "", resolved: [])
        }
        return RequestOutcome(event: nil, result: result, words: "Changes asked, no yes and no no: \(prompt)\nReason: \(reason)", resolved: [Self.revisionAsked])
    }

    public static let revisionAsked = "revision_requested"
    public static func isRevisionAsked(_ result: Engine.JSON?) -> Bool {
        guard case .object(let fields)? = result else { return false }
        return fields["outcome"] == .string(revisionAsked)
    }

    private func decide(_ ask: Confirmation, _ shape: RequestShape, earlier: Engine.JSON?) -> RequestOutcome? {
        guard let decision = shape.choice("decision", Decision.self, needed: true) else { return nil }
        if decision == .revise { return revise(ask.prompt, shape, earlier: earlier) }
        guard decision == .reject else { return RequestOutcome(event: .accept, result: Self.result("accepted"), words: RequestWords.accepted(ask), resolved: []) }
        return rejected(reason(ask, shape), RequestWords.rejected(ask))
    }

    private func rejected(_ reason: String?, _ words: String) -> RequestOutcome {
        RequestOutcome(event: .reject, result: Self.result("rejected", reason.map { ["reason": .string($0)] } ?? [:]),
                       words: RequestWords.with(reason: reason, words), resolved: [])
    }

    // theirs: server/src/services/issue-thread-interactions.ts#resolveSelectedCheckboxConfirmationOptions at dadbc495
    private func boxes(_ box: CheckboxConfirmation, _ shape: RequestShape, earlier: Engine.JSON?) -> RequestOutcome? {
        guard let decision = shape.choice("decision", Decision.self, needed: true) else { return nil }
        if decision == .revise { return revise(box.ask.prompt, shape, earlier: earlier) }
        guard decision == .accept else { return rejected(reason(box.ask, shape), RequestWords.rejected(box.ask)) }
        let picked = shape.names("selectedOptionIds", 0...200, max: 120) ?? box.defaults
        shape.unique("selectedOptionIds", picked, field: "", "selectedOptionIds must be unique")
        for id in picked where !box.options.contains(where: { $0.id == id }) { shape.fail("selectedOptionIds", "Unknown checkbox confirmation optionId: \(id)") }
        let count = Set(picked).count
        if count < box.minSelected { shape.fail("selectedOptionIds", "Select at least \(box.minSelected) checkbox confirmation option(s)") }
        if let max = box.maxSelected, count > max { shape.fail("selectedOptionIds", "Select no more than \(max) checkbox confirmation option(s)") }
        let chosen = box.options.map(\.id).filter(picked.contains)
        return RequestOutcome(event: .accept, result: Self.result("accepted", ["selectedOptionIds": Self.names(chosen)]),
                              words: RequestWords.selected(box, chosen), resolved: [])
    }

    // MARK: one verdict each

    // theirs: server/src/services/issue-thread-interactions.ts#resolveRequestItemVerdictSubmissions at dadbc495
    private func verdicts(_ list: ItemVerdicts, _ shape: RequestShape, by: String, at: Date, earlier: Engine.JSON?) -> RequestOutcome? {
        if shape.has("decision") {
            guard shape.choice("decision", Decision.self) == .reject else { shape.fail("decision", "is reject: the rest is answered thing by thing"); return nil }
            return rejected(Self.note(shape), "Rejected: \(list.prompt)")
        }
        var rows = Self.rows(earlier)
        let before = Set(rows.keys)
        var new: [String] = []
        let said = shape.objects("verdicts", 1...200) { v, _ -> String? in
            let id = v.text("id", max: 120, min: 1, needed: true) ?? ""
            let verdict = v.choice("verdict", ItemVerdicts.Verdict.self, needed: true)
            let reason = v.text("reason", max: 4000)?.nilIfEmpty
            guard list.things.contains(where: { $0.id == id }) else { v.fail("id", "Unknown item verdict id: \(id)"); return id }
            guard let verdict else { return id }
            // The first verdict of a thing is the one that stands: the same again is no harm, and
            // another is refused, so that nobody takes it for written.
            if before.contains(id) {
                if let stands = Self.stands(rows[id]), stands.verdict != verdict.rawValue || (reason != nil && reason != stands.reason) {
                    v.fail("verdict", "\(id) is judged already: \(stands.verdict)")
                }
                return id
            }
            if !list.verdicts.contains(verdict) { v.fail("verdict", "Verdict \(verdict.rawValue) is not enabled for this item verdict request") }
            if list.reasonOn.contains(verdict), reason == nil { v.fail("reason", "A reason is required when verdict is \(verdict.rawValue)") }
            var row: [String: Engine.JSON] = ["id": .string(id), "verdict": .string(verdict.rawValue), "by": .string(by),
                                              "at": .string(ISO8601DateFormatter().string(from: at))]
            if let reason { row["reason"] = .string(reason) }
            new.append(id)
            rows[id] = .object(row)
            return id
        }
        shape.unique("verdicts", said, "verdict item ids must be unique")
        guard shape.problems.isEmpty else { return nil }
        let ordered = list.things.compactMap { rows[$0.id] }
        let complete = ordered.count == list.things.count
        let result = Self.result("resolved", ["complete": .bool(complete), "items": .array(ordered)])
        return RequestOutcome(event: complete ? .answer : nil, result: result, words: RequestWords.verdicts(list, rows: rows, new: new, complete: complete), resolved: new)
    }

    private static func stands(_ row: Engine.JSON?) -> (verdict: String, reason: String?)? {
        guard case .object(let fields)? = row, case .string(let verdict)? = fields["verdict"] else { return nil }
        if case .string(let reason)? = fields["reason"] { return (verdict, reason) }
        return (verdict, nil)
    }

    /// The verdicts given so far, by thing.
    static func rows(_ result: Engine.JSON?) -> [String: Engine.JSON] {
        guard case .object(let fields)? = result, case .array(let items)? = fields["items"] else { return [:] }
        return Dictionary(items.compactMap { item -> (String, Engine.JSON)? in
            guard case .object(let row) = item, case .string(let id)? = row["id"] else { return nil }
            return (id, item)
        }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: work

    // theirs: server/src/services/issue-thread-interactions.ts#resolveSelectedSuggestedTasks at dadbc495
    private func drafts(_ tasks: SuggestedTasks, _ shape: RequestShape) -> RequestOutcome? {
        guard let decision = shape.choice("decision", Decision.self, needed: true) else { return nil }
        if decision == .revise { shape.fail("decision", "is accept or reject"); return nil }
        guard decision == .accept else { return rejected(Self.note(shape), "Rejected: \(heading)") }
        let picked = shape.names("selectedClientKeys", 0...50, max: 120) ?? tasks.drafts.map(\.key)
        let chosen = Set(picked)
        for key in picked where !tasks.drafts.contains(where: { $0.key == key }) { shape.fail("selectedClientKeys", "Unknown suggested task clientKey: \(key)") }
        if chosen.isEmpty { shape.fail("selectedClientKeys", "Select at least one suggested task to accept") }
        for draft in tasks.drafts where chosen.contains(draft.key) {
            if let parent = draft.parent, !chosen.contains(parent) { shape.fail("selectedClientKeys", "Suggested task \(draft.key) requires its parent \(parent) to also be selected") }
        }
        guard shape.problems.isEmpty else { return nil }
        let kept = tasks.drafts.filter { chosen.contains($0.key) }, skipped = tasks.drafts.filter { !chosen.contains($0.key) }
        return RequestOutcome(event: .accept, result: Self.result("accepted", ["selectedClientKeys": Self.names(kept.map(\.key)),
                                                                             "skippedClientKeys": Self.names(skipped.map(\.key))]),
                              words: RequestWords.tasks(kept, skipped: skipped), resolved: [])
    }
}
