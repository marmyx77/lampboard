import AppKit
import LampBoardCore
import SwiftUI

/// The Inbox at the centre, as the approved mock draws it (inbox-mock v3): the
/// three views and their rows on the left, the chosen item's conversation beside.
struct HubInboxView: View {
    @ObservedObject var feed: HubInboxFeed
    /// The sessions LampBoard sees, for the line of the last check.
    let sessions: Int

    static let listWidth: CGFloat = 364

    var body: some View {
        GeometryReader { space in
            HStack(spacing: 0) {
                // Read one after the other, the list and then the item, never line by line across them.
                HubInboxList(feed: feed, sessions: sessions).frame(width: Self.width(space.size.width) - 1)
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
    private var words: ItemWords { ItemWords(now: Date()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            tabs
            if let inbox = feed.inbox {
                beat(inbox)
                lead(inbox)
                if feed.picking { picker }
                if feed.looking.view == .done { search }
                if let notice = feed.notice {
                    Text(notice).words(12).foregroundStyle(InboxInk.redInk).padding(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                        .accessibilityIdentifier("hub.inbox.notice")
                }
                ScrollViewReader { scroll in
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 0) { rows(inbox) }.padding(.bottom, 12)
                    }
                    .frame(maxHeight: .infinity)
                    // Moved with the keys, the row comes into view; clicked, the list stays still.
                    .onChange(of: feed.moved) { feed.rowId.map { scroll.scrollTo($0) } }
                }
            } else {
                Text("No machine sends an Inbox yet. It comes from lampd, the service on a Linux machine.")
                    .words(12.5).foregroundStyle(HubPalette.muted).padding(16)
                Spacer(minLength: 0)
            }
            foot
        }
    }

    // MARK: - Over the rows

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(feed.list.tabs, id: \.view) { tab in HubInboxTab(tab: tab, selected: feed.looking.view == tab.view) { feed.show(tab.view) } }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(HubPalette.line).frame(height: 1).offset(y: 1) }
        .padding(.bottom, 1)
    }

    /// Nothing can be checked: never a green, whatever the view.
    @ViewBuilder private func beat(_ inbox: RegistroInboxJSON.Payload) -> some View {
        if inbox.cantCheck {
            Text(words.beat(inbox, sessions: sessions)).words(12, .semibold).foregroundStyle(InboxInk.redInk)
                .padding(EdgeInsets(top: 10, leading: 16, bottom: 0, trailing: 16))
                .accessibilityIdentifier("hub.inbox.beat")
        }
    }

    private func lead(_ inbox: RegistroInboxJSON.Payload) -> some View {
        HStack(spacing: 8) {
            Text(feed.list.lead).ink(12).foregroundStyle(HubPalette.muted).truncationMode(.tail)
                .help(words.beat(inbox, sessions: sessions)).accessibilityIdentifier("hub.inbox.lead")
            Spacer(minLength: 8)
            HubInboxPick(title: feed.looking.project ?? "All projects") { feed.picking.toggle() }
        }
        .frame(height: 20.8)
        .padding(EdgeInsets(top: 10, leading: 16, bottom: 2, trailing: 16))
    }

    private var picker: some View {
        MockFlow(spacing: 5) {
            Button("All") { feed.showOnly(nil) }.buttonStyle(InboxButtonStyle.filter(on: feed.looking.project == nil))
                .accessibilityIdentifier("hub.inbox.project.all")
            ForEach(feed.list.projects, id: \.self) { project in
                Button(project) { feed.showOnly(project) }.buttonStyle(InboxButtonStyle.filter(on: feed.looking.project == project))
                    .accessibilityIdentifier("hub.inbox.project.\(project)")
            }
        }
        .padding(EdgeInsets(top: 6, leading: 16, bottom: 4, trailing: 16))
    }

    private var search: some View {
        VStack(alignment: .leading, spacing: 0) {
            HubInboxSearch(feed: feed)
            MockFlow(spacing: 5) {
                ForEach([("all", "All"), ("you", "Answered by you"), ("others", "Closed without you")], id: \.0) { who, title in
                    Button(title) { feed.searchBy(who) }.buttonStyle(InboxButtonStyle.filter(on: feed.looking.by == who))
                        .accessibilityIdentifier("hub.inbox.by.\(who)")
                }
            }
            .padding(EdgeInsets(top: 6, leading: 16, bottom: 4, trailing: 16))
        }
    }

    // MARK: - The rows

