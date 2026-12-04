import AppKit
import LampBoardCore
import SwiftUI

/// The Inbox at the centre, as the approved mock draws it (inbox-mock v3): the
/// three views and their rows on the left, the chosen item's conversation beside.
struct HubInboxView: View {
    @ObservedObject var feed: HubInboxFeed
    /// The sessions LampBoard sees, for the line of the last check.
    let sessions: Int
    /// The machines in Settings › Other machines: what the empty Inbox says next (J1).
    var machines: [String] = []

    static let listWidth: CGFloat = 364

    var body: some View {
        GeometryReader { space in
            HStack(spacing: 0) {
                // Read one after the other, the list and then the item, never line by line across them.
                HubInboxList(feed: feed, sessions: sessions, machines: machines).frame(width: Self.width(space.size.width) - 1)
                    .accessibilityElement(children: .contain).accessibilityLabel("List").accessibilityIdentifier("hub.inbox.side")
                Rectangle().fill(HubPalette.line).frame(width: 1)
                Group {
                    if let item = feed.item {
                        HubInboxItemView(feed: feed, item: item).id(item.row.id)
                    } else {
                        HubInboxZero(feed: feed)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .accessibilityElement(children: .contain).accessibilityLabel("Item").accessibilityIdentifier("hub.inbox.chosen")
            }
        }
        .background(HubPalette.window)
        .background(HubInboxKeys { feed.key($0) })
        .onAppear { feed.settle() }
        .accessibilityElement(children: .contain).accessibilityIdentifier("hub.inbox.page")
    }

    /// The mock's width; narrower only where the item would have less than it needs.
    static func width(_ all: CGFloat) -> CGFloat { min(listWidth, max(240, all - 300)) }
}

/// The mock's `.ilist`: the views, the lead, the sections, the foot.
struct HubInboxList: View {
    @ObservedObject var feed: HubInboxFeed
    let sessions: Int
    var machines: [String] = []
    private var words: ItemWords { ItemWords(now: Date()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            tabs
            if let inbox = feed.inbox {
                beat(inbox)
                lead(inbox)
                if feed.picking { HubListLook(feed: feed) }
                HubListChips(feed: feed)
                if feed.looking.view == .done { HubArchivePlaces(feed: feed) }
                if let notice = feed.notice {
                    Text(notice).words(12).foregroundStyle(InboxInk.redInk).padding(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                        .accessibilityIdentifier("hub.inbox.notice")
                }
                ScrollViewReader { scroll in
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            HubListState(feed: feed, inbox: inbox)
                            HubListBulk(feed: feed)
                            HubListReceipts(feed: feed)
                            rows(inbox)
                        }
                        .padding(.bottom, 12)
                    }
                    .frame(maxHeight: .infinity)
                    // Moved with the keys, the row comes into view; clicked, the list stays still.
                    .onChange(of: feed.moved) { feed.rowId.map { scroll.scrollTo($0) } }
                    // Under the pointer nothing moves: what arrives waits under «N new» (item 54). A tests'
                    // instance is told where the pointer is: a mouse resting on the test Mac must not hold its lists.
                    .onHover { on in if !AppConfig.isUsingHomeOverride { feed.pointer(onList: on) } }
                    .overlay(alignment: .top) { arrived }
                }
            } else if feed.isReading {
                HubListSkeleton()
                Spacer(minLength: 0)
            } else {
                HubInboxNoMachine(empty: NodeSetup.empty(machines: machines))
                Spacer(minLength: 0)
            }
            foot
        }
    }

    // MARK: - Over the rows

    /// «2 new»: what came while the pointer was on the list, over the rows, moving none of them.
    @ViewBuilder private var arrived: some View {
        let count = feed.list.arrived.count
        if count > 0 {
            Button { feed.letIn() } label: {
                Text("\(count) new").words(12, .semibold).foregroundStyle(HubPalette.window)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(HubPalette.accent))
            }
            .buttonStyle(.plain).padding(.top, 6)
            .tooltip("Came while the pointer was on the list: it takes its place when the pointer leaves, or now")
            .accessibilityLabel("\(count) new in the list, show them").accessibilityIdentifier("hub.inbox.arrived")
        }
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(feed.list.tabs, id: \.view) { tab in HubInboxTab(tab: tab, selected: feed.looking.view == tab.view) { feed.show(tab.view) } }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(HubPalette.line).frame(height: 1).offset(y: 1) }
        .padding(.bottom, 1)
    }

    /// Nothing can be checked: never a green, whatever the view. A link connecting says so, quietly (item 45).
    @ViewBuilder private func beat(_ inbox: RegistroInboxJSON.Payload) -> some View {
        if inbox.cantCheck {
            Text(words.beat(inbox, sessions: sessions)).words(12, .semibold).foregroundStyle(InboxInk.redInk)
                .padding(EdgeInsets(top: 10, leading: 16, bottom: 0, trailing: 16))
                .accessibilityIdentifier("hub.inbox.beat")
        } else if feed.connecting {
            Text(HubInboxText.connecting).words(12).foregroundStyle(HubPalette.muted)
                .padding(EdgeInsets(top: 10, leading: 16, bottom: 0, trailing: 16))
                .accessibilityIdentifier("hub.inbox.beat")
        }
    }

    private func lead(_ inbox: RegistroInboxJSON.Payload) -> some View {
        HStack(spacing: 8) {
            Text(feed.list.lead).ink(12).foregroundStyle(HubPalette.muted).truncationMode(.tail)
                .help(words.beat(inbox, sessions: sessions)).accessibilityIdentifier("hub.inbox.lead")
            Spacer(minLength: 8)
            HubInboxPick(title: "View" + (count > 0 ? " · \(count)" : ""), open: feed.picking) { feed.picking.toggle() }
        }
        .frame(height: 20.8)
        .padding(EdgeInsets(top: 10, leading: 16, bottom: 2, trailing: 16))
    }

    private var count: Int { feed.looking.desk.count(feed.looking.view) }

    // MARK: - The rows

    @ViewBuilder private func rows(_ inbox: RegistroInboxJSON.Payload) -> some View {
        if let empty = feed.list.empty {
            HStack(spacing: 4) {
                Text(inbox.cantCheck && !feed.list.isFiltered ? "Nothing to show, and no machine could be asked: something may be missing." : empty)
                    .words(12.5).foregroundStyle(HubPalette.muted)
                if feed.list.isFiltered {
                    Button("Show everything") { feed.clearFilters() }.buttonStyle(InboxLinkStyle(size: 12)).accessibilityIdentifier("hub.inbox.empty.everything")
                }
            }
            .padding(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
        }
        ForEach(feed.list.sections) { section in
            if section.isStale, feed.list.hasMore { more }
            if section.folds {
                HubInboxFold(title: section.title, open: section.open) { section.isStale ? feed.unfoldStale() : feed.unfold() }
                    .accessibilityIdentifier(section.isStale ? "hub.inbox.fold.stale" : "hub.inbox.fold")
            } else {
                heading(section)
            }
            if section.open {
                ForEach(section.rows, id: \.id) { row in
                    if let tomb = feed.hides.tomb(row.id) {
                        // Its own identity: under the row's, the lazy stack kept drawing the row (A-U19).
                        HubListTomb(text: tomb, id: row.id) { feed.undoHide(row.id) }.id(section.id + "/" + row.id + "/tomb")
                    } else {
                        HubInboxRowView(line: feed.list.line(row, fresh: feed.isFresh(row)), title: row.title, id: row.id,
                                        chosen: feed.chosen == row.id) { feed.press(row.id) }
                            .equatable().id(section.id + "/" + row.id)
                    }
                }
                if section.isStale { HubListStale(feed: feed) }
            }
        }
        if feed.list.hasMore, !feed.list.sections.contains(where: \.isStale) { more }
        if feed.looking.view == .done, feed.done.hasMore {
            Button("Show older") { feed.done.more() }.buttonStyle(InboxButtonStyle.small()).padding(.horizontal, 16).padding(.vertical, 8)
                .accessibilityIdentifier("hub.inbox.older")
        }
        if feed.looking.view == .waiting, let quiet = words.quiet(inbox) {
            Text(quiet).words(11.5).foregroundStyle(InboxInk.faint).padding(EdgeInsets(top: 12, leading: 16, bottom: 4, trailing: 16))
                .accessibilityIdentifier("hub.inbox.quiet")
        }
    }

    private var more: some View {
        Button("Show 50 more") { feed.showMore() }.buttonStyle(InboxButtonStyle.small()).padding(.horizontal, 16).padding(.vertical, 8)
            .accessibilityIdentifier("hub.inbox.showMore")
    }

    private func heading(_ section: InboxList.Section) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            HubListHeading(section: section) { feed.fold(section.id) }
            if section.id == "told", clearable(section).count > 0 {
                Button("Clear all") { clearable(section).forEach { feed.act($0.id, .clear) } }.buttonStyle(InboxLinkStyle(size: 11))
                    .accessibilityIdentifier("hub.inbox.clearAll")
            }
        }
        .padding(EdgeInsets(top: 12, leading: 16, bottom: 4, trailing: 16))
    }

    private func clearable(_ section: InboxList.Section) -> [RegistroInboxJSON.RowPayload] {
        section.rows.filter { $0.facts?.verbs.contains(RegistroAction.Verb.clear.rawValue) ?? ($0.section == "fyi") }
    }

    static func tone(_ tone: InboxList.Section.Tone) -> Color {
        switch tone {
        case .plain: return HubPalette.muted
        case .decide: return InboxInk.accentInk
        case .do: return HubPalette.amberInk
        case .bad: return InboxInk.redInk
        }
    }

    private var foot: some View {
        VStack(spacing: 0) {
            Rectangle().fill(HubPalette.line).frame(height: 1)
            HStack(spacing: 6) {
                ForEach([("j", ""), ("k", "move"), ("←", "fold"), ("a", "archive"), ("u", "unread"), ("1", "choose")], id: \.0) { key, word in
                    InboxKey(key)
                    if !word.isEmpty { Text(word).ink(11.5).fixedSize() }
                }
                Spacer(minLength: 0)
            }
            .frame(height: 17.7)
            .foregroundStyle(InboxInk.faint)
            .padding(EdgeInsets(top: 9, leading: 16, bottom: 9, trailing: 16))
            .clipped()
            .help("j k ↓ ↑ move · ← → fold · a y e archive · u unread · 1–9 choose · r write · d done · h not now · n next · o open · Esc")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Keys: j and k or the arrows move, left and right fold a group, a archives, u marks unread, 1 to 9 choose, r writes, d done, h not now, n next, o opens, Escape leaves the field")
            .accessibilityIdentifier("hub.inbox.keys")
        }
    }
}

