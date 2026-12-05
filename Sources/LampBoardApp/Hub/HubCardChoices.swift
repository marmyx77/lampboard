import LampBoardCore
import SwiftUI

/// A yes or a no, in its agent's words (A-I05); what it is about is over it (A-I09).
struct HubCardConfirm: View {
    @ObservedObject var feed: HubInboxFeed
    let card: RequestCard

    var body: some View {
        HubCardTwo(feed: feed, card: card)
    }
}

/// `.tgt`: the thing, at its version, and Read it where it can be read from here.
struct HubCardAbout: View {
    let feed: HubInboxFeed
    let about: RequestCard.About
    /// Its machine: where a file it is about is opened from.
    var host: String?

    var body: some View {
        HStack(spacing: 6) {
            HubCardFile()
            Text(about.name).ink(12, .semibold).truncationMode(.middle)
                .onTapGesture(count: 2) { open() }
            if let at = about.at { Text(at).ink(12).fixedSize() }
            if let link = about.link { HubCardLink(feed: feed, title: "Read it", act: .link(link), id: "read") }
            else if about.opens != nil {
                Button("Open") { open() }.buttonStyle(InboxButtonStyle(kind: .ghost)).help(about.opens?.path ?? "")
                    .accessibilityIdentifier("hub.card.about.open")
            }
        }
        .foregroundStyle(about.moved ? HubPalette.amberInk : HubPalette.ink)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .inboxBox(about.moved ? CardInk.warnBox : HubPalette.panel, about.moved ? CardInk.amberLine : HubPalette.line2, radius: 7)
        .padding(.top, 12).accessibilityElement(children: .contain).accessibilityIdentifier("hub.card.about")
    }

    /// A file where it is, as a product's card opens one (item 61).
    private func open() {
        guard about.link == nil, let opens = about.opens else { return }
        feed.hands.openMade(host, opens.folder, opens.path)
    }
}

struct HubCardFile: View {
    private static let path = SVGPath.path("M4 2h5l3 3v9H4z M9 2v3h3M6 8.5h4M6 11h4")
    var body: some View {
        Self.path.applying(CGAffineTransform(scaleX: 0.875, y: 0.875))
            .stroke(style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)).frame(width: 14, height: 14)
    }
}

/// `.two`, and the no once it is opened.
struct HubCardTwo: View {
    @ObservedObject var feed: HubInboxFeed
    let card: RequestCard

    var body: some View {
        MockFlow(spacing: 8) {
            HubCardButton(feed: feed, title: card.yesLabel, act: .yes, style: CardButtonStyle(kind: .primary, size: .two), off: card.yesOff || card.isStale, id: "yes")
            if let changes = card.changesLabel { HubCardButton(feed: feed, title: changes, act: .refuse(.changes), id: "changes") }
            if let no = card.noLabel { HubCardButton(feed: feed, title: no, act: .refuse(.no), id: "no") }
        }
        .padding(.top, 16)
        if let refusal = card.refusal { HubCardRefusal(feed: feed, card: card, refusal: refusal) }
    }
}

struct HubCardRefusal: View {
    let feed: HubInboxFeed
    let card: RequestCard
    let refusal: RequestCard.Refusal

    var body: some View {
        CardBox(head: {
            Text(refusal.title).ink(12.5, .semibold).foregroundStyle(HubPalette.ink)
            Text(refusal.hint).ink(12).foregroundStyle(HubPalette.muted)
        }, content: {
            VStack(alignment: .leading, spacing: 0) {
                CardTextArea(id: "why", text: card.draft.why ?? "", hint: refusal.placeholder, bad: refusal.problem != nil, label: refusal.title,
                             write: { feed.write($0, in: .why, of: card.row.id) })
                // A browser's textarea stands on its line's foot.
                if let problem = refusal.problem { CardError(text: problem) } else { Color.clear.frame(height: 3.6) }
                MockFlow(spacing: 6) {
                    HubCardButton(feed: feed, title: refusal.send, act: .sendNo, style: CardButtonStyle(kind: .primary), id: "sendNo")
                    HubCardButton(feed: feed, title: "Cancel", act: .keep, style: CardButtonStyle(kind: .ghost), id: "keep")
                }
                .padding(.top, 14)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }, foot: { EmptyView() })
    }
}

/// A list, the agent's choice ticked (A-I06).
struct HubCardList: View {
    @ObservedObject var feed: HubInboxFeed
    let card: RequestCard

