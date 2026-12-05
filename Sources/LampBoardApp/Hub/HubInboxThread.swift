import AppKit
import LampBoardCore
import SwiftUI

/// The conversation about an item: the agents' words on the left, the person's on
/// the right, each with how far it got.
struct HubInboxThread: View {
    @ObservedObject var feed: HubInboxFeed
    let item: InboxItem

    var body: some View {
        let messages = item.thread
        if !messages.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Conversation about this").ink(11.5, .semibold).foregroundStyle(InboxInk.faint)
                ForEach(messages) { message in
                    switch message.by {
                    case .rule: Text("\(message.at) · \(message.text)").words(12.5, line: 1.5).foregroundStyle(HubPalette.muted)
                    case .agent: agent(message)
                    case .you: you(message)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 22)
            .accessibilityElement(children: .contain).accessibilityIdentifier("hub.inbox.thread")
        }
    }

    private func agent(_ message: InboxItem.Message) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(message.name).ink(12, .semibold).foregroundStyle(HubPalette.inkSoft)
                Text(message.at).ink(12).foregroundStyle(InboxInk.faint)
            }
            pictures(message)
            Text(message.text).words(13.5, line: 1.5).foregroundStyle(HubPalette.inkSoft).textSelection(.enabled)
        }
    }

    private func you(_ message: InboxItem.Message) -> some View {
        let bad = message.tone == .no
        return VStack(alignment: .trailing, spacing: 2) {
            pictures(message)
            if !message.text.isEmpty {
                InboxBubble {
                    Text(message.text).words(13.5, line: 1.5).foregroundStyle(bad ? InboxInk.redInk : InboxInk.bubble).textSelection(.enabled)
                }
                .padding(.horizontal, InboxBubble.inset).padding(.vertical, 8)
                .background(UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12, bottomTrailingRadius: 3, topTrailingRadius: 12)
                    .fill(bad ? InboxInk.redSoft : HubPalette.accentSoft))
            }
            HStack(spacing: 4) {
                Text(message.state).ink(11.5).foregroundStyle(bad ? InboxInk.redInk : message.tone == .ok ? HubPalette.greenInk : InboxInk.faint)
                ForEach(message.buttons) { button in
                    Text("·").ink(11.5).foregroundStyle(InboxInk.redInk)
                    Button(button.title) { feed.press(button) }.buttonStyle(InboxLinkStyle()).accessibilityIdentifier("hub.inbox.action.\(button.id)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder private func pictures(_ message: InboxItem.Message) -> some View {
        if !message.files.isEmpty || !message.here.isEmpty {
            MockFlow(spacing: 6) {
                ForEach(message.files, id: \.id) { file in
                    if file.type.hasPrefix("image/") {
                        InboxThumb(image: feed.files.shown[file.id]).onAppear { ask(file) }
                            .accessibilityLabel("Attached screenshot").accessibilityIdentifier("hub.inbox.picture")
                    } else {
                        // A document a role attached for review (item 83): its name, as it gave it.
                        InboxFileChip(file: file)
                    }
                }
                ForEach(message.here, id: \.self) { name in InboxThumb(image: feed.files.here(name)).accessibilityLabel("Attached screenshot") }
            }
        }
    }

    private func ask(_ file: ItemFile) {
        guard let (host, id) = HubInboxFeed.split(item.row.id) else { return }
        feed.files.need(file, item: id, host: host)
    }
}

/// The pictures kept with the item on its machine, at most three, drawn under its words as
/// the mock's (m2 «img»): fetched from that machine as a message's are (A-A26).
struct HubInboxItemPictures: View {
    @ObservedObject var feed: HubInboxFeed
    let row: RegistroInboxJSON.RowPayload

    var body: some View {
        if let pictures = row.facts?.pictures, !pictures.isEmpty {
            MockFlow(spacing: 6) {
                ForEach(pictures, id: \.id) { file in
                    InboxThumb(image: feed.files.shown[file.id]).onAppear { ask(file) }
                        .accessibilityLabel("Attached picture \(file.name)").accessibilityIdentifier("hub.inbox.item.picture")
                }
            }
            .padding(.top, 10)
            .accessibilityElement(children: .contain).accessibilityIdentifier("hub.inbox.item.pictures")
        }
    }

    private func ask(_ file: ItemFile) {
        guard let (host, id) = HubInboxFeed.split(row.id) else { return }
        feed.files.need(file, item: id, host: host)
    }
}

/// The words of a bubble that is at most 88% of the line, its inset on each side
/// with them, as the mock's.
struct InboxBubble: SwiftUI.Layout {
    static let inset: CGFloat = 12
    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
        guard let one = subviews.first else { return .zero }
        let most = proposal.width.map { ($0 + 2 * Self.inset) * 0.88 - 2 * Self.inset }
        let size = one.sizeThatFits(ProposedViewSize(width: most, height: nil))
        // Words that wrap take the whole width they may, as in the mock.
        guard let most, most.isFinite, one.sizeThatFits(.unspecified).width > most else { return size }
        return CGSize(width: most, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// The field that is always open, its pictures, and where its words go, said before
/// they are sent.
struct HubInboxComposer: View {
    @ObservedObject var feed: HubInboxFeed
    let item: InboxItem
    @State private var height: CGFloat = HubInboxEditor.line + 14
    @State private var focused = false

    var body: some View {
        let id = item.row.id, goes = item.goes, pictures = feed.drafts.files[id] ?? []
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(HubPalette.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 0) {
                if !pictures.isEmpty {
                    MockFlow(spacing: 6) {
                        ForEach(pictures, id: \.self) { InboxThumb(image: feed.files.here($0)).accessibilityLabel("Attached") }
                        Button("Remove") { feed.dropFiles(id) }.buttonStyle(InboxButtonStyle(kind: .ghost)).accessibilityIdentifier("hub.inbox.files.remove")
                    }
                    .padding(.bottom, 6)
                }
                HStack(alignment: .bottom, spacing: 4) {
                    HubInboxEditor(text: feed.text(id), hint: item.hint, enabled: goes.writes, focus: feed.writing,
                                   write: { feed.write(id, $0) }, send: { feed.sendWords() }, pictures: { feed.attach($0, to: id) }, height: $height)
                        .frame(height: height)
                    if item.takesFiles { HubInboxClip { feed.attach(feed.hands.pictures(true), to: id) } }
                    Button { feed.sendWords() } label: { InboxIconView(.send) }
                        .buttonStyle(InboxButtonStyle(kind: .primary, bare: true)).disabled(!goes.writes)
                        .accessibilityLabel("Send").accessibilityIdentifier("hub.inbox.send")
                }
                .padding(EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 5))
                .inboxBox(HubPalette.panel, HubPalette.line2, radius: 10)
                .frame(maxWidth: HubInboxItemView.widest)
                HStack(spacing: 6) {
                    Text(goes.text).words(11.5).foregroundStyle(goes.tone == .no ? InboxInk.redInk : goes.tone == .wait ? HubPalette.amberInk : HubPalette.muted)
                        .accessibilityIdentifier("hub.inbox.goes")
                    if let button = goes.button {
                        Button(button.title) { feed.press(button) }.buttonStyle(InboxLinkStyle()).accessibilityIdentifier("hub.inbox.action.\(button.id)")
                    }
                }
                .frame(maxWidth: HubInboxItemView.widest, alignment: .leading)
                .padding(.top, 6)
            }
            .padding(EdgeInsets(top: 10, leading: 22, bottom: 12, trailing: 22))
        }
        .background(HubPalette.window)
    }
}

/// The composer's clip.
struct HubInboxClip: View {
    let press: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: press) {
            InboxIconView(.clip).foregroundStyle(hovering ? HubPalette.ink : HubPalette.muted).padding(8)
                .background(RoundedRectangle(cornerRadius: 7).fill(hovering ? HubPalette.soft : .clear)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityLabel("Attach").accessibilityIdentifier("hub.inbox.attach")
    }
}

/// «Details», folded: why, as filed, the check, the item, its timeline.
struct HubInboxDetails: View {
    @ObservedObject var feed: HubInboxFeed
    let item: InboxItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { feed.detailsOpen.toggle() } label: {
                HStack(spacing: 3.6) {
                    InboxDisclosure(open: feed.detailsOpen)
                    Text("Details").ink(12)
                }
                .foregroundStyle(InboxInk.faint).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier("hub.inbox.details").accessibilityValue(feed.detailsOpen ? "expanded" : "collapsed")
            if feed.detailsOpen {
                Grid(alignment: .topLeading, horizontalSpacing: 10, verticalSpacing: 4) {
                    ForEach(Array((item.details + (feed.card(item.row)?.details ?? [])).enumerated()), id: \.offset) { _, detail in
                        GridRow {
                            Text(detail.name).ink(12).foregroundStyle(InboxInk.faint).frame(width: 110, alignment: .leading)
                            Group {
                                if detail.code { Text(detail.text).font(.system(size: 11, design: .monospaced)).lineSpacing(3).padding(.vertical, 1.5) }
                                else { Text(detail.text).words(12) }
                            }
                            .foregroundStyle(HubPalette.muted).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
        .padding(.top, 21.5)
    }
}

/// The browser's own disclosure triangle.
struct InboxDisclosure: View {
    let open: Bool
    var body: some View {
        Path { p in
            p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 6.6, y: 3.9)); p.addLine(to: CGPoint(x: 0, y: 7.8)); p.closeSubpath()
        }
        .fill().frame(width: 6.6, height: 7.8).rotationEffect(.degrees(open ? 90 : 0)).frame(width: 7, height: 8, alignment: .leading)
    }
}
