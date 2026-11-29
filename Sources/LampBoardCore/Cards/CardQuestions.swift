import Foundation

/// A form of questions: what is marked, what is missing, in the mock's words (A-I02, A-I03).
extension RequestCard {

    public struct Choice: Sendable, Equatable, Identifiable {
        public var id: String
        public var label: String
        public var detail: String?
        public var proposed: Bool
        public var on: Bool
        /// The written alternative: its field, when it is marked.
        public var custom: Bool
        public var placeholder: String?
        public var identity: String { custom ? "custom" : "option." + id }
    }

    public struct Ask: Sendable, Equatable, Identifiable {
        public enum Kind: Sendable, Equatable { case one, many, number(String), text(max: Int?) }
        public var id: String
        public var title: String
        public var help: String?
        public var required: Bool
        public var kind: Kind
        public var choices: [Choice]
        public var text: String
        public var problem: String?
    }

    public static let customId = "custom"

    public var asks: [Ask] {
        guard case .questions(let set) = body else { return [] }
        return set.questions.map(ask)
    }

    private func ask(_ q: QuestionSet.Question) -> Ask {
        var choices = q.options.map {
            Choice(id: $0.id, label: $0.name, detail: $0.description?.trimmed.nilIfEmpty, proposed: $0.recommended, on: draft.picked(q.id).contains($0.id), custom: false)
        }
        if let custom = q.custom {
            choices.append(Choice(id: Self.customId, label: custom.label?.trimmed.nilIfEmpty ?? "Something else", detail: nil, proposed: false,
                                  on: draft.isCustom(q.id), custom: true, placeholder: custom.placeholder?.trimmed.nilIfEmpty ?? "Say what"))
        }
        let kind: Ask.Kind
        switch q.mode {
        case .single: kind = .one
        case .multi: kind = .many
        case .text: kind = Self.isNumber(q) ? .number(Self.numberHint(q.validation)) : .text(max: q.validation?.maxLength)
        }
        return Ask(id: q.id, title: q.prompt.trimmed, help: Self.help(q), required: q.required, kind: kind, choices: choices, text: written(q),
                   problem: draft.tried == true ? problem(q) : nil)
    }

    private static func help(_ q: QuestionSet.Question) -> String? {
        var out: [String] = []
        if let help = q.help?.trimmed.nilIfEmpty { out.append(help) }
        else if q.mode == .multi { out.append("Choose one or more.") }
        if out.isEmpty, q.mode == .text, !isNumber(q), let max = q.validation?.maxLength { out.append("At most \(max) characters.") }
        return out.isEmpty ? nil : out.joined(separator: " ")
    }

    static func isNumber(_ q: QuestionSet.Question) -> Bool { q.mode == .text && [.number, .integer].contains(q.validation?.input) }

    static func said(_ n: Double) -> String { n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : String(n) }

    private static func numberHint(_ rule: QuestionSet.Validation?) -> String {
        switch (rule?.minimum, rule?.maximum) {
        case (let min?, let max?): return "\(said(min)) to \(said(max))"
        case (let min?, nil): return "\(said(min)) or more"
        case (nil, let max?): return "\(said(max)) or less"
        default: return ""
        }
    }

    /// As it stands in its field: what was written, or the agent's own text.
    func written(_ q: QuestionSet.Question) -> String { draft.words?[q.id] ?? (q.mode == .text ? q.initialText ?? "" : "") }

    /// Its answer as the person reads it; empty while there is none.
    public func answer(_ q: QuestionSet.Question) -> String {
        guard q.mode != .text else { return written(q) }
        let picked = draft.picked(q.id)
        var out = q.options.filter { picked.contains($0.id) }.map(\.name)
        if draft.isCustom(q.id) { out.append(written(q).trimmed) }
        return out.contains("") ? "" : out.joined(separator: ", ")
    }

    func isAnswered(_ q: QuestionSet.Question) -> Bool { !answer(q).trimmed.isEmpty && problem(q) == nil }