    var body: some View {
        if let list = card.list {
            CardBox(head: {
                Text(list.head).ink(12.5, .semibold).foregroundStyle(HubPalette.ink).accessibilityIdentifier("hub.card.head")
                if let bounds = list.bounds { Text(bounds).ink(12).foregroundStyle(HubPalette.muted) }
                Spacer(minLength: 8)
                HubCardLink(feed: feed, title: "The proposal", act: .markProposed, id: "markProposed")
                HubCardLink(feed: feed, title: "None", act: .markNone, id: "markNone")
            }, content: {
                VStack(spacing: 0) {
                    ForEach(list.lines) { line in
                        CardPickRow(id: "mark.\(line.id)", title: line.title, beside: line.detail, on: line.on) { feed.press(card: .mark(line.id)) }
                    }
                }
                .padding(4)
            }, foot: {
                Text(list.foot).ink(list.bad ? 12 : 12.5).foregroundStyle(list.bad ? InboxInk.redInk : HubPalette.muted).accessibilityIdentifier("hub.card.foot")
            })
            HubCardTwo(feed: feed, card: card)
        }
    }
}

/// One verdict each (A-I07).
struct HubCardVerdicts: View {
    @ObservedObject var feed: HubInboxFeed
    let card: RequestCard

    var body: some View {
        if let things = card.things {
            CardBox(head: {
                Text(things.head).ink(12.5, .semibold).foregroundStyle(HubPalette.ink).accessibilityIdentifier("hub.card.head")
                Spacer(minLength: 8)
                if card.press(.verdictRest) != nil {
                    HubCardButton(feed: feed, title: "Keep the other \(card.undecidedCount)", act: .verdictRest, style: CardButtonStyle(size: .small), id: "verdictRest")
                }
            }, content: {
                VStack(spacing: 0) {
                    ForEach(Array(things.shown.enumerated()), id: \.element.id) { index, thing in
                        if index > 0 { CardLine() }
                        HubCardThing(feed: feed, card: card, thing: thing, verdicts: things.verdicts)
                    }
                    if things.hidden > 0 {
                        CardLine()
                        HStack { HubCardButton(feed: feed, title: "Show the other \(things.hidden)", act: .showAll, style: CardButtonStyle(size: .small), id: "showAll"); Spacer() }
                            .padding(.horizontal, 12).padding(.vertical, 9)
                    }
                }
            }, foot: { EmptyView() })
            if let problem = things.problem { CardError(text: problem) }
            let pending = card.pendingCount
            MockFlow(spacing: 6) {
                HubCardButton(feed: feed, title: pending == 0 ? "Send now" : "Send \(pending) now", act: .sendVerdicts, style: CardButtonStyle(kind: .primary),
                              off: pending == 0 || card.isStale || feed.cards.going[card.row.id] != nil, id: "sendVerdicts")
                Text(feed.cards.going[card.row.id] != nil ? "sending" : card.sittingLine).ink(12).foregroundStyle(HubPalette.muted).accessibilityIdentifier("hub.card.sitting")
            }
            .padding(.top, 14)
        }
    }
}

struct HubCardThing: View {
    let feed: HubInboxFeed
    let card: RequestCard
    let thing: RequestCard.Thing
    let verdicts: [ItemVerdicts.Verdict]
    @State private var reading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(thing.title).words(13, .semibold).foregroundStyle(HubPalette.ink)
                    if let detail = thing.detail { Text(detail).words(12).foregroundStyle(HubPalette.muted) }
                    if thing.moved { Text("It changed after this question: no verdict of it is taken.").words(12).foregroundStyle(HubPalette.amberInk) }
                    if thing.preview != nil || thing.link != nil {
                        HStack(spacing: 10) {
                            if thing.preview != nil {
                                Button(reading ? "Hide it" : "Read it") { reading.toggle() }.buttonStyle(InboxLinkStyle(size: 12)).accessibilityIdentifier("hub.card.act.preview.\(thing.id)")
                            }
                            if let link = thing.link { HubCardLink(feed: feed, title: "Open", act: .link(link), id: "open.\(thing.id)") }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let sent = thing.sent {
                    CardTag(text: sent.words, tone: sent.verdict == .approve ? .good : sent.verdict == .reject ? .bad : .plain)
                } else if !thing.moved {
                    HStack(spacing: 4) {
                        ForEach(verdicts, id: \.self) { verdict in
                            let on = thing.marked == verdict
                            HubCardButton(feed: feed, title: RequestCard.verdictNames[verdict] ?? verdict.rawValue, act: .verdict(thing.id, verdict),
                                          style: CardButtonStyle(kind: !on ? .plain : verdict == .approve ? .good : verdict == .reject ? .bad : .on, size: .small),
                                          id: "verdict.\(thing.id).\(verdict.rawValue)")
                                .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
            }
            if reading, let preview = thing.preview { Text(preview).words(12).foregroundStyle(HubPalette.inkSoft).textSelection(.enabled).padding(.top, 6) }
            if let hint = thing.reasonHint {
                CardTextField(id: "reason." + thing.id, text: card.draft.reasons?[thing.id] ?? "", hint: hint, bad: thing.reasonMissing, label: hint,
                              write: { feed.write($0, in: .reason(thing.id), of: card.row.id) })
                    .padding(.top, 8)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }
}

/// Work proposed, as a tree (A-I08).
struct HubCardTasks: View {
    @ObservedObject var feed: HubInboxFeed
    let card: RequestCard

    var body: some View {
        if let tree = card.tree {
            CardBox(head: {
                Text(tree.head).ink(12.5, .semibold).foregroundStyle(HubPalette.ink).accessibilityIdentifier("hub.card.head")
                Spacer(minLength: 8)
                HubCardLink(feed: feed, title: "All", act: .markAll, id: "markAll")
                HubCardLink(feed: feed, title: "None", act: .markNone, id: "markNone")
            }, content: {
                VStack(spacing: 0) {
                    ForEach(Array(tree.lines.enumerated()), id: \.element.id) { index, line in
                        if index > 0 { CardLine() }
                        HubCardTask(line: line) { feed.press(card: .mark(line.id)) }
                    }
                }
            }, foot: { Text(tree.foot).ink(12.5).foregroundStyle(HubPalette.muted).accessibilityIdentifier("hub.card.foot") })
            HubCardTwo(feed: feed, card: card)
        }
    }
}

/// `.tr`.
struct HubCardTask: View {
    let line: RequestCard.Line
    let press: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: press) {
            HStack(alignment: .top, spacing: 10) {
                CardMark(on: line.on)
                VStack(alignment: .leading, spacing: 0) {
                    Text(line.title).words(13, .semibold).foregroundStyle(HubPalette.ink)
                    if let detail = line.detail { Text(detail).words(12).foregroundStyle(HubPalette.muted).lineLimit(4) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let who = line.who { Text(who).ink(12).foregroundStyle(HubPalette.muted).fixedSize() }
            }
            .padding(EdgeInsets(top: 8, leading: [12, 40, 68][min(line.depth, 2)], bottom: 8, trailing: 12))
            .background(hovering ? CardInk.hover : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityIdentifier("hub.card.mark.\(line.id)")
        .accessibilityLabel([line.title, line.detail, line.who].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(line.on ? [.isButton, .isSelected] : .isButton)
    }
}

/// What a card adds under the dots.
struct HubCardMore: View {
    let feed: HubInboxFeed
    let card: RequestCard
    let name: String

    var body: some View {
        if card.press(.skip) != nil, !isDecision { line(.skip, "Skip it", "\(name) decides or drops it", "skip") }
        if card.press(.setAside) != nil, !isDecision { line(.setAside, "Set it aside", "Leaves To do, you can still answer", "setAside") }
    }

    /// Of a decision, «None of these» is on its page.
    private var isDecision: Bool { if case .decision = card.body { return true }; return false }

    private func line(_ act: CardAct, _ title: String, _ small: String, _ id: String) -> some View {
        HubInboxSheetLine(button: ItemButton(.popMore, title, small: small), lamp: nil, lamps: false) {
            feed.opened = nil
            feed.press(card: act)
        }
        .accessibilityIdentifier("hub.card.act.\(id)")
    }
}
