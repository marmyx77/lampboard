import LampBoardCore
import UIKit
import SwiftUI

/// The column of rows, the panel's and the Hub's first column (D150), as a native
/// list: the person's order, projects of several conversations in a well that opens
/// and closes, the rows at rest folded at the foot, the hidden ones in one line that
/// still lights up. Above the rows, what waits and which machine is silent; below
/// them, the usage, a key to the lamps and the demo's note.
///
/// A row's own actions: tap opens it (Q4), a swipe from the leading edge opens it too,
/// a waiting permission has Allow and Deny under it and on its trailing swipe, a long
/// press shows the card and the Mac's menu. Rows move only in Edit mode (D23).
struct LightsColumn: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.rowMetrics) private var m
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// The conversation open beside the column (iPad), marked like the Hub's selection.
    var selectedSessionId: String?
    var query: String = ""
    var editing = false
    let open: (Destination) -> Void
    let showLegend: () -> Void
    /// The iPad's column beside its detail: its own size class is compact.
    var wideColumn = false
    var selectedPocket: PocketPlace?
    /// A row of the column came on screen (true) or left it (false): the jump bar
    /// never repeats a waiting row the person can already see.
    var onScreen: (String, Bool) -> Void = { _, _ in }

    @State private var renaming: LightRow?
    @State private var newName = ""
    /// A row's action on its machine, waiting for its confirmation or its sheet (W3).
    @State private var rowAction: RowAction?

    private var insets: EdgeInsets { EdgeInsets(top: 1.5, leading: 8, bottom: 1.5, trailing: 8) }

    var body: some View {
        let rendering = store.rendering
        let now = store.now
        List {
            Section {
                SummaryHeader(filtering: store.prefs.onlyWaiting)
                    .plainListRow(EdgeInsets(top: 6, leading: 14, bottom: 4, trailing: 12))
                ForEach(store.issues) { issue in
                    MachineNotice(issue: issue)
                        .plainListRow(EdgeInsets(top: 4, leading: 12, bottom: 6, trailing: 12))
                }
            }

            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                searchResults(rendering, now: now)
            } else if store.prefs.groupByMachine {
                ForEach(machineGroups(rendering.rows), id: \.0) { group in
                    Section {
                        ForEach(group.1) { row in cell(row, now: now, visible: rendering.rows) }
                    } header: {
                        Text(store.machineName(for: group.0))
                            .font(.system(.footnote, design: .rounded).weight(.semibold))
                            .foregroundStyle(Theme.time)
                    }
                }
            } else {
                Section {
                    ForEach(rendering.rows) { row in cell(row, now: now, visible: rendering.rows) }
                        .onMove(perform: editing ? { (from: IndexSet, to: Int) in store.moveRows(from: from, to: to) } : nil)
                }
            }

            Section {
                if let resting = rendering.resting, query.isEmpty {
                    RestingLine(summary: resting) { store.setShowsResting(!resting.isOpen) }
                        .plainListRow(insets)
                    if resting.isOpen {
                        ForEach(resting.rows) { row in
                            rowButton(row, now: now, flags: flags(for: row, singleLine: true), visible: rendering.rows)
                                .plainListRow(insets)
                        }
                    }
                }
                if let hidden = rendering.hidden, query.isEmpty {
                    HiddenLine(summary: hidden) { store.showAllHidden() }
                        .plainListRow(insets)
                }
                if rendering.filteredOut > 0, query.isEmpty {
                    Button { store.setOnlyWaiting(false) } label: {
                        Text("and \(rendering.filteredOut) more with nothing new · Show all")
                            .font(.system(size: m.activity, design: .rounded))
                            .foregroundStyle(Theme.time)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, m.horizontalPadding)
                            .frame(minHeight: RowMetrics.minimumTarget)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("column.filterNote")
                    .plainListRow(insets)
                }
            }

            Section {
                ColumnFooter(showLegend: showLegend)
                    .plainListRow(EdgeInsets(top: 18, leading: 14, bottom: 24, trailing: 14))
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .alert(ActionName.rename.title, isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
                .accessibilityIdentifier("rename.field")
            Button(ActionName.rename.title) {
                if let row = renaming { store.rename(row.id, to: newName) }
                renaming = nil
            }
            Button("Use the folder's name") {
                if let row = renaming { store.rename(row.id, to: nil) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("The name this row shows on this device and on its machine.")
        }
        .modifier(RowActionsModifier(action: $rowAction, open: open))
    }

    @ViewBuilder
    private func searchResults(_ rendering: LightsRendering, now: Date) -> some View {
        let all = rendering.rows + (rendering.resting?.rows ?? [])
        if let mention = LightsSearch.mention(all, query: query) {
            Section {
                ForEach(mention.sessions.filter { store.actions(for: $0) != nil }) { session in
                    Button {
                        send(mention.message, to: session)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Send to \(session.displayName): \(mention.message)")
                                .foregroundStyle(Theme.ink).lineLimit(2)
                            Text("into its conversation on \(store.machineName(for: session.sourceId)), as you")
                                .font(.footnote).foregroundStyle(Theme.muted)
                        }
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .plainListRow(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                    .accessibilityIdentifier("search.send.\(session.id.prefix(8))")
                }
            }
        }
        let found = LightsSearch.filter(all, query: query, machine: { store.machineName(for: $0) }, now: now)
        Section {
            if found.isEmpty {
                Text("No session matches «\(query)».")
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(Theme.muted)
                    .padding(.vertical, 12)
                    .plainListRow(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                    .accessibilityIdentifier("search.none")
            } else {
                ForEach(found) { row in cell(row, now: now, visible: rendering.rows) }
            }
        }
    }

    /// `@name message` from the search: sent once, and said (H1.6-4).
    private func send(_ message: String, to session: LightSession) {
        guard let actions = store.actions(for: session) else { return }
        Task {
            await store.perform("Sending…", title: "Message", { try await actions.message(message, to: session) },
                                said: { "Sent to \(session.displayName): it answers in its own terminal." })
        }
    }

    private func machineGroups(_ rows: [LightRow]) -> [(String, [LightRow])] {
        var order: [String] = []
        var groups: [String: [LightRow]] = [:]
        for row in rows {
            if groups[row.sourceId] == nil { order.append(row.sourceId) }
            groups[row.sourceId, default: []].append(row)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    private func flags(for row: LightRow, singleLine: Bool = false, drawsSelection: Bool = true) -> RowFlags {
        RowFlags(expanded: store.expanded.contains(row.id) && !editing, calm: store.isCalm(row.id),
                 focused: store.isFocused(row.id), muted: store.isMuted(row.id),
                 dimmed: store.dimmedSources.contains(row.sourceId),
                 selected: drawsSelection && isSelected(row), singleLine: singleLine)
    }

    private func isSelected(_ row: LightRow) -> Bool {
        row.count == 1 && row.primary.id == selectedSessionId
    }

    /// One row of the list: the row (or its project's well), Allow and Deny under a
    /// waiting permission, and the swipes.
    private func cell(_ row: LightRow, now: Date, visible: [LightRow]) -> some View {
        let answerable = !editing && store.canAnswer(row.primary)
        let radius = (answerable ? 8 : 6) * m.scale
        return VStack(spacing: 0) {
            if let head = store.pocket?.head(row: row.id), !editing {
                PocketRowHeading(head: head, wide: wideColumn) { open(.pocket(.project(head.name))) }.padding(.bottom, 2)
                // The iPad's column as mock 8 draws it: the team's roles under its name, each
                // its page. The project's own rows stay under them, as they always were.
                if wideColumn, let desk = store.pocket { PocketColumnRoles(project: head.name, desk: desk, selected: selectedPocket) { open(.pocket($0)) } }
            }
            cellBody(row, now: now, visible: visible, answerable: answerable, radius: radius)
        }
        .onAppear { onScreen(row.id, true) }
        .onDisappear { onScreen(row.id, false) }
        .plainListRow(insets)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if !editing {
                Button { open(store.destination(for: row.primary)) } label: {
                    Label("Open", systemImage: store.destination(for: row.primary).isTerminal ? "terminal" : "text.alignleft")
                }
                .tint(Theme.action)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if answerable {
                Button { store.answer(row.primary.id, .yes) } label: { Label("Allow", systemImage: "checkmark") }
                    .tint(Theme.action)
                Button { store.answer(row.primary.id, .no) } label: { Label("Deny", systemImage: "xmark") }
                    .tint(Theme.actionQuiet)
            } else if !editing {
                Button { store.setHidden(row.id, true) } label: { Label("Hide", systemImage: "eye.slash") }
                    .tint(Theme.actionQuiet)
            }
        }
    }

    /// The row itself, as it is with no project's name over it.
    private func cellBody(_ row: LightRow, now: Date, visible: [LightRow], answerable: Bool, radius: CGFloat) -> some View {
        VStack(spacing: 0) {
            if row.count > 1 {
                block(row, now: now, visible: visible, answerable: answerable)
            } else {
                // The selection is the cell's, so it covers Allow and Deny too.
                rowButton(row, now: now, flags: flags(for: row, drawsSelection: false), visible: visible)
                if answerable { AskButtons(session: row.primary) { store.answer(row.primary.id, $0) } }
            }
        }
        .background {
            ZStack {
                if answerable {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.askWash)
                }
                if isSelected(row) {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.selection)
                }
                if answerable {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.askEdge, lineWidth: 1)
                }
            }
        }
    }

    /// A project of several conversations sits in a well, with its lines under it when open.
    private func block(_ row: LightRow, now: Date, visible: [LightRow], answerable: Bool) -> some View {
        let expanded = store.expanded.contains(row.id) && !editing
        return VStack(spacing: 0) {
            rowButton(row, now: now, flags: flags(for: row), visible: visible)
            if answerable { AskButtons(session: row.primary) { store.answer(row.primary.id, $0) } }
            if expanded {
                ForEach(row.members.prefix(6)) { session in
                    subRow(session, now: now)
                }
                if row.members.count > 6 {
                    Text("and \(row.members.count - 6) more")
                        .font(.system(size: m.activity, design: .rounded))
                        .foregroundStyle(Theme.time)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, m.horizontalPadding + m.dot + m.dotToRing + m.ring + m.spacing)
                        .frame(minHeight: 16 * m.scale)
                }
            }
        }
        .padding(.vertical, m.blockInset)
        .background(
            RoundedRectangle(cornerRadius: m.blockRadius, style: .continuous)
                .fill(Theme.blockWell)
                .overlay(RoundedRectangle(cornerRadius: m.blockRadius, style: .continuous)
                    .strokeBorder(Theme.blockEdge, lineWidth: 1))
        )
    }

    private func rowButton(_ row: LightRow, now: Date, flags: RowFlags, visible: [LightRow]) -> some View {
        let machine = store.machineName(for: row.primary)
        let index = visible.firstIndex { $0.id == row.id }
        let canMoveUp = (index ?? 0) > 0
        let canMoveDown = index.map { $0 < visible.count - 1 } ?? false
        let menu = RowMenu.of(row, muted: flags.muted, calm: flags.calm, focused: flags.focused,
                              canMoveUp: canMoveUp, canMoveDown: canMoveDown,
                              acting: store.actions(forSource: row.sourceId).map { actions in
                                  RowMenu.Acting(canDismiss: store.canDismiss(row), sendsMessages: actions.sendsMessages)
                              })
        let answerable = !editing && store.canAnswer(row.primary)
        return Button { tap(row) } label: {
            LightRowView(row: row, now: now, machine: machine, flags: flags)
        }
            .buttonStyle(RowPressStyle(cornerRadius: 6 * m.scale))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(RowText.accessibilitySentence(for: row, machine: machine, now: now,
                                                                expanded: flags.expanded, focused: flags.focused))
            .accessibilityValue(row.count > 1 ? (flags.expanded ? "expanded" : "collapsed") : "")
            .accessibilityIdentifier("row.\(row.primary.id.prefix(8))")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { tap(row) }
            .accessibilityActions {
                if answerable {
                    Button("Allow") { store.answer(row.primary.id, .yes) }
                    Button("Deny") { store.answer(row.primary.id, .no) }
                }
                if canMoveUp { Button("Move up") { store.move(row.id, by: -1) } }
                if canMoveDown { Button("Move down") { store.move(row.id, by: 1) } }
            }
            .contextMenu {
                if !editing {
                    if let head = store.pocket?.head(row: row.id) {
                        Button { open(.pocket(.project(head.name))) } label: { Label("Open \(head.name)", systemImage: "folder") }
                    }
                    menuItems(menu, row: row)
                }
            } preview: {
                RowCard(row: row, machine: machine, now: now)
            }
            // iPad: a row dragged onto a terminal is its mention there, as on the
            // Mac (D172, patch 4); the iPhone has «Mention in…».
            .modifier(DragsText(enabled: sizeClass == .regular && !editing,
                                text: SessionMention.text(name: row.primary.displayName, sessionId: row.primary.id)))
    }

    private func subRow(_ session: LightSession, now: Date) -> some View {
        Button { if !editing { open(store.destination(for: session)) } } label: {
            SubRowView(session: session, now: now, selected: session.id == selectedSessionId)
        }
            .buttonStyle(RowPressStyle(cornerRadius: 5 * m.scale))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(session.displayName), \(session.status.label)")
            .accessibilityIdentifier("sub.\(session.id.prefix(8))")
            .accessibilityAddTraits(.isButton)
            .contextMenu {
                if !editing {
                    // The conversation's own menu (D193), kept to what a phone does.
                    menuItems(RowMenu.ofConversation(session, acting: store.actions(forSource: session.sourceId).map { actions in
                        RowMenu.Acting(canDismiss: false, sendsMessages: actions.sendsMessages)
                    }), row: LightRow(id: session.id, sessions: [session]))
                }
            }
    }

    private func tap(_ row: LightRow) {
        guard !editing else { return }
        switch store.action(for: row) {
        case .toggleBlock(let key):
            withAnimation(.easeOut(duration: 0.15)) { store.toggleBlock(key) }
        case .open(let destination):
            open(destination)
        }
    }

    @ViewBuilder
    private func menuItems(_ menu: RowMenu, row: LightRow) -> some View {
        ForEach(Array(menu.open.enumerated()), id: \.offset) { _, item in
            button(item, row: row)
        }
        // Whatever the lamp: a tap on amber or red opens the terminal (Q4), and the
        // answer before the question is still there to read.
        Button {
            open(.reading(row.primary.id))
        } label: {
            Label(ActionName.readLastAnswer.label, systemImage: "text.bubble")
        }
        if UIApplication.shared.supportsMultipleScenes {
            Button {
                NewWindow.open(store.destination(for: row.primary))
            } label: {
                Label(NewWindow.title, systemImage: "macwindow.badge.plus")
            }
        }
        Divider()
        ForEach(Array(menu.main.enumerated()), id: \.offset) { _, item in
            button(item, row: row)
        }
        if !menu.quiet.isEmpty {
            Menu(ActionName.quiet.label) {
                ForEach(Array(menu.quiet.enumerated()), id: \.offset) { _, item in button(item, row: row) }
            }
        }
        if !menu.more.isEmpty {
            Menu(ActionName.more.label) {
                ForEach(Array(menu.more.enumerated()), id: \.offset) { _, item in button(item, row: row) }
            }
        }
    }

    private func button(_ item: RowMenuItem, row: LightRow) -> some View {
        Button {
            perform(item, row: row)
        } label: {
            if item.isChecked {
                Label(item.title, systemImage: "checkmark")
            } else {
                Text(item.title)
            }
        }
    }

    private func perform(_ item: RowMenuItem, row: LightRow) {
        switch item {
        case .open:
            if row.count > 1 {
                open(store.destination(for: row.primary))
            } else {
                tap(row)
            }
        case .openWithoutMarkingRead:
            open(.reading(row.primary.id))
        case .rename:
            newName = row.displayName
            renaming = row
        case .hide:
            store.setHidden(row.id, true)
        case .dontAlert:
            store.toggleMuted(row.id)
        case .dontBlink:
            store.toggleCalm(row.id)
        case .focus:
            store.toggleFocus(row.id)
        case .markUnread:
            store.markUnread(row.primary.id)
        case .moveUp:
            store.move(row.id, by: -1)
        case .moveDown:
            store.move(row.id, by: 1)
        case .moveHere:
            rowAction = .move(row.primary, name: row.alias ?? row.primary.displayName)
        case .startHere:
            rowAction = .start(sourceId: row.sourceId, folder: row.primary.project)
        case .endSession:
            rowAction = .end(row.primary)
        case .dismiss:
            store.dismiss(row.id)
        case .message:
            rowAction = .message(row.primary)
        case .mention:
            rowAction = .mention(row.primary)
        case .files:
            rowAction = .files(sourceId: row.sourceId, root: row.primary.project)
        }
    }
}

extension View {
    /// A row of the column's list with none of the list's own chrome: no separator,
    /// no ground, the insets the panel's rhythm asks for.
    func plainListRow(_ insets: EdgeInsets) -> some View {
        listRowInsets(insets)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

extension Destination {
    var isTerminal: Bool {
        if case .terminal = self { return true }
        return false
    }
}

/// «Resting · 1 — legacy-import»: rows still for half a day, folded at the foot (U2).
struct RestingLine: View {
    let summary: RestingSummary
    let toggle: () -> Void
    @Environment(\.rowMetrics) private var m

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: m.spacing) {
                LampView(status: .idle, size: m.dot)
                Image(systemName: summary.isOpen ? "chevron.down" : "chevron.right")
                    .font(.system(size: 8 * m.scale, weight: .bold))
                    .foregroundStyle(Theme.time)
                Text(summary.line)
                    .font(.system(size: m.note, design: .rounded))
                    .foregroundStyle(Theme.time)
                    .lineLimit(m.lineLimit)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, m.horizontalPadding)
            .frame(minHeight: m.singleRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle(cornerRadius: 6 * m.scale))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary.line)
        .accessibilityValue(summary.isOpen ? "expanded" : "collapsed")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggle() }
        .accessibilityIdentifier("column.resting")
    }
}

