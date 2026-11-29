import LampBoardCore
import SwiftUI

/// The Inbox on the phone (D203), as the approved mock draws it: To do, Waiting and
/// Done, every machine's as one, and an item as a conversation. One at a time on an
/// iPhone; the list and the item side by side in a wide window.
struct InboxView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Bindable var router: SceneRouter
    /// A conversation of an item, opened on the Sessions tab.
    var open: (Destination) -> Void = { _ in }

    private var desk: InboxDesk { store.inboxDesk }
    private var wide: Bool { sizeClass == .regular }

    /// The mock's own list, beside the item.
    static let listWidth: CGFloat = 364

    var body: some View {
        Group {
            if wide {
                HStack(spacing: 0) {
                    InboxListView(router: router, wide: true).frame(width: Self.listWidth)
                    Rectangle().fill(InboxInk.line).frame(width: 1).ignoresSafeArea(edges: .bottom)
                    if let id = router.inbox.chosen {
                        InboxItemView(id: id, router: router, wide: true, open: open).id(id)
                    } else {
                        nothing
                    }
                }
            } else {
                NavigationStack(path: path) {
                    InboxListView(router: router, wide: false)
                        .navigationDestination(for: String.self) { id in
                            // The whole screen is the item's: its field keeps the foot, as in the mock.
                            InboxItemView(id: id, router: router, wide: false, open: open).toolbar(.hidden, for: .tabBar)
                        }
                }
            }
        }
        .background(InboxInk.window.ignoresSafeArea())
        // Opened by a link, too, the whole screen is the item's.
        .toolbar(!wide && router.inbox.chosen != nil ? .hidden : .automatic, for: .tabBar)
        // What waits now, and where what was said is, while the Inbox is in front.
        .task {
            while !Task.isCancelled {
                // The scenes' own word: this app has UIKit's life cycle, and SwiftUI's phase does not move in it.
                if store.isAppActive {
                    await store.loadInbox(fresh: true)
                    settle()
                }
                // A press in the meantime makes the next read sooner.
                let read = Date()
                repeat {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                } while !Task.isCancelled && Date().timeIntervalSince(read) < desk.pace
            }
        }
        .onChange(of: desk.loadedOnce) { _, _ in settle() }
        .onChange(of: wide) { _, _ in settle() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inbox.screen")
    }

    private var path: Binding<[String]> {
        Binding(get: { router.inbox.chosen.map { [$0] } ?? [] }, set: { router.inbox.chosen = $0.last })
    }

    /// In a wide window something is always beside the list.
    private func settle() {
        guard wide, router.inbox.chosen == nil, desk.loadedOnce else { return }
        router.inbox.chosen = desk.list(router.inbox).listed.first?.id
    }

    private var nothing: some View {
        let done = router.inbox.view == .todo && desk.list(.init()).todoCount == 0
        return VStack(spacing: 4) {
            Text(done ? "All done" : "Choose one").ink(16, .semibold).foregroundStyle(InboxInk.ink)
            Text(done ? "You hear from here when something needs you." : "Its conversation opens here.").ink(13).foregroundStyle(InboxInk.muted)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine).accessibilityIdentifier("inbox.zero")
    }
}

