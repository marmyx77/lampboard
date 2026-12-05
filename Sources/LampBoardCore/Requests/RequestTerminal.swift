import Foundation

/// A request no app draws yet, and no plain button answers: how the person answers it, said on
/// the item itself (D279). Until a form is drawn, the words of its page are all there is.
public enum RequestTerminal {

    /// The choices that are whole, each with its command; the rest, as a command to fill in.
    public static func commands(_ request: ItemRequest, item: String) -> [(label: String, response: String)] {
        guard request.plainOptions.isEmpty else { return [] }
        switch request.payload {
        case .decision(let decision):
            let inputs = decision.inputs.filter(\.required).map { "\"\($0.id)\":\"…\"" }.joined(separator: ",")
            return decision.options.map { ($0.label, "{\"optionId\":\(quoted($0.id))" + (inputs.isEmpty ? "" : ",\"inputs\":{\(inputs)}") + "}") }
        case .confirmation(let ask):
            return [(ask.acceptLabel ?? "Yes", #"{"decision":"accept"}"#), (ask.rejectLabel ?? "No", #"{"decision":"reject","reason":"…"}"#)]
        case .checkbox(let box):
            return [(box.ask.acceptLabel ?? "Yes", "{\"decision\":\"accept\",\"selectedOptionIds\":[\(box.options.map { quoted($0.id) }.joined(separator: ","))]}"),
                    (box.ask.rejectLabel ?? "No", #"{"decision":"reject","reason":"…"}"#)]
        case .verdicts(let list):
            return [("One verdict each: \(list.verdicts.map(\.rawValue).joined(separator: ", "))", "{\"verdicts\":[\(list.things.map { "{\"id\":\(quoted($0.id)),\"verdict\":\"…\"}" }.joined(separator: ","))]}")]
        case .tasks(let tasks):
            return [("Yes", "{\"decision\":\"accept\",\"selectedClientKeys\":[\(tasks.drafts.map { quoted($0.key) }.joined(separator: ","))]}"), ("No", #"{"decision":"reject"}"#)]
        case .questions(let set):
            return [("Your answers", "{\"answers\":[\(set.questions.map { question in "{\"questionId\":\(quoted(question.id)),\(question.mode == .text ? "\"otherText\":\"…\"" : "\"optionIds\":[\"…\"]")}" }.joined(separator: ","))]}")]
        }
    }

    /// The last words of its page; nil when a button answers it.
    public static func words(_ request: ItemRequest, item: String) -> String? {
        let lines = commands(request, item: item)
        guard !lines.isEmpty else { return nil }
        return ([opening + " answer it in a terminal, with «…» filled in, or say it in words."]
            + lines.map { "\($0.label.split(whereSeparator: \.isWhitespace).joined(separator: " ")): lampd item respond --item \(NewSession.shellQuoted(item)) --response \(NewSession.shellQuoted($0.response))" }).joined(separator: "\n")
    }

    /// The sentence that opens `words`: what follows it is the terminal's, never an app's.
    static let opening = "No app draws this yet:"

    /// Words of an item with the terminal's instructions taken away: an app that draws its form says none of them.
    public static func without(_ detail: String) -> String {
        guard let start = detail.range(of: opening) else { return detail }
        return String(detail[..<start.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A request's words as its row says them (97): the terminal's instructions away, and the dot
    /// before each thing it asks about, which only its page draws as a list.
    public static func rowWords(_ detail: String) -> String {
        without(detail).replacingOccurrences(of: #"(?m)^[ \t]*·[ \t]*"#, with: "", options: .regularExpression)
    }

    private static func quoted(_ text: String) -> String {
        (try? JSONEncoder().encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }
}
