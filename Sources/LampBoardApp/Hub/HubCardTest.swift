import AppKit
import Foundation
import SwiftUI
import LampBoardCore

/// A card as the tests read it (fake home only).
@MainActor
extension HubInboxFeed {

    func cardReport(_ item: InboxItem, _ card: RequestCard) -> [String: Any] {
        var out: [String: Any] = [
            "drawn": isCardDrawn(item, card), "kind": card.facts.kind, "summary": card.summary ?? NSNull(), "say": card.say, "audience": card.audience ?? NSNull(),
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

@MainActor
extension HubInboxFeed {
    /// The Hub as it is now, at twice its points, beside the test's own files.
    static func picture(_ name: String) -> Bool {
        guard TeamAction.isName(name), let view = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil && $0.frame.width > 700 })?.contentView else { return false }
        let size = view.bounds.size
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return false }
        bitmap.size = size
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: AppConfig.homeDirectory.appendingPathComponent(".lampboard/" + name))) != nil
    }
}

/// Where the page's pieces are, for a test that compares them with the mock's (fake home only).
@MainActor
enum HubMeasure {
    /// Off until a test asks: nothing is measured for a person.
    static var on = false
    static var frames: [(key: String, frame: CGRect)] = []
    static func record(_ key: String, _ frame: CGRect) {
        frames.removeAll { $0.key == key }
        frames.append((key, frame))
    }
    static var report: [[Any]] {
        frames.map { [$0.key, ($0.frame.minX * 10).rounded() / 10, ($0.frame.minY * 10).rounded() / 10, ($0.frame.width * 10).rounded() / 10, ($0.frame.height * 10).rounded() / 10] }
    }
}

struct HubMeasured: ViewModifier {
    let key: String
    func body(content: Content) -> some View {
        if HubMeasure.on {
            content.background(GeometryReader { geo in
                Color.clear
                    .onAppear { HubMeasure.record(key, geo.frame(in: .global)) }
                    .onChange(of: geo.frame(in: .global)) { HubMeasure.record(key, $1) }
            })
        } else {
            content
        }
    }
}

extension View {
    /// Its frame, named, where a test asked for frames.
    func measured(_ key: String) -> some View { modifier(HubMeasured(key: key)) }
}