/// The list: its three views, what each says, its sections and rows.
struct InboxListView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.uiTesting) private var uiTesting
    @Bindable var router: SceneRouter
    let wide: Bool
    @State private var picking = false
    @ScaledMetric(relativeTo: .body) private var unit: CGFloat = 1

    private var desk: InboxDesk { store.inboxDesk }

    var body: some View {
        let list = desk.list(router.inbox)
        VStack(alignment: .leading, spacing: 0) {
            Text("Inbox").tracking(-0.52).inkLine(26, .bold).foregroundStyle(InboxInk.ink).offset(y: 0.5)
                .padding(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
                .accessibilityAddTraits(.isHeader)
            InboxTabs(list: list, router: router) { show($0) }
            lead(list)
            if picking { projects(list) }
            if router.inbox.view == .done { search }
            rows(list)
        }
        .background(InboxInk.window)
        .toolbar(.hidden, for: .navigationBar)
        .navigationTitle("Inbox")
    }

    private func show(_ view: ItemPlace.View) {
        router.inbox.view = view
        router.inbox.sticky = nil
        if view == .done { desk.pages.ask(router.inbox, desk.machines) }
        guard wide else { return }
        let listed = desk.list(router.inbox).listed
        if !listed.contains(where: { $0.id == router.inbox.chosen }) { router.inbox.chosen = listed.first?.id }
    }

    // MARK: - Over the rows

    @ViewBuilder private func lead(_ list: InboxList) -> some View {
        ForEach(warnings, id: \.self) { text in
            Text(text).ink(12).foregroundStyle(InboxInk.redInk).padding(.horizontal, 16).padding(.top, 10).accessibilityIdentifier("inbox.cantCheck")
        }
        if let notice = desk.notice {
            Button { desk.clearNotice() } label: { Text(notice).ink(12).foregroundStyle(InboxInk.redInk).frame(maxWidth: .infinity, alignment: .leading) }
                .buttonStyle(.plain).padding(.horizontal, 16).padding(.top, 10)
                .accessibilityIdentifier("inbox.notice").accessibilityHint("Dismisses it")
        }
        if desk.payload != nil {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { words(list); Spacer(minLength: 8); picker }
                VStack(alignment: .leading, spacing: 4) { words(list); picker }
            }
            .padding(EdgeInsets(top: 10, leading: 16, bottom: 2, trailing: 16))
        }
    }

    private func words(_ list: InboxList) -> some View {
        Text(list.lead).ink(12).foregroundStyle(InboxInk.muted).accessibilityIdentifier("inbox.lead")
            .accessibilityHint(desk.payload.map { ItemWords(now: store.inboxClock()).beat($0, sessions: store.allSessions.count) } ?? "")
    }

    private var picker: some View {
        Button { picking.toggle() } label: {
            HStack(spacing: 4) {
                Text(router.inbox.project ?? "All projects").inkLine(12)
                InboxIconView(.chevron, size: 10).rotationEffect(.degrees(90))
            }
            .foregroundStyle(InboxInk.muted).padding(.vertical, 2).contentShape(Rectangle().inset(by: -12))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("inbox.project").accessibilityValue(picking ? "expanded" : "collapsed")
    }

    private func projects(_ list: InboxList) -> some View {
        InboxFlow(spacing: 5, lineSpacing: 5) {
            Button("All") { only(nil) }.buttonStyle(InboxButtonStyle.filter(on: router.inbox.project == nil))
            ForEach(list.projects, id: \.self) { project in
                Button(project) { only(project) }.buttonStyle(InboxButtonStyle.filter(on: router.inbox.project == project))
                    .accessibilityIdentifier("inbox.project.\(project)")
                    .accessibilityAddTraits(router.inbox.project == project ? .isSelected : [])
            }
        }
        .padding(EdgeInsets(top: 6, leading: 16, bottom: 4, trailing: 16))
    }

    private func only(_ project: String?) {
        router.inbox.project = project
        picking = false
        if router.inbox.view == .done { desk.pages.ask(router.inbox, desk.machines) }
    }

    /// What cannot be trusted now, always said over the list.
    private var warnings: [String] {
        var out: [String] = []
        let names = desk.silent.sorted().compactMap { store.source(id: $0)?.displayName }
        if !names.isEmpty { out.append("\(names.joined(separator: ", ")) \(names.count == 1 ? "does" : "do") not answer: what you see may be old.") }
        if let inbox = desk.payload, inbox.cantCheck, names.isEmpty {
            out.append(inbox.heartbeat.map { "Can't check since \(ItemWords(now: store.inboxClock()).when($0))" } ?? "Can't check: no machine has looked yet")
        }
        return out
    }

    @ViewBuilder private var search: some View {
        HStack(spacing: 8) {
            InboxIconView(.search).foregroundStyle(InboxInk.faint)
            TextField("", text: Binding(get: { router.inbox.query }, set: { query in
                guard query != router.inbox.query else { return }
                router.inbox.query = query
                desk.pages.ask(router.inbox, desk.machines, soon: true)
            }), prompt: Text("Search what was asked, said or done").foregroundStyle(InboxInk.faint))
                .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                .ink(12.5).foregroundStyle(InboxInk.ink)
                .accessibilityIdentifier("inbox.search")
            if !router.inbox.query.isEmpty {
                Button { router.inbox.query = ""; desk.pages.ask(router.inbox, desk.machines) } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 10).frame(height: 33.5 * unit)
        .inboxBox(InboxInk.panel, InboxInk.line, radius: 8)
        .padding(EdgeInsets(top: 10, leading: 16, bottom: 2, trailing: 16))
        InboxFlow(spacing: 5, lineSpacing: 5) {
            ForEach([("all", "All"), ("you", "Answered by you"), ("others", "Closed without you")], id: \.0) { who, label in
                Button(label) {
                    router.inbox.by = who
                    desk.pages.ask(router.inbox, desk.machines)
                }
                .buttonStyle(InboxButtonStyle.filter(on: router.inbox.by == who)).accessibilityIdentifier("inbox.by.\(who)")
                .accessibilityAddTraits(router.inbox.by == who ? .isSelected : [])
            }
        }
        .padding(EdgeInsets(top: 6, leading: 16, bottom: 4, trailing: 16))
    }

    // MARK: - The rows

    private func rows(_ list: InboxList) -> some View {
        List {
            Group {
                if desk.payload != nil {
                    ForEach(list.sections) { section in
                        if section.folds { fold(section) } else { InboxSectionHead(section: section) }
                        if section.open { ForEach(section.rows, id: \.id) { row($0, list) } }
                    }
                    if let empty = list.empty, router.inbox.view != .done || !desk.pages.reading {
                        Text(empty).ink(12.5).foregroundStyle(InboxInk.muted).padding(.horizontal, 16).padding(.vertical, 10)
                            .accessibilityIdentifier("inbox.empty")
                    }
                    foot
                } else if !desk.loadedOnce {
                    ProgressView().frame(maxWidth: .infinity).padding(24)
                } else {
                    Text("No machine sends an Inbox yet. It comes from lampd, the service on a Linux machine.")
                        .ink(13).foregroundStyle(InboxInk.muted).padding(16).accessibilityIdentifier("inbox.none")
                }
            }
            .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await store.loadInbox(fresh: true) }
        .animation(reduceMotion || uiTesting ? nil : .easeInOut(duration: 0.25), value: list.sections.flatMap { $0.rows.map(\.id) })
        .accessibilityIdentifier("inbox.list")
    }

    @ViewBuilder private func row(_ row: RegistroInboxJSON.RowPayload, _ list: InboxList) -> some View {
        Button { router.choose(row, in: desk) } label: {
            InboxRowView(line: list.line(row, fresh: desk.isFresh(row)), title: row.title, chosen: wide && router.inbox.chosen == row.id)
        }
        .buttonStyle(InboxRowButton())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(InboxRowView.spoken(list.line(row, fresh: desk.isFresh(row)), title: row.title))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("inbox.row.\(row.id)")
        .contextMenu { menu(row) }
        .swipeActions(edge: .trailing) {
            if list.view(row) == .todo, desk.takes(row.id), desk.drafts.local[row.id] == nil {
                Button("Tomorrow 9:00") {
                    let morning = ItemPage.snoozes(now: store.inboxClock()).first { $0.title.hasPrefix("Tomorrow") }?.until
                    Task { await desk.act(row, .snooze, until: morning) }
                }
                .tint(Theme.action)
            }
        }
    }

    /// A long press: the item's answers, without opening it; each waits its six seconds.
    @ViewBuilder private func menu(_ row: RegistroInboxJSON.RowPayload) -> some View {
        let item = desk.item(row)
        if let local = desk.drafts.local[row.id], local.stage == .held {
            Button("Undo") { desk.cancel(row.id) }
            Button("Send now") { desk.leave(row.id) }
        } else if desk.takes(row.id) {
            ForEach(item.options) { option in
                Button(option.button.title + (option.proposed ? " (agent's proposal)" : option.onlyYou ? " (Face ID)" : "")) { desk.press(option.button, on: row) }
            }
            ForEach(item.boxes.flatMap(\.buttons).filter { [.accept, .reopen, .undo, .wake, .clear].contains($0.act) }, id: \.drawn) { button in
                Button(button.title) { desk.press(button, on: row) }
            }
        }
        Button("Open") { router.choose(row, in: desk) }
    }

    private func fold(_ section: InboxList.Section) -> some View {
        Button {
            router.inbox.foldOpen.toggle()
            if router.inbox.foldOpen, let first = section.rows.first {
                if wide { router.choose(first, in: desk) }
                if desk.list(router.inbox).uncarried > 0 { desk.pages.askWaiting(desk.machines) }
            }
        } label: {
            HStack(spacing: 4) {
                InboxDisclosure(open: section.open)
                Text(section.title).ink(12)
            }
            .foregroundStyle(InboxInk.faint)
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 6, trailing: 16))
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("inbox.fold").accessibilityValue(section.open ? "expanded" : "collapsed")
    }

    @ViewBuilder private var foot: some View {
        if router.inbox.view == .waiting, let quiet = desk.payload.flatMap({ ItemWords(now: store.inboxClock()).quiet($0) }) {
            Text(quiet).ink(11.5).foregroundStyle(InboxInk.faint).padding(.horizontal, 16).padding(.top, 14).accessibilityIdentifier("inbox.quiet")
        }
        if router.inbox.view == .done {
            if desk.pages.hasMore {
                Button(desk.pages.reading ? "Reading…" : "Show more") { desk.pages.more() }
                    .buttonStyle(InboxButtonStyle(kind: .ghost)).padding(.horizontal, 8).disabled(desk.pages.reading)
                    .onAppear { desk.pages.more() }
                    .accessibilityIdentifier("inbox.more")
            }
            if !desk.pages.silent.isEmpty {
                Text("\(desk.pages.silent.joined(separator: ", ")) did not answer for the older ones.").ink(11.5).foregroundStyle(InboxInk.redInk)
                    .padding(.horizontal, 16).padding(.top, 10).accessibilityIdentifier("inbox.done.silent")
            }
        }
        Color.clear.frame(height: 30)
    }
}

