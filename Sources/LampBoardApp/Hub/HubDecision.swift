import LampBoardCore
import SwiftUI

/// A choice that says what each option will do, line by line (A-D01, A-D02, A-U10).
struct HubDecision: View {
    @ObservedObject var feed: HubInboxFeed
    let card: RequestCard

    var body: some View {
        // An agent's proposal to put cards away is chosen card by card (D420).
        if let effect = HubTidyCard.effect(card) { HubTidyCard(feed: feed, card: card, effect: effect) }
        else {
            let bundle = feed.bundle(card)
            if let bundle { HubDecisionBundle(feed: feed, bundle: bundle) }
            if bundle?.isTogether != true { options }
        }
    }

    private var options: some View {
        VStack(spacing: 8) {
            ForEach(card.options) { HubDecisionOption(feed: feed, row: card.row.id, option: $0, draft: card.draft) }
        }
        .padding(.top, 8)
    }
}

/// `.dop`.
struct HubDecisionOption: View {
    let feed: HubInboxFeed
    let row: String
    let option: RequestCard.Option
    let draft: CardDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // `.top` wraps: its button goes under a name that fills the line. Measured once,
            // not laid out twice as ViewThatFits would (verifier 5: the first decision drawn).
            HubDecisionTop {
                InboxKey(option.key)
                Text(option.title).words(13.5, .semibold).foregroundStyle(HubPalette.ink)
                if option.proposed { Text("agent's proposal").ink(11).foregroundStyle(InboxInk.accentInk).fixedSize() } else { Color.clear.frame(width: 0, height: 0) }
                choose
            }
            if let detail = option.detail { Text(detail).words(12.5).foregroundStyle(HubPalette.muted).padding(.top, 3) }
            HubDecisionEffects(feed: feed, effects: option.effects).padding(.top, 7)
            if let off = option.off { Text(off).words(12).foregroundStyle(HubPalette.amberInk).padding(.top, 6) }
            if option.open { confirm }
        }
        .padding(.horizontal, 13).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .inboxBox(HubPalette.panel, option.proposed ? InboxInk.accentLine : HubPalette.line2, radius: 10).measured("option " + option.title)
        .opacity(option.off == nil ? 1 : 0.7)
        .accessibilityElement(children: .contain).accessibilityIdentifier("hub.card.option.\(option.id)")
    }

    private var choose: some View {
        HubCardButton(feed: feed, title: option.destructive ? "Choose…" : "Choose", act: .option(option.id),
                      style: CardButtonStyle(kind: option.destructive ? .danger : option.proposed ? .primary : .plain, size: .small),
                      off: option.off != nil, id: "option.\(option.id)")
    }

    private var confirm: some View {
        CardBox(head: { EmptyView() }, content: {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(option.fields) { field in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(field.label).words(12).foregroundStyle(HubPalette.muted)
                        CardTextField(id: "word." + field.id, text: draft.words?[field.id] ?? "", hint: field.placeholder, bad: field.missing, label: field.label,
                                      write: { feed.write($0, in: .word(field.id), of: row) })
                        if let problem = field.problem { CardError(text: problem) }
                    }
                }
                if let typed = option.typed {
                    VStack(alignment: .leading, spacing: 4) {
                        (Text("Type ").foregroundColor(HubPalette.muted) + Text(typed).fontWeight(.semibold).foregroundColor(HubPalette.ink)
                            + Text(" to go on").foregroundColor(HubPalette.muted)).words(12)
                        CardTextField(id: "typed", text: draft.typed ?? "", width: 140, label: "Type \(typed) to go on", write: { feed.write($0, in: .typed, of: row) })
                    }
                }
                MockFlow(spacing: 6) {
                    HubCardButton(feed: feed, title: option.title, act: .go(option.id), style: CardButtonStyle(kind: option.destructive ? .warn : .primary),
                                  off: !option.goes, id: "go.\(option.id)")
                    HubCardButton(feed: feed, title: "Cancel", act: .keep, style: CardButtonStyle(kind: .ghost), id: "keep")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }, foot: { EmptyView() })
    }
}

