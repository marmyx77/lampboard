import AppKit
import LampBoardCore
import SwiftUI

/// The Inbox at the centre, as the approved mock draws it: the list on the
/// left, the chosen item's page beside it.
struct HubInboxView: View {
    @ObservedObject var feed: HubInboxFeed
    /// The sessions LampBoard sees, for the line under the headline.
    let sessions: Int

    var body: some View {
        HStack(spacing: 0) {
            HubInboxList(feed: feed, sessions: sessions).frame(minWidth: 280, idealWidth: 399, maxWidth: 399).layoutPriority(1)
            Rectangle().fill(HubPalette.line).frame(width: 1)
            ScrollView(.vertical) {
                Group {
                    if let row = feed.row {
                        HubInboxPage(feed: feed, row: row, page: ItemPage(row, now: Date())).id(row.id)
                    } else {
                        HubInboxZero(inbox: feed.inbox)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(HubPalette.window)
        .background(HubInboxKeys { feed.key($0) })
        .onAppear { feed.settle() }
        .onChange(of: feed.inbox) { feed.settle() }
        .onChange(of: feed.historyShown) { feed.settle() }
        .accessibilityIdentifier("hub.inbox.page")
    }
}

/// The mock's `.ilist`: the sentence, the sections, the foot.
struct HubInboxList: View {
    @ObservedObject var feed: HubInboxFeed
    let sessions: Int
    private var words: ItemWords { ItemWords(now: Date()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let inbox = feed.inbox {
                head(inbox)
                Rectangle().fill(HubPalette.line).frame(height: 1)
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if feed.historyShown { history(inbox) } else { open(inbox) }
                    }
                    .padding(.bottom, 10)
                }
                .frame(maxHeight: .infinity)
                Rectangle().fill(HubPalette.line).frame(height: 1)
                foot(inbox)
            } else {
                Text("No machine sends an Inbox yet. It comes from lampd, the service on a Linux machine.")
                    .css(12.5, lines: nil).foregroundStyle(HubPalette.muted).padding(16)
                Spacer()
            }
        }
    }

    private func head(_ inbox: RegistroInboxJSON.Payload) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HubInboxText.sentence(inbox, words).tracking(-0.15).css(15, .semibold, lines: nil)
                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("hub.inbox.sentence")
            Text(words.beat(inbox, sessions: sessions))
                .css(12, inbox.cantCheck ? .semibold : .regular, lines: nil)
                .foregroundStyle(inbox.cantCheck ? HubInboxText.redInk : HubPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let project = feed.project {
                Button("\(project) only · show all") { feed.showOnly(nil) }.buttonStyle(MockButtonStyle(kind: .ghost)).padding(.top, 4)
                    .accessibilityIdentifier("hub.inbox.filter")
            }
            if let notice = feed.notice {
                Text(notice).css(12, lines: nil).foregroundStyle(HubInboxText.redInk).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("hub.inbox.notice")
            }
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 10, trailing: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func open(_ inbox: RegistroInboxJSON.Payload) -> some View {
        let broken = feed.rows.filter { $0.section == "broken" }, needs = feed.rows.filter { $0.section == "needsYou" }
        let groups = HubInboxText.groups(feed.rows)
        if !broken.isEmpty {
            heading("Broken", HubInboxText.redInk)
            accounts(broken)
        }
        heading("Needs you", HubPalette.amberInk)
        if needs.isEmpty {
            Text(feed.project.map { "Nothing of \($0) needs you." } ?? "Nothing needs you. Agents are working within your rules.").css(12.5, lines: nil).foregroundStyle(HubPalette.muted)
                .padding(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))
        } else {
            accounts(needs)
        }
        if !groups.isEmpty {
            heading("FYI", HubPalette.muted) {
                Button("Clear all") { clearAll() }.buttonStyle(MockLinkStyle(size: 11)).help("Shipped, unverified stays")
                    .accessibilityIdentifier("hub.inbox.clearAll")
            }
            ForEach(groups, id: \.project) { group in
                fold(group)
                if feed.groups.contains(group.project) { ForEach(group.rows, id: \.id) { HubInboxRowView(feed: feed, row: $0, words: words) } }
            }
        }
    }

    @ViewBuilder private func history(_ inbox: RegistroInboxJSON.Payload) -> some View {
        let rows = feed.rows.filter { $0.section == "history" }
        heading("History · every closed item, with the reason", HubPalette.muted) {
            Button("Back to Inbox") { feed.historyShown = false }.buttonStyle(MockLinkStyle(size: 11))
        }
        if rows.isEmpty {
            Text("Nothing closed yet.").css(12.5).foregroundStyle(HubPalette.muted)
                .padding(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))
        }
        ForEach(rows, id: \.id) { HubInboxRowView(feed: feed, row: $0, words: words) }
    }

    private func accounts(_ rows: [RegistroInboxJSON.RowPayload]) -> some View {
        let groups = HubInboxText.byAccount(rows)
        return ForEach(groups, id: \.account) { group in
            if HubInboxText.labelled(groups, group.account) {
                Text(group.account.uppercased()).tracking(0.42).css(10.5).foregroundStyle(HubPalette.faint)
                    .padding(EdgeInsets(top: 6, leading: 16, bottom: 2, trailing: 16))
            }
            ForEach(group.rows, id: \.id) { HubInboxRowView(feed: feed, row: $0, words: words) }
        }
    }

    private func heading(_ title: String, _ color: Color) -> some View { heading(title, color) { EmptyView() } }

    private func heading<Trailing: View>(_ title: String, _ color: Color, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 8) {
            Text(title.uppercased()).tracking(0.66).css(11, .semibold, lines: nil).foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            trailing()
        }
        .padding(EdgeInsets(top: 12, leading: 16, bottom: 4, trailing: 16))
    }

