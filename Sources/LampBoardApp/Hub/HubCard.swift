import LampBoardCore
import SwiftUI

/// The card of a request, as the approved mock draws it: what was refused, what is said over
/// it, its body by its kind, and the line of who may answer (D345).
struct HubCard: View {
    @ObservedObject var feed: HubInboxFeed
    @ObservedObject var desk: HubCardDesk
    let item: InboxItem

    var body: some View {
        if let card = feed.card(item.row) {
            if let outcomes = card.outcomes { HubDecisionOutcomes(feed: feed, outcomes: outcomes) }
            if let refused = desk.refused[item.row.id] { box(card.note(refused)) }
            if let kept { keptBox(kept) }
            if feed.isCardDrawn(item, card) {
                if card.body != .unreadable, let about = card.about { HubCardAbout(feed: feed, about: about, host: HubInboxFeed.split(item.row.id)?.host) }
                ForEach(Array(card.notes.enumerated()), id: \.offset) { _, note in box(note) }
                if card.body == .unreadable { unreadable }
                else if !card.isSetAside || card.draft.answering == true { content(card).disabled(!card.isOpen) }
                if let said = desk.said[item.row.id] { CardHint(said).padding(.top, 10).accessibilityIdentifier("hub.card.said") }
                acts(card)
            } else if card.wantsWhole { Color.clear.frame(height: 0).onAppear { desk.need(item.row) } }
        }
    }

    @ViewBuilder private func content(_ card: RequestCard) -> some View {
        switch card.body {
        case .questions: HubCardQuestions(feed: feed, card: card, item: item)
        case .confirm: HubCardConfirm(feed: feed, card: card)
        case .list: HubCardList(feed: feed, card: card)
        case .verdicts: HubCardVerdicts(feed: feed, card: card)
        case .tasks: HubCardTasks(feed: feed, card: card)
        case .decision: HubDecision(feed: feed, card: card)
        case .coming, .unreadable: HubCardComing()
        }
        if card.wantsWhole { Color.clear.frame(height: 0).onAppear { desk.need(item.row) } }
    }

    // MARK: said over it

    private func box(_ note: CardNote) -> some View {
        CardNoteBox(note: note) {
            if let button = note.button {
                Button(button.title) { feed.press(card: button.act) }
                    .buttonStyle(CardButtonStyle(kind: .primary)).accessibilityIdentifier("hub.card.act.note")
            }
        }
    }

    /// Pressed, and it did not leave.
    private var kept: InboxLocal? {
        guard let local = item.here.local, local.stage == .kept, local.say.kind.isCard else { return nil }
        return local
    }

    private func keptBox(_ local: InboxLocal) -> some View {
        let machine = item.here.offline.map { "\($0) does not answer. " } ?? ""
        let note = CardNote(.bad, .know, "Not recorded", machine + "Nothing was done with your answer, it is safe to send again.")
        return CardNoteBox(note: note) {
            HStack(spacing: 6) {
                Button("Send again") { feed.press(ItemButton(.resend, "Send again")) }
                    .buttonStyle(CardButtonStyle(kind: .primary)).disabled(item.here.offline != nil).accessibilityIdentifier("hub.card.act.resend")
                Button("Discard") { feed.press(ItemButton(.discard, "Discard")) }
                    .buttonStyle(CardButtonStyle()).accessibilityIdentifier("hub.card.act.discard")
            }
        }
    }

    private var unreadable: some View {
        MockFlow(spacing: 8) {
            Button("Ask \(item.name) again") { feed.press(card: .askAgain) }.buttonStyle(CardButtonStyle(kind: .primary, size: .two)).accessibilityIdentifier("hub.card.act.askAgain")
            Button("Show what was written") { feed.press(card: .written) }.buttonStyle(CardButtonStyle(kind: .ghost, size: .two)).accessibilityIdentifier("hub.card.act.written")
        }
        .padding(.top, 16)
    }

    // MARK: who answers, and what else can be done

    @ViewBuilder private func acts(_ card: RequestCard) -> some View {
        // A proposal to put cards away has its two buttons and no others (D420, mock 2).
        if !card.isTidy { actsDrawn(card) }
    }

    private func actsDrawn(_ card: RequestCard) -> some View {
        MockFlow(spacing: 6) {
            // Who may answer, as the machine said it (A-U05); nothing drawn where it said nothing.
            if !card.isDecision, let audience = card.body == .unreadable ? "Can answer: Nobody yet" : card.audience {
                HStack(spacing: 5) {
                    HubCardPerson()
                    Text(audience).ink(12)
                }
                .foregroundStyle(HubPalette.muted).accessibilityElement(children: .combine).accessibilityIdentifier("hub.card.audience").measured("audience")
            }
            if case .decision = card.body, card.press(.none) != nil {
                Button("None of these") { feed.press(card: .none) }.buttonStyle(InboxButtonStyle.acts()).accessibilityIdentifier("hub.card.act.none").measured("button None of these#acts")
            }
            ForEach(item.actions, id: \.drawn) { button in
                if button.act == .popMore {
                    Button { feed.press(button) } label: { InboxDots() }.buttonStyle(InboxButtonStyle.acts(.ghost, bare: true))
                        .accessibilityLabel("More").accessibilityIdentifier("hub.inbox.action.more").measured("button #more")
                } else {
                    Button(button.title) { feed.press(button) }.buttonStyle(InboxButtonStyle.acts(button.kind)).disabled(!button.enabled)
                        .accessibilityIdentifier("hub.inbox.action.\(button.id)").measured("button \(button.title)#acts")
                }
            }
        }
        .padding(.top, 14)
    }
}

/// The mock's person.
struct HubCardPerson: View {
    private static let path = SVGPath.path("M5.8 5A2.2 2.2 0 1 1 10.2 5A2.2 2.2 0 1 1 5.8 5z M3.5 13A4.5 4.3 0 0 1 12.5 13")
    var body: some View {
        Self.path.applying(CGAffineTransform(scaleX: 0.875, y: 0.875))
            .stroke(style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)).frame(width: 14, height: 14)
    }
}

/// Its form is on its way.
struct HubCardComing: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 5).fill(HubPalette.soft).frame(height: 10)
                    RoundedRectangle(cornerRadius: 5).fill(HubPalette.soft).frame(width: 200, height: 8)
                }
            }
        }
        .modifier(InboxPulse(on: true)).padding(.top, 18).accessibilityLabel("Loading").accessibilityIdentifier("hub.card.coming")
    }
}

/// A card's button: its act, drawn as the mock's.
struct HubCardButton: View {
    let feed: HubInboxFeed
    let title: String
    let act: CardAct
    var style = CardButtonStyle(size: .two)
    var off = false
    let id: String

    var body: some View {
        Button(title) { feed.press(card: act) }.buttonStyle(style).disabled(off).accessibilityIdentifier("hub.card.act.\(id)").measured("button " + title + "#" + id)
    }
}

/// `.lk`.
struct HubCardLink: View {
    let feed: HubInboxFeed
    let title: String
    let act: CardAct
    let id: String
    var body: some View {
        Button(title) { feed.press(card: act) }.buttonStyle(InboxLinkStyle(size: 12)).accessibilityIdentifier("hub.card.act.\(id)")
    }
}
