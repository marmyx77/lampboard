import Foundation

/// What the person has marked and written on a request's card and not sent: kept on this
/// device beside their words, and nothing of it leaves by itself.
public struct CardDraft: Codable, Sendable, Equatable {
    /// The options marked, by question.
    public var picks: [String: [String]]?
    /// The questions whose own words are marked beside the options.
    public var customs: [String]?
    /// What was written, by question or by input.
    public var words: [String: String]?
    /// Marked on a list or a tree; nil, the proposal as it came.
    public var selected: [String]?
    /// By thing.
    public var verdicts: [String: String]?
    public var reasons: [String: String]?
    /// Why not.
    public var why: String?
    /// The no, or the changes asked, is open.
    public var refusing: Refusing?
    /// The option of a decision opened to be confirmed, and what was typed to go on.
    public var option: String?
    public var typed: String?
    /// Sent once with something missing: what is missing is said.
    public var tried: Bool?
    /// All of a long list is shown.
    public var all: Bool?
    /// Set aside, and being answered after all.
    public var answering: Bool?

    public enum Refusing: String, Codable, Sendable { case no, changes }

    public init() {}

    public var isEmpty: Bool { self == CardDraft() }

    func picked(_ question: String) -> [String] { picks?[question] ?? [] }
    func word(_ id: String) -> String { words?[id] ?? "" }
    func isCustom(_ question: String) -> Bool { customs?.contains(question) == true }

    public func with(_ change: (inout CardDraft) -> Void) -> CardDraft {
        var out = self
        change(&out)
        return out
    }
}

/// A field of a card: what it holds, by its place.
public enum CardField: Sendable, Hashable {
    case word(String), reason(String), why, typed

    public var id: String {
        switch self {
        case .word(let id): return "word." + id
        case .reason(let id): return "reason." + id
        case .why: return "why"
        case .typed: return "typed"
        }
    }

    public init?(id: String) {
        if id == "why" { self = .why } else if id == "typed" { self = .typed }
        else if id.hasPrefix("word.") { self = .word(String(id.dropFirst(5))) }
        else if id.hasPrefix("reason.") { self = .reason(String(id.dropFirst(7))) }
        else { return nil }
    }
}

extension CardDraft {
    public func text(_ field: CardField) -> String? {
        switch field {
        case .word(let id): return words?[id]
        case .reason(let id): return reasons?[id]
        case .why: return why
        case .typed: return typed
        }
    }

    public func writing(_ text: String, in field: CardField) -> CardDraft {
        with { draft in
            switch field {
            // Emptied by hand is not as it came: an empty word over the agent's own text.
            case .word(let id): draft.words = (draft.words ?? [:]).merging([id: text]) { _, new in new }
            case .reason(let id): draft.reasons = (draft.reasons ?? [:]).merging([id: text]) { _, new in new }
            case .why: draft.why = text
            case .typed: draft.typed = text
            }
        }
    }
}