/// The mock's `.views`: the three, each with its number.
private struct InboxTabs: View {
    let list: InboxList
    let router: SceneRouter
    let show: (ItemPlace.View) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 0) {
            ForEach(list.tabs, id: \.view) { tab in
                let selected = router.inbox.view == tab.view
                Button { show(tab.view) } label: {
                    // The largest letters have the number under the word: three of them fit no line.
                    let beside = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 7))
                    beside {
                        Text(tab.title).inkLine(13, selected ? .semibold : .medium).minimumScaleFactor(0.7)
                        if tab.count > 0 { number(tab, selected) }
                    }
                    .foregroundStyle(selected ? InboxInk.ink : InboxInk.muted)
                    .padding(EdgeInsets(top: 12, leading: 6, bottom: 12, trailing: 6))
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .bottom) { Rectangle().fill(selected ? InboxInk.accent : .clear).frame(height: 2) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(tab.title + (tab.count > 0 ? ", \(tab.count)" + (tab.tone == .bad ? " did not arrive" : "") : ""))
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("inbox.tab.\(tab.view.rawValue)")
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(InboxInk.line).frame(height: 1).offset(y: 1) }
        .padding(.bottom, 1)
    }

    @ViewBuilder private func number(_ tab: InboxList.Tab, _ selected: Bool) -> some View {
        switch tab.tone {
        case .plain:
            Text("\(tab.count)").monospacedDigit().inkLine(11, .semibold).foregroundStyle(selected ? InboxInk.ink2 : InboxInk.muted)
        case .hot, .bad:
            Text("\(tab.count)").monospacedDigit().inkLine(11, .semibold, line: 17 / 11)
                .foregroundStyle(tab.tone == .hot ? InboxInk.onHot : InboxInk.onBad)
                .padding(.horizontal, 6).frame(minWidth: 18)
                .background(Capsule().fill(tab.tone == .hot ? InboxInk.amber : InboxInk.red))
        }
    }
}