    /// What it lacks, in a line; nil when it can be sent.
    func problem(_ q: QuestionSet.Question) -> String? {
        let text = answer(q)
        if text.trimmed.isEmpty {
            if draft.isCustom(q.id), q.custom != nil { return "Say what else." }
            guard q.required else { return nil }
            return Self.isNumber(q) ? "Write a number." : q.mode == .text ? "Write it." : "Choose one."
        }
        let own = q.mode == .text || draft.isCustom(q.id) ? (q.mode == .text ? text : written(q).trimmed) : nil
        guard let own, let rule = q.validation else { return nil }
        if let input = rule.input, input != .text {
            guard let n = Double(own.trimmed), n.isFinite, input == .number || n.rounded() == n else { return input == .integer ? "A whole number, like 20." : "A number, like 20." }
            if let min = rule.minimum, let max = rule.maximum, n < min || n > max { return "Between \(Self.said(min)) and \(Self.said(max))." }
            if let min = rule.minimum, n < min { return "\(Self.said(min)) or more." }
            if let max = rule.maximum, n > max { return "\(Self.said(max)) or less." }
        }
        if let max = rule.maxLength, own.utf16.count > max { return "\(own.utf16.count - max) characters too many." }
        if let min = rule.minLength, own.utf16.count < min { return "At least \(min) characters." }
        if let pattern = rule.pattern, QuestionPattern.match(pattern, own) == .noMatch { return "Not written the way it asks." }
        return nil
    }

    /// The questions something is missing in, said once the person tried to send.
    public var missing: [(id: String, title: String)] {
        guard draft.tried == true, case .questions(let set) = body else { return [] }
        return set.questions.filter { problem($0) != nil }.map { ($0.id, $0.prompt.trimmed) }
    }

    /// One question with a short list and nothing to write: each option is a button, pressed once,
    /// as a plain page has always had it.
    public var quick: [InboxItem.Option] {
        guard case .questions(let set) = body, let q = quickQuestion(set) else { return [] }
        return q.options.enumerated().map { index, option in
            let only = row.options?.first { $0.id == option.id }?.onlyYou == true
            return InboxItem.Option(button: ItemButton(.option(option.id), option.name), key: "\(index + 1)", detail: option.description?.trimmed.nilIfEmpty,
                                    proposed: option.recommended, onlyYou: only)
        }
    }

    func quickQuestion(_ set: QuestionSet) -> QuestionSet.Question? {
        guard set.questions.count == 1, let q = set.questions.first, q.mode == .single, q.required, q.custom == nil, q.options.count <= 9 else { return nil }
        return q
    }

    /// The prompt over them, where it is not the title already.
    public var quickPrompt: String? {
        guard case .questions(let set) = body, let q = quickQuestion(set), q.prompt.trimmed != row.title else { return nil }
        return q.prompt.trimmed
    }

    public static func answersCount(_ n: Int) -> String { count(n, "answer") }

    /// «2 of 4 answered, kept while you think».
    public var answeredLine: String {
        guard case .questions(let set) = body else { return "" }
        return "\(set.questions.filter(isAnswered).count) of \(set.questions.count) answered, kept while you think"
    }

    var answersResponse: Engine.JSON {
        guard case .questions(let set) = body else { return .null }
        let rows = set.questions.compactMap { q -> Engine.JSON? in
            let options = q.mode == .text ? [] : q.options.map(\.id).filter(draft.picked(q.id).contains)
            let own = q.mode == .text || draft.isCustom(q.id) ? written(q) : ""
            guard !options.isEmpty || !own.isEmpty else { return nil }
            var row: [String: Engine.JSON] = ["questionId": .string(q.id)]
            if !options.isEmpty { row["optionIds"] = .array(options.map(Engine.JSON.string)) }
            if !own.isEmpty { row["otherText"] = .string(own) }
            return .object(row)
        }
        return .object(["answers": .array(rows)])
    }

    /// What its agent will read of the answers as they stand (A-I25).
    public var reads: String? {
        guard case .questions(let set) = body, isPending else { return nil }
        return RequestWords.answered(set) { id in
            guard let q = set.questions.first(where: { $0.id == id }) else { return nil }
            let text = q.mode == .text || draft.isCustom(id) ? written(q) : ""
            return (q.mode == .text ? [] : draft.picked(id), text.nilIfEmpty)
        }
    }
}
