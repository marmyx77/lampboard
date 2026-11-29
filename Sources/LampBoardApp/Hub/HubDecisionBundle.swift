import LampBoardCore
import SwiftUI

/// Choices that belong together: each marked, all sent at once (A-D11).
struct HubDecisionBundle: View {
    @ObservedObject var feed: HubInboxFeed
    let bundle: CardBundle

    var body: some View {
        CardBox(head: {
            Text(bundle.title ?? "They belong together").ink(12.5, .semibold).foregroundStyle(HubPalette.ink)
            Text(bundle.line).ink(12).foregroundStyle(HubPalette.muted)
        }, content: {
            VStack(spacing: 0) {
                ForEach(Array(bundle.members.enumerated()), id: \.element.id) { index, member in
                    if index > 0 { CardLine() }
                    // Beside its name where both fit, else under it: no word is broken and nothing is cut.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: 10) {
                            words(member).frame(minWidth: 130, maxWidth: .infinity, alignment: .leading)
                            HStack(spacing: 6) { buttons(member) }.fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            words(member).frame(maxWidth: .infinity, alignment: .leading)
                            MockFlow(spacing: 6) { buttons(member) }
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                }
            }
        }, foot: { EmptyView() })
        if bundle.isTogether {
            MockFlow(spacing: 6) {
                Button(bundle.chosen == 0 ? "Send together" : "Send \(bundle.chosen) together") { feed.sendBundle() }
                    .buttonStyle(CardButtonStyle(kind: .primary)).disabled(!bundle.isReady).accessibilityIdentifier("hub.card.act.bundleSend")
                if !bundle.proposals.isEmpty {
                    Button("Take all the proposals") { for one in bundle.proposals { feed.pick(one.option, of: one.id, always: true) } }
                        .buttonStyle(CardButtonStyle()).accessibilityIdentifier("hub.card.act.bundleAll")
                }
                Text(bundle.line).ink(12).foregroundStyle(HubPalette.muted)
            }
            .padding(.top, 14)
        }
    }

    private func words(_ member: CardBundle.Member) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(member.title).words(13).foregroundStyle(HubPalette.ink)
            if bundle.isTogether { Text(member.detail).words(12).foregroundStyle(HubPalette.muted) }
        }
    }

    @ViewBuilder private func buttons(_ member: CardBundle.Member) -> some View {
        if bundle.isTogether {
            ForEach(member.options) { option in
                Button(option.title) { feed.pick(option.id, of: member.id) }
                    .buttonStyle(CardButtonStyle(kind: member.picked == option.id ? .on : .plain, size: .small)).disabled(option.off != nil)
                    .accessibilityIdentifier("hub.card.bundle.\(member.id).\(option.id)")
                    .accessibilityAddTraits(member.picked == option.id ? .isSelected : [])
            }
        } else if member.id != feed.chosen {
            Button("Open") { feed.open(member.id) }.buttonStyle(InboxLinkStyle(size: 12)).accessibilityIdentifier("hub.card.bundle.open.\(member.id)")
        }
    }
}

@MainActor
extension HubInboxFeed {

    private func siblings(_ card: RequestCard) -> [RequestCard] {
        guard card.facts.bundle != nil, let host = Self.split(card.row.id)?.host else { return [] }
        return rows.filter { $0.id.hasPrefix(host + "/") && $0.facts?.request?.bundle != nil && drafts.local[$0.id]?.travels != true }.compactMap(self.card)
    }

    func bundle(_ card: RequestCard) -> CardBundle? { CardBundle(of: card, among: siblings(card)) }

    func pick(_ option: String, of id: String, always: Bool = false) {
        let draft = drafts.cards?[id] ?? CardDraft()
        mark(id, draft.with { $0.option = !always && draft.option == option ? nil : option })
    }

    @discardableResult
    func sendBundle() -> Bool {
        guard let card, let bundle = bundle(card), bundle.isReady else { return false }
        for one in bundle.answers(siblings(card)) { say(one.row, .respond, one.text, response: one.response) }
        return true
    }
}