    private func fold(_ group: (project: String, account: String, rows: [RegistroInboxJSON.RowPayload])) -> some View {
        HubInboxFold(project: group.project, line: "\(group.account) · \(words.summary(group.rows))", open: feed.groups.contains(group.project)) {
            feed.groups.formSymmetricDifference([group.project])
            feed.settle()
        }
    }

    /// «Shipped, unverified» stays: it leaves only by its check or accepted (I14).
    private func clearAll() {
        for row in feed.rows where row.section == "fyi" && !(row.kind == ItemKind.delivered.rawValue && row.verified != true) {
            feed.act(row.id, .clear)
        }
    }

    private func foot(_ inbox: RegistroInboxJSON.Payload) -> some View {
        HStack(spacing: 10) {
            if let beat = inbox.heartbeat { Text("Checked \(words.clock(beat))").css(11.5) }
            Button((feed.historyShown ? "Inbox" : "History") + " →") { feed.historyShown.toggle() }
                .buttonStyle(MockLinkStyle(size: 11.5, weight: .regular)).accessibilityIdentifier("hub.inbox.history")
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                ForEach(["j", "k", "e", "h", "r"], id: \.self) { MockKbd($0) }
                Text(" keys").css(11.5)
            }
            .frame(height: MockLine.box(11.5))
            .help("j/k move · 1/2 answer · e done · h snooze · r reply · ⌘K ask")
        }
        .foregroundStyle(HubPalette.faint)
        .padding(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
    }
}

/// The mock's `.irow`: its mark, its title, one line under, one time on the right.
struct HubInboxRowView: View {
    @ObservedObject var feed: HubInboxFeed
    let row: RegistroInboxJSON.RowPayload
    let words: ItemWords
    @State private var hovering = false

