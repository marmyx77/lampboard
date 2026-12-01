// Follows Paperclip's packages/shared/src/validators/decision.ts at dadbc495. MIT, Copyright
// (c) 2025 Paperclip AI. Changed: an item of the Registro where theirs is an issue, a role of
// its project where theirs is an agent; one person decides. See Ported/PAPERCLIP.md.
import Foundation

/// What choosing an option does, by `lampd`'s own hand: no shell, and every one of it typed
/// (A-D02). What a command does stays the frozen act's (`FrozenAct`).
public struct DecisionEffect: Sendable, Equatable {

    public enum Kind: String, Sendable, CaseIterable {
        case say = "say_on_item"
        case create = "create_task"
        case status = "set_status"
        case give
        case stop = "stop_tree"
        case unblock
        /// Puts away the person's cards named in it, each pinned as it was proposed: all of
        /// those the person keeps ticked, or none (D420, A-A14).
        case archive = "archive_cards"
    }

    /// A card an archive proposal names, with why; unticked, it starts left out.
    public struct Card: Sendable, Equatable {
        public var item: String
        public var reason: String
        public var ticked: Bool
        public init(item: String, reason: String, ticked: Bool = true) {
            self.item = item
            self.reason = reason
            self.ticked = ticked
        }
    }

    /// Whether a target that moved since it was proposed still takes it.
    public enum Staleness: String, Sendable, CaseIterable { case strict, lenient }

    /// Work to make, for a role of the same project.
    public struct Draft: Sendable, Equatable {
        public var title: String
        public var detail: String?
        public var role: String
        /// Under which item; the effect's own when it is not said.
        public var parent: String?
        /// The items it waits for.
        public var waitsFor: [String]
    }

    public var kind: Kind
    public var item: String
    public var staleness: Staleness
    /// What is said: a comment, or why a tree is stopped.
    public var text: String?
    public var draft: Draft?
    public var status: WorkState?
    /// A role of the item's project.
    public var role: String?
    public var removes: [String]
    public var cards: [Card] = []

    public init(kind: Kind, item: String, staleness: Staleness, text: String? = nil, draft: Draft? = nil, status: WorkState? = nil, role: String? = nil, removes: [String] = []) {
        self.kind = kind
        self.item = item
        self.staleness = staleness
        self.text = text
        self.draft = draft
        self.status = status
        self.role = role
        self.removes = removes
    }

    /// Every item it names.
    public var items: [String] {
        var out: [String] = []
        for id in [item, draft?.parent].compactMap({ $0 }) + (draft?.waitsFor ?? []) + removes + cards.map(\.item) where !out.contains(id) { out.append(id) }
        return out
    }

    /// What it will do, as the person reads it before they choose.
    public var words: String {
        switch kind {
        case .say: return "Says on \(item): \(text ?? "")"
        case .create: return "Gives \(draft?.role ?? "") a new task: \(draft?.title ?? "")"
        case .status: return "Marks \(item) \(status?.rawValue.replacingOccurrences(of: "_", with: " ") ?? "")" + (text.map { ", saying: \($0)" } ?? "")
        case .give: return "Gives \(item) to \(role ?? "")" + (text.map { ", saying: \($0)" } ?? "")
        case .stop: return "Stops \(item) and what is under it, saying: \(text ?? "")"
        case .unblock: return "Lets \(item) go on without \(removes.joined(separator: ", "))"
        case .archive: return "Puts away \(cards.count) card\(cards.count == 1 ? "" : "s") until each changes: " + cards.map { "\($0.item) (\($0.reason))" }.joined(separator: ", ")
        }
    }
}

public struct DecisionInput: Sendable, Equatable {
    public var id: String
    public var label: String
    public var placeholder: String?
    public var required: Bool
    public var maxLength: Int?
}

public struct DecisionOption: Sendable, Equatable {
    public enum Style: String, Sendable, CaseIterable { case `default`, primary, destructive }
    public var id: String
    public var label: String
    public var description: String?
    public var style: Style
    public var effects: [DecisionEffect]
}

/// A choice whose options do things (A-D01).
public struct Decision: Sendable, Equatable {
    public var title: String
    public var body: String
    public var options: [DecisionOption]
    public var inputs: [DecisionInput]
    /// Which rule proposes it: what its acceptance is counted by.
    public var ruleKey: String?
    public var expiresAt: Date?
    /// Its agent is told how it ended when nobody decided it.
    public var tellsOrigin: Bool

    public static let days: TimeInterval = 86_400
    /// How long it stands when nobody says, and the longest it may.
    public static let defaultLife = 7 * days, longestLife = 30 * days
    public static let openCap = 50

    public var effects: [DecisionEffect] { options.flatMap(\.effects) }
    public var items: [String] {
        var out: [String] = []
        for id in effects.flatMap(\.items) where !out.contains(id) { out.append(id) }
        return out
    }
    public func option(_ id: String) -> DecisionOption? { options.first { $0.id == id } }
    /// Choosing nothing: the first option that does nothing.
    public var empty: DecisionOption? { options.first { $0.effects.isEmpty } }

    // theirs: server/src/services/decisions.ts#interpolate at dadbc495
    /// `{{input.note}}` with what the person wrote; a name that is none is nothing.
    public static func interpolate(_ text: String, _ values: [String: String]) -> String {
        guard let pattern = try? NSRegularExpression(pattern: #"\{\{input\.([A-Za-z0-9_-]+)\}\}"#) else { return text }
        var out = "", at = text.startIndex
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let whole = Range(match.range, in: text), let name = Range(match.range(at: 1), in: text) else { continue }
            out += text[at..<whole.lowerBound] + (values[String(text[name])] ?? "")
            at = whole.upperBound
        }
        return out + text[at...]
    }
}