/// `.eff`: what it does, or what came of it.
struct HubDecisionEffects: View {
    let feed: HubInboxFeed
    let effects: [RequestCard.Effect]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if effects.isEmpty { line(.nothing) }
            ForEach(effects) { line($0) }
        }
    }

    private func line(_ effect: RequestCard.Effect) -> some View {
        HStack(alignment: .top, spacing: 8) {
            HubDecisionIcon(effect: effect).frame(width: 16, alignment: .leading).padding(.top, 2)
            VStack(alignment: .leading, spacing: 0) {
                Text(effect.text).words(12.5).foregroundStyle(HubPalette.inkSoft)
                if let small = effect.small { Text(small).words(12).foregroundStyle(HubPalette.muted) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let shows = effect.shows { HubCardLink(feed: feed, title: "Open", act: .show(shows), id: "show.\(effect.id)") }
        }
        .accessibilityElement(children: .contain)
    }
}

struct HubDecisionIcon: View {
    let effect: RequestCard.Effect

    private static let paths: [RequestCard.Effect.Icon: String] = [
        .stop: "M5.5 4h5a1.5 1.5 0 0 1 1.5 1.5v5a1.5 1.5 0 0 1-1.5 1.5h-5a1.5 1.5 0 0 1-1.5-1.5v-5a1.5 1.5 0 0 1 1.5-1.5z",
        .create: "M8 3v10M3 8h10", .say: "M8 13V3.5M3.8 7.5L8 3.3l4.2 4.2", .set: "M3 8.5l3 3 7-7",
        .give: "M5.8 5A2.2 2.2 0 1 1 10.2 5A2.2 2.2 0 1 1 5.8 5z M3.5 13A4.5 4.3 0 0 1 12.5 13",
        .unblock: "M6.5 9.5l3-3M7 4.5l1.2-1.2a3 3 0 0 1 4.3 4.3L11.3 9M9 11.5l-1.2 1.2a3 3 0 0 1-4.3-4.3L4.7 7",
        .archive: "M2.5 3.5h11v3h-11z M3.5 6.5v6h9v-6 M6.5 9h3",
        .none: "M2.3 8A5.7 5.7 0 1 1 13.7 8A5.7 5.7 0 1 1 2.3 8z M8 4.8V8l2.2 1.6"]
    @MainActor private static var drawn: [String: Path] = [:]

    @MainActor private static func path(_ data: String) -> Path {
        if let known = drawn[data] { return known }
        let path = SVGPath.path(data).applying(CGAffineTransform(scaleX: 0.875, y: 0.875))
        drawn[data] = path
        return path
    }

    var body: some View {
        Self.path(data).stroke(style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)).foregroundStyle(ink).frame(width: 14, height: 14)
            .modifier(InboxPulse(on: effect.stage == .running)).accessibilityHidden(true)
    }

    private var data: String {
        switch effect.stage {
        case .ok?: return Self.paths[.set]!
        case .failed?, .skipped?: return "M4 4l8 8M12 4l-8 8"
        case .running?, .waiting?: return Self.paths[.none]!
        case nil: return Self.paths[effect.icon]!
        }
    }
    private var ink: Color {
        switch effect.stage {
        case .ok?: return HubPalette.green
        case .failed?: return HubPalette.red
        case .running?: return MockLamp.color(.working)
        default: return HubPalette.muted
        }
    }
}

/// What came of a choice (A-D07).
struct HubDecisionOutcomes: View {
    let feed: HubInboxFeed
    let outcomes: RequestCard.Outcomes

    var body: some View {
        if let foot = outcomes.foot {
            CardBox(head: { head }, content: { rows }, foot: { Text(foot).words(12.5).foregroundStyle(HubPalette.muted) })
        } else {
            CardBox(head: { head }, content: { rows }, foot: { EmptyView() })
        }
    }

    @ViewBuilder private var head: some View {
        Text(outcomes.head).ink(12.5, .semibold).foregroundStyle(HubPalette.ink).accessibilityIdentifier("hub.card.outcome")
        Text(outcomes.option).ink(12).foregroundStyle(HubPalette.muted).truncationMode(.tail)
    }
    private var rows: some View { HubDecisionEffects(feed: feed, effects: outcomes.effects).padding(.horizontal, 12).padding(.vertical, 8) }
}

/// `.dop .top`: its key, its name, the proposal's word, and the button at the right; the button under
/// them when they do not fit one line, the name wrapping in what is left.
struct HubDecisionTop: SwiftUI.Layout {
    let gap: CGFloat = 9

    private struct Plan { var key: CGSize; var name: CGSize; var word: CGSize; var button: CGSize; var oneLine: Bool; var nameWidth: CGFloat }

    private func plan(_ views: LayoutSubviews, _ width: CGFloat) -> Plan {
        let key = views[0].sizeThatFits(.unspecified), word = views[2].sizeThatFits(.unspecified), button = views[3].sizeThatFits(.unspecified)
        let ideal = views[1].sizeThatFits(.unspecified)
        let words = word.width > 0 ? word.width + gap : 0
        if key.width + gap + ideal.width + words + gap + button.width <= width + 0.5 {
            return Plan(key: key, name: ideal, word: word, button: button, oneLine: true, nameWidth: ideal.width)
        }
        let room = max(40, width - key.width - gap - words)
        let name = views[1].sizeThatFits(ProposedViewSize(width: room, height: nil))
        return Plan(key: key, name: name, word: word, button: button, oneLine: false, nameWidth: room)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 620, p = plan(subviews, width)
        let head = max(p.key.height, p.name.height, p.word.height)
        return CGSize(width: width, height: p.oneLine ? max(head, p.button.height) : head + gap + p.button.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) {
        let p = plan(subviews, bounds.width)
        let line = p.oneLine ? max(p.key.height, p.name.height, p.word.height, p.button.height) : max(p.key.height, p.name.height, p.word.height)
        func center(_ size: CGSize) -> CGFloat { bounds.minY + (line - size.height) / 2 }
        var x = bounds.minX
        subviews[0].place(at: CGPoint(x: x, y: center(p.key)), proposal: ProposedViewSize(p.key))
        x += p.key.width + gap
        subviews[1].place(at: CGPoint(x: x, y: center(p.name)), proposal: ProposedViewSize(width: p.nameWidth, height: p.name.height))
        x += p.name.width + gap
        subviews[2].place(at: CGPoint(x: x, y: center(p.word)), proposal: ProposedViewSize(p.word))
        let y = p.oneLine ? center(p.button) : bounds.minY + line + gap
        subviews[3].place(at: CGPoint(x: p.oneLine ? bounds.maxX - p.button.width : bounds.minX, y: y), proposal: ProposedViewSize(p.button))
    }
}
