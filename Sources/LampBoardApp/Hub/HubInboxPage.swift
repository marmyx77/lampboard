import AppKit
import ClarcChatKit
import LampBoardCore
import SwiftUI
import UniformTypeIdentifiers

/// One item as a conversation, as the approved mock draws it: who it is with, what
/// it asks, where the words are, the thread, and the field that is always open.
/// What it says and offers is `InboxItem`'s.
struct HubInboxItemView: View {
    @ObservedObject var feed: HubInboxFeed
    let item: InboxItem

    /// The mock's `max-width` of what is in the page.
    static let widest: CGFloat = 620

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(HubPalette.line).frame(height: 1)
            ScrollViewReader { scroll in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) { content }
                        .frame(maxWidth: Self.widest, alignment: .leading)
                        .padding(EdgeInsets(top: 18, leading: 22, bottom: 20, trailing: 22))
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(maxHeight: .infinity)
                .onReceive(feed.cards.$jump) { jump in if let jump { scroll.scrollTo("q-" + jump.id, anchor: .center) } }
            }
            HubInboxComposer(feed: feed, item: item)
        }
        .onDrop(of: [.fileURL, .image], isTargeted: nil) { feed.drop($0, on: item.row.id) }
    }

    private var header: some View {
        HStack(spacing: 0) {
            let who = item.who
            let place = item.projectInHeader
            HStack(spacing: 7) {
                if who.conversation { InboxLamp(status: feed.lamp(item.row)) }
                projectWord(Text(who.name).ink(12.5, .semibold).foregroundStyle(HubPalette.ink).fixedSize(), opens: place == .name)
                if !who.sub.isEmpty {
                    projectWord(Text(who.sub).ink(12.5).foregroundStyle(HubPalette.muted).truncationMode(.tail), opens: place == .sub)
                }
            }
            // Its own elements, so that the project's name is a button VoiceOver presses too.
            .accessibilityElement(children: .contain).accessibilityIdentifier("hub.inbox.item.who")
            Spacer(minLength: 8)
            if let button = item.conversation {
                Button { feed.press(button) } label: {
                    HStack(spacing: 6) {
                        InboxIconView(.terminal)
                        Text(button.title)
                    }
                }
                .buttonStyle(InboxButtonStyle()).accessibilityIdentifier("hub.inbox.session")
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 12)
        .frame(minHeight: 52)
    }

    /// The project's name in the header opens the project's page.
    @ViewBuilder private func projectWord(_ word: some View, opens: Bool) -> some View {
        if opens {
            Button { feed.openProject(item.row) } label: { word }.buttonStyle(.plain)
                .tooltip("Open the project \(item.row.project)")
                .accessibilityIdentifier("hub.inbox.item.project")
        } else {
            word
        }
    }

    @ViewBuilder private var content: some View {
        chips
        InboxBalanced {
            Text(item.title).tracking(-0.3).words(20, .bold, line: 1.25).foregroundStyle(HubPalette.ink)
                .textSelection(.enabled).offset(y: 0.5).accessibilityIdentifier("hub.inbox.item.title").measured("title")
        }
        // A form's own words, where the plain page has the form written out.
        let says = feed.card(item.row)?.say ?? item.say
        if !says.isEmpty {
            // Markdown drawn as the Hub draws the agents' replies (A-A26); plain words keep their line.
            if InboxItem.isMarkdown(says) {
                MarkdownContentView(text: says).padding(.top, 6).accessibilityIdentifier("hub.inbox.say.markdown")
            } else {
                Text(says).words(14, line: 1.5).foregroundStyle(HubPalette.inkSoft).textSelection(.enabled).padding(.top, 6)
            }
        }
        if let leave = item.leave {
            (Text("If you leave it:").fontWeight(.semibold).foregroundColor(HubPalette.inkSoft) + Text(" " + leave)).words(13)
                .foregroundStyle(HubPalette.muted).padding(.top, 10).accessibilityIdentifier("hub.inbox.leave")
        }
        HubInboxItemPictures(feed: feed, row: item.row)
        if let act = item.act { HubInboxAct(act: act.act, deadline: act.deadline, outcome: act.outcome) }
        if let proposal = item.proposal { role(proposal) }
        ForEach(item.notes, id: \.self) { Text($0).words(13).foregroundStyle(HubPalette.muted).padding(.top, 10) }
        HubInboxTrip(feed: feed, clock: feed.clock, item: item)
        HubInboxProducts(feed: feed, previews: feed.previews, row: item.row)
        HubInboxAsk(feed: feed, item: item)
        if feed.card(item.row)?.isTidy != true { HubListClose(feed: feed, item: item) }
        if let said = feed.said {
            Text(said).words(12.5).foregroundStyle(feed.saidBad ? InboxInk.redInk : HubPalette.muted).padding(.top, 10)
                .accessibilityIdentifier("hub.inbox.sent")
        }
        HubInboxThread(feed: feed, item: item)
        HubInboxDetails(feed: feed, item: item)
    }

    private var chips: some View {
        MockFlow(spacing: 6) {
            let kind = item.kind
            Text(kind.text).ink(11.5, .semibold).foregroundStyle(Self.ink(kind.tone))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5).fill(Self.fill(kind.tone)))
                .accessibilityIdentifier("hub.inbox.item.kind")
            // Where it comes from: Paperclip's «Watchdog» (A-M15).
            if let origin = item.origin {
                Text(origin).ink(11.5, .semibold).foregroundStyle(InboxInk.accentInk)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5).stroke(InboxInk.accentInk.opacity(0.4)))
                    .accessibilityIdentifier("hub.inbox.item.origin")
            }
            let more = feed.card(item.row)?.chips ?? []
            ForEach(Array(item.chips.dropLast()) + more + Array(item.chips.suffix(1)), id: \.self) { Text($0).ink(12).foregroundStyle(HubPalette.muted) }
        }
        .padding(.bottom, 8)
    }

    static func ink(_ tone: String) -> Color {
        switch tone {
        case "decide": return InboxInk.accentInk
        case "do": return HubPalette.amberInk
        case "know": return InboxInk.redInk
        case "closed": return HubPalette.muted
        case "grey": return HubPalette.inkSoft
        default: return HubPalette.greenInk
        }
    }

    static func fill(_ tone: String) -> Color {
        switch tone {
        case "decide": return HubPalette.accentSoft
        case "do": return HubPalette.amberSoft
        case "know": return InboxInk.redSoft
        case "closed": return HubPalette.soft
        case "grey": return HubPalette.soft
        default: return InboxInk.greenSoft
        }
    }

    private func role(_ proposal: ItemFacts.Proposal) -> some View {
        var parts = [proposal.agent, "\(TeamChange.tokens(proposal.estimated ?? proposal.tokens)) tokens a week"]
        if let boss = proposal.reportsTo { parts.append("reports to \(boss)") }
        parts.append("account \(item.row.account), from the project")
        return HubInboxBox {
            (Text(proposal.name).fontWeight(.semibold) + Text(" · " + parts.joined(separator: " · "))).words(13).foregroundStyle(HubPalette.ink)
            if proposal.why != item.say { Text(proposal.why).words(12).foregroundStyle(HubPalette.muted).padding(.top, 8) }
        }
        .padding(.top, 14)
    }
}

extension HubInboxFeed {
    /// The lamp of an item's conversation: its state in the column, else whether its
    /// machine says it runs.
    func lamp(_ row: RegistroInboxJSON.RowPayload) -> SessionStatus? {
        guard let session = row.facts?.session else { return row.facts?.route?.kind == .live ? .idle : nil }
        return hands.status(session.id) ?? (session.live ? .idle : nil)
    }

    /// Pictures let go on the page.
    func drop(_ providers: [NSItemProvider], on id: String, slot: Int? = nil) -> Bool {
        guard row.map({ item($0).takesFiles }) == true else { return false }
        var taken = false
        for provider in providers.prefix(ItemFile.maxPerMessage) {
            if provider.canLoadObject(ofClass: URL.self) {
                taken = true
                _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                    guard let url, let data = try? Data(contentsOf: url) else { return }
                    Task { @MainActor in self?.attach([data], to: id, slot: slot) }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                taken = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.png.identifier) { [weak self] data, _ in
                    guard let data else { return }
                    Task { @MainActor in self?.attach([data], to: id, slot: slot) }
                }
            }
        }
        return taken
    }
}
