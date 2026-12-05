import Foundation

/// What the Hub's «Search or ask…» lists under the field (the plan's lines 58 and
/// 138: the field is LampMaster). Open and empty: LampMaster's conversation.
/// With words: what the bar found, and the same words asked of LampMaster, so
/// that a question needs no `?` before it. Closed: nothing.
extension CommandBar {

    public enum HubEntry: Equatable, Sendable, Identifiable {
        case result(Result)
        case ask(String)
        case talkToLampMaster

        public var id: String {
            switch self {
            case .result(let r): return r.id
            case .ask: return "ask"
            case .talkToLampMaster: return "talk"
            }
        }
    }

    public static let talkTitle = "Talk to LampMaster"

    /// What the Hub's field does when the centre moves to another page or conversation.
    public enum HubFieldMove: Equatable, Sendable { case stays, closes }

    /// It closes, empty, and lets the keyboard go: what it listed was for the page left behind,
    /// and kept open it pushed the column down until Esc (real use, 5 December 2026, item 91).
    /// LampMaster's answer stays, since it is said over the centre until closed.
    public static func hubFieldOnMove(hasAnswer: Bool) -> HubFieldMove { hasAnswer ? .stays : .closes }

    public static func hubEntries(_ raw: String, isOpen: Bool, results: [Result]) -> [HubEntry] {
        guard isOpen else { return [] }
        let found = results.map(HubEntry.result)
        switch parse(raw) {
        case .empty: return [.talkToLampMaster]
        case .text(let text):
            let typed = text.lowercased(), title = talkTitle.lowercased()
            let talks = typed.count >= 2 && (title.hasPrefix(typed) || "lampmaster".hasPrefix(typed))
            // A question first when it is written as one; else after what was found.
            return (talks ? [.talkToLampMaster] : []) + (text.hasSuffix("?") ? [.ask(text)] + found : found + [.ask(text)])
        default: return found
        }
    }
}