    @ViewBuilder private func rows(_ inbox: RegistroInboxJSON.Payload) -> some View {
        if let empty = feed.list.empty {
            Text(inbox.cantCheck ? "Nothing to show, and nothing can be checked: an empty list is not a green." : empty)
                .words(12.5).foregroundStyle(HubPalette.muted).padding(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
        }
        ForEach(feed.list.sections) { section in
            if section.folds {
                HubInboxFold(title: section.title, open: section.open) { feed.unfold() }
            } else {
                heading(section)
            }
            if section.open {
                ForEach(section.rows, id: \.id) { row in
                    HubInboxRowView(line: feed.list.line(row, fresh: feed.isFresh(row)), title: row.title, id: row.id,
                                    chosen: feed.chosen == row.id) { feed.choose(row.id) }
                        .equatable().id(section.id + "/" + row.id)
                }
            }
        }
        if feed.looking.view == .done, feed.done.hasMore {
            Color.clear.frame(height: 1).onAppear { feed.done.more() }.id("more-\(feed.done.rows.count)")
        }
        if feed.looking.view == .waiting, let quiet = words.quiet(inbox) {
            Text(quiet).words(11.5).foregroundStyle(InboxInk.faint).padding(EdgeInsets(top: 12, leading: 16, bottom: 4, trailing: 16))
                .accessibilityIdentifier("hub.inbox.quiet")
        }
    }

    private func heading(_ section: InboxList.Section) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(section.title.uppercased()).tracking(0.55).ink(11, .semibold).foregroundStyle(Self.tone(section.tone)).fixedSize()
            if !section.note.isEmpty { Text(section.note).ink(11, .medium).foregroundStyle(InboxInk.faint).truncationMode(.tail) }
            Spacer(minLength: 0)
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
                ForEach([("j", ""), ("k", "move"), ("1", "choose"), ("r", "write"), ("d", "done"), ("o", "open")], id: \.0) { key, word in
                    InboxKey(key)
                    if !word.isEmpty { Text(word).ink(11.5).fixedSize() }
                }
                Spacer(minLength: 0)
            }
            .frame(height: 17.7)
            .foregroundStyle(InboxInk.faint)
            .padding(EdgeInsets(top: 9, leading: 16, bottom: 9, trailing: 16))
            .clipped()
            .help("j k move · 1–9 choose · r write · d done · n next · o open · Esc")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Keys: j and k move, 1 to 9 choose, r writes, d done, n next, o opens, Escape leaves the field")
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

/// The project picker's word, with its chevron.
struct HubInboxPick: View {
    let title: String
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
        .accessibilityIdentifier("hub.inbox.project")
    }
}

/// Done's search.
struct HubInboxSearch: View {
    @ObservedObject var feed: HubInboxFeed
    var body: some View {
        HStack(spacing: 8) {
            InboxIconView(.search).foregroundStyle(InboxInk.faint)
            TextField("", text: Binding(get: { feed.looking.query }, set: { feed.search($0) }))
                .textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(HubPalette.ink)
                .frame(height: 31.5)
                // The prompt by hand: the system's own is dimmed twice.
                .overlay(alignment: .leading) {
                    if feed.looking.query.isEmpty {
                        Text("Search what was asked, said or done").font(.system(size: 12.5)).foregroundStyle(HubInboxEditor.placeholder)
                            .lineLimit(1).allowsHitTesting(false).padding(.top, 1).accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("Search what was asked, said or done")
                .accessibilityIdentifier("hub.inbox.search")
        }
        .padding(.horizontal, 10).padding(.vertical, 1)
        .background(RoundedRectangle(cornerRadius: 8).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(HubPalette.line, lineWidth: 1))
        .padding(EdgeInsets(top: 10, leading: 16, bottom: 2, trailing: 16))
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
        .accessibilityIdentifier("hub.inbox.fold").accessibilityValue(open ? "expanded" : "collapsed")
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
                InboxIconView(InboxIcon.of(line.icon)).foregroundStyle(iconColor).frame(width: 18, alignment: .leading).padding(.top, 2)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).words(13, line.gone ? .medium : .semibold).foregroundStyle(line.gone ? HubPalette.muted : HubPalette.ink)
                    VStack(alignment: .leading, spacing: 0) {
                        if let said = line.said { Text(said).words(12).foregroundStyle(HubPalette.inkSoft) }
                        Text(line.under).words(12).foregroundStyle(HubPalette.muted)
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

    private var iconColor: Color {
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
        guard let inbox = feed.inbox else { return "No machine sends an Inbox yet: an empty list is not a green." }
        guard inbox.cantCheck else { return done ? "You hear from here when something needs you." : "Its conversation opens here." }
        let since = inbox.heartbeat.map { " since \(ItemWords(now: Date()).when($0))" } ?? ""
        return "lampd has not answered\(since): an empty list is not a green."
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
