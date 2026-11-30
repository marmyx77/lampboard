import LampBoardCore
import SwiftUI

/// Questions together, one send (A-I02, A-I03, A-I04).
struct HubCardQuestions: View {
    @ObservedObject var feed: HubInboxFeed
    let card: RequestCard
    let item: InboxItem

    var body: some View {
        let quick = card.quick
        if quick.isEmpty { form } else { options(quick) }
    }

    private func options(_ quick: [InboxItem.Option]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let prompt = card.quickPrompt { Text(prompt).words(14, .semibold, line: 1.35).foregroundStyle(HubPalette.ink).padding(.top, 18) }
            VStack(spacing: 8) {
                ForEach(quick) { option in
                    HubInboxOption(option: option, marked: option.proposed && item.prior == nil) { feed.pressQuick(option) }.measured("option " + option.button.title)
                }
            }
            .padding(.top, 16)
        }
    }

    @ViewBuilder private var form: some View {
        let asks = card.asks, missing = card.missing
        VStack(alignment: .leading, spacing: 20) {
            ForEach(asks) { HubCardQuestion(feed: feed, row: card.row.id, ask: $0).id("q-" + $0.id) }
        }
        .padding(.top, 18)
        if !missing.isEmpty {
            CardNoteBox(note: CardNote(.bad, .know, "\(missing.count) to finish before sending")) {
                MockFlow(spacing: 6) {
                    ForEach(missing.prefix(6), id: \.id) { one in
                        HubCardButton(feed: feed, title: one.title, act: .jump(one.id), style: CardButtonStyle(size: .small), id: "jump.\(one.id)")
                    }
                }
            }
            .frame(maxWidth: 640)
        }
        MockFlow(spacing: 6) {
            HubCardButton(feed: feed, title: "Send \(RequestCard.answersCount(asks.count))", act: .send, style: CardButtonStyle(kind: .primary), id: "send")
            if asks.flatMap(\.choices).contains(where: \.proposed) {
                HubCardButton(feed: feed, title: "Take all the proposals", act: .propose, style: CardButtonStyle(), id: "propose")
            }
            Text(card.answeredLine).ink(12).foregroundStyle(HubPalette.muted).accessibilityIdentifier("hub.card.answered")
        }
        .padding(.top, 14)
    }
}

struct HubCardQuestion: View {
    let feed: HubInboxFeed
    let row: String
    let ask: RequestCard.Ask

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            (Text(ask.title).fontWeight(.semibold).foregroundColor(ask.problem == nil ? HubPalette.ink : InboxInk.redInk)
                + Text(ask.required ? "" : "  optional").font(.system(size: 12)).foregroundColor(HubPalette.muted)).words(14, line: 1.35).measured("ask " + ask.title)
            if let help = ask.help { Text(help).words(12.5).foregroundStyle(HubPalette.muted).padding(.top, 2) }
            answer
            if let problem = ask.problem { CardError(text: problem) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain).accessibilityLabel(ask.title)
    }

    @ViewBuilder private var answer: some View {
        switch ask.kind {
        case .one, .many:
            VStack(spacing: 2) {
                ForEach(ask.choices, id: \.identity) { choice in
                    CardPickRow(id: "pick.\(ask.id).\(choice.id)", title: choice.label, detail: choice.detail, proposal: choice.proposed, on: choice.on, round: ask.kind == .one) {
                        feed.press(card: .pick(ask.id, choice.id))
                    }
                    if choice.custom, choice.on {
                        CardTextField(id: "word." + ask.id, text: ask.text, hint: choice.placeholder ?? "", bad: ask.problem != nil, label: choice.label,
                                      write: { feed.write($0, in: .word(ask.id), of: row) })
                            .padding(EdgeInsets(top: 0, leading: 38, bottom: 4, trailing: 10))
                    }
                }
            }
            .padding(.top, 6).padding(.leading, -10)
        case .number(let hint):
            CardTextField(id: "word." + ask.id, text: ask.text, hint: hint, bad: ask.problem != nil, width: 120, label: ask.title,
                          write: { feed.write($0, in: .word(ask.id), of: row) })
                .padding(.top, 6)
        case .text(let max):
            VStack(alignment: .leading, spacing: 0) {
                CardTextArea(id: "word." + ask.id, text: ask.text, bad: ask.problem != nil, label: ask.title, write: { feed.write($0, in: .word(ask.id), of: row) })
                // A browser's textarea stands on its line's foot: 6.2 points under it.
                if let max { CardHint("\(ask.text.utf16.count) of \(max)").padding(.top, 6.2) }
            }
            .padding(.top, 6)
        }
    }
}