/// One of the three views.
struct HubInboxTab: View {
    let tab: InboxList.Tab
    let selected: Bool
    let press: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: press) {
            HStack(spacing: 7) {
                Text(tab.title).ink(13, selected ? .semibold : .medium)
                if tab.count > 0 { number }
            }
            .frame(maxWidth: .infinity).frame(height: InboxLine.box(13))
            .padding(EdgeInsets(top: 12, leading: 6, bottom: 10, trailing: 6))
            .foregroundStyle(selected || hovering ? HubPalette.ink : HubPalette.muted)
            .padding(.bottom, 2)
            .overlay(alignment: .bottom) { if selected { Rectangle().fill(HubPalette.accent).frame(height: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier("hub.inbox.tab.\(tab.view.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel("\(tab.title)\(tab.count > 0 ? ", \(tab.count)" : "")\(tab.tone == .bad ? " did not arrive" : "")")
    }

    @ViewBuilder private var number: some View {
        switch tab.tone {
        case .plain: Text("\(tab.count)").monospacedDigit().ink(11, .semibold).foregroundStyle(selected ? HubPalette.inkSoft : HubPalette.muted)
        case .hot, .bad:
            Text("\(tab.count)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                .foregroundStyle(tab.tone == .hot ? InboxInk.onHot : InboxInk.onBad)
                .padding(.horizontal, 6).frame(minWidth: 18).frame(height: 17)
                .background(Capsule().fill(tab.tone == .hot ? HubPalette.amber : HubPalette.red))
        }
    }
}

/// The View panel's word, with its chevron.
struct HubInboxPick: View {
    let title: String
    let open: Bool
    let press: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: press) {
            HStack(spacing: 4) {
                Text(title).ink(12)
                InboxIconView(.chevron, size: 10).rotationEffect(.degrees(90))
            }
            .foregroundStyle(hovering ? HubPalette.ink : HubPalette.muted).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.fixedSize()
        .accessibilityIdentifier("hub.inbox.view").accessibilityValue(open ? "expanded" : "collapsed")
    }
}

/// The mock's `.fold`: the last section's foot, opened by a click.
struct HubInboxFold: View {
    let title: String
    let open: Bool
    let toggle: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: toggle) {
            Text((open ? "▾ " : "▸ ") + title).ink(12).foregroundStyle(hovering ? HubPalette.ink : InboxInk.faint)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 11.25, leading: 16, bottom: 6.75, trailing: 16)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityValue(open ? "expanded" : "collapsed")
    }
}

/// The mock's `.irow`.
struct HubInboxRowView: View, Equatable {
    let line: InboxList.Line
    let title: String
    let id: String
    let chosen: Bool
    let press: () -> Void
    @State private var hovering = false

    nonisolated static func == (a: Self, b: Self) -> Bool { a.line == b.line && a.title == b.title && a.id == b.id && a.chosen == b.chosen }

    var body: some View {
        Button(action: press) {
            HStack(alignment: .top, spacing: 10) {
                icon.foregroundStyle(iconColor).frame(width: 18, alignment: .leading).padding(.top, 2)
                VStack(alignment: .leading, spacing: 1) {
                    HubListTitle(title: title, gone: line.gone, new: line.new)
                    VStack(alignment: .leading, spacing: 0) {
                        if let said = line.said { Text(said).words(12).foregroundStyle(HubPalette.inkSoft) }
                        if let excerpt = line.excerpt {
                            Text(excerpt).words(12).foregroundStyle(HubPalette.inkSoft).lineLimit(2).accessibilityIdentifier("hub.inbox.row.excerpt")
                        }
                        under
                        if let due = line.due { Text(due).words(12).foregroundStyle(HubPalette.amberInk) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(line.right).ink(11.5).monospacedDigit().foregroundStyle(InboxInk.tone(line.tone)).padding(.top, 1).fixedSize()
            }
            .padding(EdgeInsets(top: 9, leading: 14, bottom: 9, trailing: 16))
            .background(chosen ? HubPalette.soft : hovering ? InboxInk.rowHover : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier("hub.inbox.row.\(id)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    @ViewBuilder private var icon: some View {
        if line.grey { ListIconView(data: ListIcon.box) } else { InboxIconView(InboxIcon.of(line.icon)) }
    }

    private var under: some View {
        (line.strong.map { strong in
            // «project · why», with the tail after it.
            let parts = line.under.components(separatedBy: " · ")
            let head = Text((parts.first ?? "") + " · "), tail = Text(parts.dropFirst().map { " · " + $0 }.joined())
            return head + Text(strong).foregroundColor(line.alarm ? InboxInk.redInk : HubPalette.inkSoft) + tail
        } ?? Text(line.under)).words(12).foregroundStyle(HubPalette.muted)
    }

    private var iconColor: Color {
        if line.grey { return HubPalette.muted }
        switch line.icon {
        case .decide: return HubPalette.accent
        case .do: return HubPalette.amber
        case .know: return HubPalette.red
        case .check: return HubPalette.green
        case .wait, .moon: return HubPalette.muted
        }
    }
}

/// The mock's `.zero`: nothing chosen, nothing to choose — and, when nothing can
/// be checked, that this is not a green.
struct HubInboxZero: View {
    @ObservedObject var feed: HubInboxFeed
    var body: some View {
        let done = feed.looking.view == .todo && feed.list.todoCount == 0
        VStack(spacing: 4) {
            Text(title(done)).ink(16, .bold).foregroundStyle(HubPalette.ink)
            Text(line(done)).words(13).foregroundStyle(HubPalette.muted).multilineTextAlignment(.center)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func title(_ done: Bool) -> String {
        guard let inbox = feed.inbox else { return "No Inbox yet" }
        return inbox.cantCheck && done ? "Can't check" : done ? "All done" : "Choose one"
    }

    private func line(_ done: Bool) -> String {
        guard let inbox = feed.inbox else { return "What fills it, and the next step, are in the list beside this." }
        guard inbox.cantCheck else { return done ? "You hear from here when something needs you." : "Its conversation opens here." }
        let since = inbox.heartbeat.map { " since \(ItemWords(now: Date()).when($0))" } ?? ""
        return "lampd has not answered\(since), so something may be missing here."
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
                guard let self, let window = self.window, event.window === window, window.isKeyWindow else { return event }
                // A picture pasted with no field open is the item's; words have no field to go in.
                if event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command, event.charactersIgnoringModifiers == "v",
                   !(window.firstResponder is NSText) {
                    return self.press?("paste") == true ? nil : event
                }
                guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                      !(window.firstResponder is NSText), let key = event.charactersIgnoringModifiers?.lowercased(),
                      self.press?(key) == true else { return event }
                return nil
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

/// The Inbox before any machine sends one (J1): what fills it, and the next step, a
/// machine to link or lampd to install, with the guide's own lines to copy.
struct HubInboxNoMachine: View {
    let empty: NodeSetup.Empty
    @State private var showing = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(empty.title).words(13, .semibold).foregroundStyle(HubPalette.ink)
            Text(empty.text).words(12.5).foregroundStyle(HubPalette.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(empty.button) {
                    switch empty.next {
                    case .linkMachine: (NSApp.delegate as? AppDelegate)?.settingsWindow.show(section: SettingsCatalog.otherMachines)
                    case .installLampd: showing.toggle()
                    }
                }
                .buttonStyle(HubButtonStyle()).accessibilityIdentifier("hub.inbox.empty.next")
                if empty.next == .linkMachine {
                    Button(showing ? "Hide the install lines" : "How to install lampd") { showing.toggle() }
                        .buttonStyle(InboxLinkStyle(size: 12)).accessibilityIdentifier("hub.inbox.empty.install")
                }
            }
            if showing {
                VStack(alignment: .leading, spacing: 6) {
                    Text("On the Linux machine, in a terminal:").words(12).foregroundStyle(HubPalette.muted)
                    Text(NodeSetup.install).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(HubPalette.ink)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(HubPalette.window))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(HubPalette.line2, lineWidth: 1))
                    HStack(spacing: 8) {
                        Button(copied ? "Copied" : "Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(NodeSetup.install, forType: .string)
                            copied = true
                        }
                        .buttonStyle(HubButtonStyle()).accessibilityIdentifier("hub.inbox.empty.copy")
                        Text("Then Settings › Other machines, and Connect…. The guide: \(NodeSetup.guide).").words(11.5).foregroundStyle(HubPalette.faint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityIdentifier("hub.inbox.empty.lines")
            }
        }
        .padding(16)
        .accessibilityElement(children: .contain).accessibilityIdentifier("hub.inbox.empty")
    }
}