    var body: some View {
        let chosen = feed.chosen == row.id, closed = row.section == "history"
        let right = words.right(row)
        Button { feed.chosen = row.id } label: {
            HStack(alignment: .top, spacing: 10) {
                HubInboxMark(row: row).frame(width: 14, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 0.5) {
                    Text(ItemPage(row, now: words.now).title).css(13, closed ? .medium : .semibold, lines: nil)
                        .foregroundStyle(closed ? HubPalette.inkSoft : HubPalette.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text(words.under(row)).css(12, lines: nil).foregroundStyle(HubPalette.muted)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(right.text).css(11.5).monospacedDigit().foregroundStyle(HubInboxText.tone(right.tone)).padding(.top, 1)
                    .fixedSize()
            }
            .padding(EdgeInsets(top: 8, leading: 18, bottom: 8.5, trailing: 16))
            .background(chosen ? HubPalette.soft : hovering ? Color.white.opacity(0.03) : .clear)
            .overlay(alignment: .leading) { if chosen { Rectangle().fill(HubPalette.accent).frame(width: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier("hub.inbox.row.\(row.id)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// The mock's `.mk`: a disc, a diamond, a dashed ring, a dot.
struct HubInboxMark: View {
    let row: RegistroInboxJSON.RowPayload
    var body: some View {
        switch (row.section, row.phase) {
        case ("needsYou", _):
            RoundedRectangle(cornerRadius: 1).fill(HubPalette.amber).frame(width: 8, height: 8).rotationEffect(.degrees(45))
                .padding(.leading, 1).padding(.top, 4.5)
        case ("broken", "back"?):
            Circle().fill(HubPalette.green).frame(width: 9, height: 9).padding(.top, 4)
        case ("broken", "cant_tell"?):
            Circle().strokeBorder(HubPalette.red, style: StrokeStyle(lineWidth: 2, dash: [4, 3])).frame(width: 9, height: 9).padding(.top, 4)
        case ("broken", _):
            Circle().fill(HubPalette.red).frame(width: 9, height: 9).padding(.top, 4)
        default:
            Circle().fill(HubPalette.faint).frame(width: 5, height: 5).padding(.top, 7).padding(.leading, 2)
        }
    }
}

/// The mock's `.fgroup`: a project of FYI, folded.
struct HubInboxFold: View {
    let project: String
    let line: String
    let open: Bool
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 10) {
                MockChevron(open: open).foregroundStyle(HubPalette.faint)
                Text(project).css(12.5, .semibold).foregroundStyle(HubPalette.inkSoft).fixedSize()
                Text(line).css(12).foregroundStyle(HubPalette.muted).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
            .background(hovering ? Color.white.opacity(0.03) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier("hub.inbox.group.\(project)")
        .accessibilityValue(open ? "expanded" : "collapsed")
    }
}

/// The mock's `.zero`: nothing chosen, nothing to choose — and, when nothing
/// can be checked, that this is not a green.
struct HubInboxZero: View {
    let inbox: RegistroInboxJSON.Payload?
    var body: some View {
        VStack(spacing: 4) {
            Text("Inbox zero").css(15, .bold).foregroundStyle(HubPalette.ink)
            Text(line).css(13, lines: nil).foregroundStyle(HubPalette.muted).multilineTextAlignment(.center)
        }
        .padding(20).frame(maxWidth: .infinity, minHeight: 420)
    }

    private var line: String {
        guard let inbox else { return "No machine sends an Inbox yet: an empty list is not a green." }
        guard inbox.cantCheck else { return "Agents are working within your rules. You will hear when something breaks or needs you." }
        let since = inbox.heartbeat.map { " since \(ItemWords(now: Date()).when($0))" } ?? ""
        return "But lampd has not answered\(since): an empty list is not a green."
    }
}

/// The mock's `kbd`.
struct MockKbd: View {
    let key: String
    let height: CGFloat
    /// Inside a button it is a block of its own line; among words, as tall as its glyphs.
    static let block: CGFloat = 17.7
    init(_ key: String, height: CGFloat = 15.5) {
        self.key = key
        self.height = height
    }
    var body: some View {
        Text(key).font(.system(size: 10.5)).foregroundStyle(HubPalette.muted)
            .padding(.horizontal, 4.5).frame(height: height)
            .background(RoundedRectangle(cornerRadius: 4).fill(HubPalette.line2))
            .overlay(RoundedRectangle(cornerRadius: 3).fill(HubPalette.soft).padding(EdgeInsets(top: 1, leading: 1, bottom: 2, trailing: 1)))
            .overlay(Text(key).font(.system(size: 10.5)).foregroundStyle(HubPalette.muted).padding(.bottom, 1))
    }
}

extension HubInboxText {
    static let redInk = Color(hub: 0xF7C2BB)

    static func tone(_ tone: String) -> Color {
        switch tone {
        case "bad": return redInk
        case "good": return HubPalette.greenInk
        case "due": return HubPalette.amberInk
        default: return HubPalette.faint
        }
    }

    /// The sentence at the top: red when nothing can be checked, green when
    /// nothing needs the person.
    static func sentence(_ inbox: RegistroInboxJSON.Payload, _ words: ItemWords) -> Text {
        var parts: [String] = []
        if inbox.needsYou > 0 { parts.append("\(inbox.needsYou) need\(inbox.needsYou == 1 ? "s" : "") you") }
        if inbox.broken > 0 { parts.append("\(inbox.broken) broken") }
        let rest = parts.joined(separator: " · ")
        if inbox.cantCheck {
            let since = inbox.heartbeat.map { "Can't check since \(words.when($0))" } ?? "Can't check"
            return Text(since).foregroundColor(redInk) + Text(rest.isEmpty ? "" : " · " + rest).foregroundColor(HubPalette.ink)
        }
        return rest.isEmpty ? Text("Nothing needs you").foregroundColor(HubPalette.greenInk) : Text(rest).foregroundColor(HubPalette.ink)
    }
}

/// The Inbox's keys, while it is on screen and nothing is being written.
struct HubInboxKeys: NSViewRepresentable {
    let press: (String) -> Bool

    func makeNSView(context: Context) -> KeyView { KeyView() }
    func updateNSView(_ view: KeyView, context: Context) { view.press = press }

    final class KeyView: NSView {
        var press: ((String) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.isKeyWindow,
                      event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                      !(window.firstResponder is NSText), let key = event.charactersIgnoringModifiers?.lowercased(),
                      self.press?(key) == true else { return event }
                return nil
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