private struct InboxSectionHead: View {
    let section: InboxList.Section
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(section.title.uppercased()).tracking(0.55).ink(11, .semibold).foregroundStyle(ink)
            if !section.note.isEmpty { Text(section.note).ink(11, .medium).foregroundStyle(InboxInk.faint) }
        }
        .padding(EdgeInsets(top: 12, leading: 16, bottom: 3.9, trailing: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("inbox.section.\(section.id)")
    }

    private var ink: Color {
        switch section.tone {
        case .plain: return InboxInk.muted
        case .decide: return InboxInk.accentInk
        case .do: return InboxInk.amberInk
        case .bad: return InboxInk.redInk
        }
    }
}

/// The mock's `.irow`, as its phone has it.
struct InboxRowView: View {
    let line: InboxList.Line
    let title: String
    let chosen: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var unit: CGFloat = 1

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            InboxIconView(InboxIcon.of(line.icon)).foregroundStyle(icon).padding(.top, 2).frame(width: 18 * unit, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).ink(14.5, line.gone ? .medium : .semibold).foregroundStyle(line.gone ? InboxInk.muted : InboxInk.ink)
                VStack(alignment: .leading, spacing: 0) {
                    if let said = line.said, !said.isEmpty { Text(said).ink(12).foregroundStyle(InboxInk.ink2) }
                    Text(line.under).ink(12).foregroundStyle(InboxInk.muted)
                }
                .padding(.top, 1)
                // At the accessibility sizes the time goes under: beside them, the words would have no room.
                if typeSize.isAccessibilitySize { right }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !typeSize.isAccessibilitySize { right.padding(.top, 1) }
        }
        // A row of a list is a whole number of pixels: a tenth less, and it is the mock's sixty points.
        .padding(EdgeInsets(top: 11, leading: 14, bottom: 10.9, trailing: 16))
        .background(chosen ? InboxInk.soft : Color.clear)
        .contentShape(Rectangle())
    }

    private var right: some View {
        Text(line.right).monospacedDigit().ink(11.5).foregroundStyle(InboxInk.tone(line.tone)).lineLimit(1)
    }

    private var icon: Color {
        switch line.icon {
        case .decide: return InboxInk.accent
        case .do: return InboxInk.amber
        case .know: return InboxInk.red
        case .check: return InboxInk.green
        case .wait, .moon: return InboxInk.muted
        }
    }

    /// What VoiceOver says of a row.
    static func spoken(_ line: InboxList.Line, title: String) -> String {
        let kind: String
        switch line.icon {
        case .decide: kind = "Decide"
        case .do: kind = "Do"
        case .know: kind = line.right == "not delivered" ? "Did not arrive" : "Problem"
        case .wait: kind = "Waiting"
        case .moon: kind = "Later"
        case .check: kind = "Done"
        }
        return [kind, title, line.said ?? "", line.under, line.right].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

private struct InboxRowButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(configuration.isPressed ? Color.white.opacity(0.03) : .clear)
    }
}