/// «N hidden»: an empty circle, or the lamp of the most urgent hidden row when one
/// asks for attention. A tap shows them all again.
struct HiddenLine: View {
    let summary: HiddenSummary
    let showAll: () -> Void
    @Environment(\.rowMetrics) private var m

    var body: some View {
        Button(action: showAll) {
            HStack(spacing: m.spacing) {
                if summary.needsAttention {
                    LampView(status: summary.status, size: m.dot, calm: true)
                } else {
                    Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1).frame(width: m.dot, height: m.dot)
                }
                Text("\(summary.sessionCount) hidden — " + summary.names.joined(separator: ", "))
                    .font(.system(size: m.note, design: .rounded))
                    .foregroundStyle(Theme.time)
                    .lineLimit(m.lineLimit)
                Spacer(minLength: 0)
                Text("Show")
                    .font(.system(size: m.note, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, m.horizontalPadding)
            .frame(minHeight: m.singleRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle(cornerRadius: 6 * m.scale))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(summary.sessionCount) hidden, \(summary.status.label). Show them")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { showAll() }
        .accessibilityIdentifier("column.hidden")
    }
}

/// The card a long press shows: the row's whole story, in lines.
struct RowCard: View {
    let row: LightRow
    let machine: String
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                LampView(status: row.status, size: 13, calm: true)
                Text(row.displayName).font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(Theme.ink)
            }
            ForEach(Array(RowText.card(for: row, machine: machine, now: now).enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(2)
            }
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
        .background(Theme.panel)
        .environment(\.colorScheme, .dark)
    }
}

/// A row under the finger: the wash the Mac draws under the pointer, and a light tick.
struct RowPressStyle: ButtonStyle {
    let cornerRadius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.12 : 0))
            )
            .contentShape(Rectangle())
    }
}

/// A session in a window of its own (iPad): a new scene opened on the session's link.
enum NewWindow {
    static let title = "Open in a new window"
    static let activityType = "com.lampboard.ios.session"

    static func open(_ destination: Destination) {
        let activity = NSUserActivity(activityType: activityType)
        activity.userInfo = ["url": DeepLink.url(for: destination).absoluteString]
        UIApplication.shared.requestSceneSessionActivation(nil, userActivity: activity, options: nil)
    }

    static func url(from activities: Set<NSUserActivity>) -> URL? {
        activities.first { $0.activityType == activityType }
            .flatMap { $0.userInfo?["url"] as? String }
            .flatMap(URL.init(string:))
    }
}

/// Text dragged from a row or a file onto a terminal (iPad, the vendored
/// SwiftTerm's patch 4): nothing is attached to the view where it does not apply.
struct DragsText: ViewModifier {
    let enabled: Bool
    let text: String

    func body(content: Content) -> some View {
        if enabled {
            content.onDrag { NSItemProvider(object: text as NSString) }
        } else {
            content
        }
    }
}
