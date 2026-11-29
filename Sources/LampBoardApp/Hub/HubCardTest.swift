import Foundation
import LampBoardCore

/// A card as the tests read it (fake home only).
@MainActor
extension HubInboxFeed {

    func cardReport(_ item: InboxItem, _ card: RequestCard) -> [String: Any] {
        var out: [String: Any] = [
            "drawn": isCardDrawn(item, card), "kind": card.facts.kind, "summary": card.summary ?? NSNull(), "say": card.say, "audience": card.audience,
            "notes": card.notes.map(\.title), "refused": cards.refused[item.row.id].map { card.note($0) }.map { "\($0.title) | \($0.text)" } ?? NSNull(),
            "said": cards.said[item.row.id] ?? NSNull(), "going": cards.going[item.row.id] != nil,
            "yes": card.yesLabel + (card.yesOff || card.isStale ? " (off)" : ""), "no": card.noLabel ?? NSNull(), "changes": card.changesLabel ?? NSNull(),
            "refusal": card.refusal.map { [$0.title, $0.hint, $0.problem].compactMap { $0 }.joined(separator: " | ") } ?? NSNull(),
            "about": card.about.map { [$0.name, $0.at].compactMap { $0 }.joined(separator: " ") + ($0.moved ? " moved" : "") } ?? NSNull(),
        ]
        out["asks"] = card.asks.map { ask in
            ask.title + " | " + (ask.choices.isEmpty ? ask.text : ask.choices.map { ($0.on ? "+" : "-") + $0.label + ($0.proposed ? " *" : "") }.joined(separator: ", "))
                + (ask.problem.map { " | ! " + $0 } ?? "")
        }
        if let list = card.list { out["list"] = [list.head, list.foot] + list.lines.map { ($0.on ? "+" : "-") + $0.title } }
        if let things = card.things {
            out["things"] = [things.head, card.sittingLine] + things.shown.map { "\($0.title): \($0.sent?.words ?? $0.marked?.rawValue ?? "-")" + ($0.reasonMissing ? " !" : "") }
        }
        if let tree = card.tree { out["tree"] = [tree.head, tree.foot] + tree.lines.map { String(repeating: " ", count: $0.depth) + ($0.on ? "+" : "-") + $0.title } }
        out["options"] = card.options.map { option in
            "\(option.key) \(option.title)" + (option.proposed ? " *" : "") + (option.destructive ? " !" : "") + (option.off.map { " | \($0)" } ?? "")
                + (option.open ? " | open: " + (option.fields.map(\.label) + [option.typed.map { "type \($0)" }].compactMap { $0 }).joined(separator: ", ") + (option.goes ? "" : " (off)") : "")
                + " | " + option.effects.map(\.text).joined(separator: "; ")
        }
        if let bundle = bundle(card) {
            out["bundle"] = [bundle.line + (bundle.isTogether ? "" : " apart")] + bundle.members.map { "\($0.title): \($0.picked ?? "-") | \($0.detail)" }
        }
        if let outcomes = card.outcomes {
            out["outcomes"] = [outcomes.head, outcomes.foot ?? ""] + outcomes.effects.map { "\($0.stage?.rawValue ?? "-") \($0.text)" + ($0.small.map { " | \($0)" } ?? "") }
        }
        return out
    }
}
