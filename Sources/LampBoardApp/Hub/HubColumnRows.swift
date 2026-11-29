import LampBoardCore
import LampBoardMacSource
import SwiftUI
import UniformTypeIdentifiers

/// What the Hub tells the panel's column so it draws its rows as the approved
/// mock's projects (`.prj`, `.row.child`, `.restrow`): which project page is
/// open, which conversations are a team's director, what a click on a project
/// does, and the Hub's own entries of a project's menu. `nil` in the panel.
struct HubMockContext {
    /// `Workspace.key` of the project whose page is at the centre.
    var selectedProject: String?
    /// The conversations that direct a team: first among their project's.
    var directors: Set<String>
    var openProject: (ColumnRow) -> Void
    var projectMenu: (ColumnRow) -> AnyView
    /// The projects with no conversation, after those with one.
    var empty: () -> AnyView = { AnyView(EmptyView()) }
    /// Kept in Projects by the person, not only seen in a session.
    var isAttached: (ColumnRow) -> Bool = { _ in false }
}

/// How tall each block and line draws, for the live drag: a project is as tall as what it shows.
struct HubHeights: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) { value.merge(nextValue()) { $1 } }
}

extension View {
    func hubHeight(_ id: String) -> some View {
        background(GeometryReader { geo in Color.clear.preference(key: HubHeights.self, value: [id: geo.size.height]) })
    }
}

private struct HubMockKey: EnvironmentKey {
    static let defaultValue: HubMockContext? = nil
}

extension EnvironmentValues {
    var hubMock: HubMockContext? {
        get { self[HubMockKey.self] }
        set { self[HubMockKey.self] = newValue }
    }
}

/// A project of the column, drawn as the mock's `.prj` with its conversations
/// under it, and every gesture the panel's row has: a click opens the project
/// page, the chevron opens it, a drag moves it, the right click and «…» hold the
/// row's menu and the Hub's; each conversation opens on a click, is dragged into
/// a terminal to be asked, and has its own menu; asks waiting on the person sit
/// under the line they belong to, ringed while the keys are on them.
struct HubMockBlock: View {
    let row: ColumnRow
    let open: Bool
    let shown: [RowSession]
    let flags: RowFlags
    let actions: RowActions
    /// The column's projects, in order, when this one may be moved among them.
    let siblings: [ColumnRow]
    /// The project being dragged, shared by the column's blocks.
    @Binding var moving: String?
    /// The grip's drag, live: the block follows the pointer and the others step aside.
    let drag: RowDragState?
    let memberDrag: (RowSession, Int, [RowSession]) -> RowDragState?
    let queue: WaitingQueueModel?
    let context: HubMockContext
    let now: Date
    @Environment(\.hubSelection) private var hubSelection
    @State private var hovering = false
    /// The conversation being dragged, while it is: dropped on another line of the
    /// project it moves there; dropped on a terminal it is mentioned.
    @State private var dragging: String?
    @State private var dropTarget: String?
    @State private var overProject = false
    @State private var hoveringFolder = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                project
                if let queue, !open { InlineAskView(queue: queue, sessionIds: row.sessions.map(\.id)) }
            }
            .overlay { if let queue, !open { SelectionRing(queue: queue, sessionIds: Set(row.sessions.map(\.id))) } }
            if open {
                ForEach(Array(ordered.enumerated()), id: \.element.id) { index, member in line(member, at: index) }
            }
        }
        .offset(y: drag?.offset ?? 0)
        .zIndex(drag?.isDragged == true ? 1 : 0)
        .shadow(color: .black.opacity(drag?.isDragged == true ? 0.35 : 0), radius: drag?.isDragged == true ? 6 : 0, y: 2)
        .animation(drag?.isDragged == true ? nil : .easeOut(duration: 0.12), value: drag?.offset ?? 0)
        .hubHeight(row.id)
        // A project dropped on another takes its place, as the panel's grip does.
        .onDrop(of: [.item, Self.projectType], delegate: HubProjectDrop(target: row, siblings: siblings, moving: $moving, over: $overProject,
                                                                       place: actions.place, moved: actions.mentionMoved))
        .overlay(alignment: landsUnderProject ? .bottom : .top) {
            if overProject, moving != nil, moving != row.id { Rectangle().fill(HubPalette.accent).frame(height: 2) }
        }
    }

    static let projectType = UTType(importedAs: "com.lampboard.column-row", conformingTo: .data)

    private var isSample: Bool { Samples.isSample(row.primary.id) }

    private var landsUnderProject: Bool {
        guard let from = siblings.firstIndex(where: { $0.id == moving }), let to = siblings.firstIndex(where: { $0.id == row.id }) else { return false }
        return from < to
    }

    /// A project of one conversation is dragged as that conversation, for a
    /// terminal to ask it; a heading of several names nobody (`SessionMention.target`).
    private func dragged() -> NSItemProvider {
        moving = siblings.isEmpty ? nil : row.id
        if SessionMention.target(of: row) != nil, let mention = actions.mention { return mention(row) }
        let provider = NSItemProvider()
        let id = Data(row.id.utf8)
        provider.registerDataRepresentation(forTypeIdentifier: Self.projectType.identifier, visibility: .ownProcess) { done in
            done(id, nil)
            return nil
        }
        return provider
    }

    /// The panel row's modifiers, and a double click (`HubRows.click`). The second click
    /// of two is told by the event: waiting to know would slow every single one.
    private func activate() {
        let event = NSApp.currentEvent
        let keys = event?.modifierFlags ?? NSEvent.modifierFlags
        let clicks = event.map { [.leftMouseUp, .leftMouseDown].contains($0.type) ? $0.clickCount : 1 } ?? 1
        perform(HubRows.click(clicks: clicks, command: keys.contains(.command), option: keys.contains(.option),
                              shift: keys.contains(.shift), isSample: isSample, isRemote: row.workspace.isRemote))
    }

    /// The last gesture on a project's row, for the tests' report.
    static var lastClick: String?

    private func perform(_ click: HubRows.Click) {
        Diagnostics.log("column: \(row.workspace.name) \(click.rawValue)")
        Self.lastClick = row.workspace.name + " " + click.rawValue
        switch click {
        case .sample, .open: actions.open(row)
        case .openInHub: actions.openPlancia(row)
        case .peek: actions.peek(row)
        case .folder: actions.revealInFinder(row)
        case .page: context.openProject(row)
        }
    }

    private var sentence: String {
        var parts = [HubRows.name(row), row.status.label, RowActivity.line(for: row, now: now)]
        if row.count > 1 { parts.insert("\(row.count) conversations", at: 1) }
        if let context = row.context { parts.append("context " + context.label) }
        return parts.joined(separator: ", ")
    }

    /// The marks the panel's row shows while their condition holds, each with its
    /// words on hover, in the mock's small faint type (`.muted-ic`).
    @ViewBuilder private var marks: some View {
        if !open, let covered = row.recalledStatus {
            Circle().fill(MockLamp.color(covered)).frame(width: 7, height: 7)
                .padding(.leading, 5).drawn("recall:\(covered.rawValue)")
                .tooltip("Another conversation here: \(covered.label)").accessibilityLabel("another conversation: \(covered.label)")
        }
        if !open, row.count > 1 { MockMark(text: "\(row.count)", words: "\(row.count) conversations here") }
        if row.count == 1, row.activeSubagents > 0 { MockMark(text: "×\(row.activeSubagents)", words: "\(row.activeSubagents) sub-agents at work") }
        if row.status.isWaitingOnPerson, let minutes = CacheClock.minutesLeft(row.context, now: now) {
            MockMark(text: "⟳\(minutes)m", words: "The prompt cache stays warm \(minutes) more minutes: an answer now rereads this conversation cheaply")
        }
        if let conflict = flags.conflict { MockMark(symbol: "exclamationmark.triangle.fill", color: HubPalette.red, words: conflict) }
        if flags.isFocused {
            MockMark(symbol: "pin.fill", color: Color(hub: 0x40C7B8), words: "In focus: the other sessions' notifications wait until you take it off")
        }
        if let unread = row.unreadBadge {
            MockMark(text: unread, color: Color(hub: 0x40C7B8), words: "\(unread.dropFirst()) answers since you last looked")
        }
        if flags.isMuted {
            // The mock's word, alone; beside other marks its sign, so that the name keeps its room.
            let alone = !flags.isFocused && flags.conflict == nil && row.unreadBadge == nil && row.activeSubagents == 0
            MockMark(text: alone ? "muted" : nil, symbol: alone ? nil : "bell.slash", words: "Alerts are off for this project.")
        }
    }

    private var crowded: Bool {
        (!open && row.count > 1) || row.unreadBadge != nil || flags.conflict != nil || flags.isFocused
            || (row.status.isWaitingOnPerson && CacheClock.minutesLeft(row.context, now: now) != nil)
    }

    /// The director's conversation first, the others in the row's order.
    private var ordered: [RowSession] {
        let ids = ProjectPage.conversations(shown.map(\.id), director: director)
        return ids.compactMap { id in shown.first { $0.id == id } }
    }

    private func landsUnder(_ target: RowSession) -> Bool {
        guard let from = shown.firstIndex(where: { $0.id == dragging }), let to = shown.firstIndex(where: { $0.id == target.id }) else { return false }
        return from < to
    }

    private var director: String? { shown.first { context.directors.contains($0.id) }?.id }

    /// Its page is at the centre; or, closed, the conversation at the centre is one of its.
    private var selected: Bool {
        context.selectedProject == row.workspace.key
            || (!open && context.selectedProject == nil && row.sessions.contains { $0.id == hubSelection })
    }

    private var project: some View {
        HStack(alignment: .top, spacing: 6) {
            Button { if !isSample { actions.toggleExpansion(row) } } label: {
                MockChevron(open: open).foregroundStyle(HubPalette.faint).frame(width: 16, height: 14).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.top, 1)
            .accessibilityLabel(open ? "Hide conversations" : "Show conversations")
            .accessibilityIdentifier("hub.project.twisty.\(row.workspace.name)")
            MockLamp(status: row.status, blinks: !flags.isCalm, style: row.lampStyle(now: now, modInUse: flags.modInUse), listening: row.listeners > 0)
                .padding(.top, 3).frame(width: 18, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top, spacing: 6) {
                    HStack(alignment: .center, spacing: 0) {
                        Text(HubRows.name(row)).css(13, .semibold).truncationMode(.tail)
                            // What assistive hands read and do on the row, as on the panel's.
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(sentence)
                            .accessibilityIdentifier("row.\(row.primary.id.prefix(8))")
                            .accessibilityValue(open ? "expanded" : "collapsed")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { perform(isSample ? .sample : .page) }
                            .accessibilityAction(named: "Open") { actions.open(row) }
                            // An invented row writes no order and has no folder (U4).
                            .accessibilityAction(named: "Move up") { if !isSample { actions.move(row, -1) } }
                            .accessibilityAction(named: "Move down") { if !isSample { actions.move(row, 1) } }
                            .accessibilityAction(named: "Show in Finder") { if !isSample { actions.revealInFinder(row) } }
                        marks
                        if hovering, !row.workspace.isRemote, !isSample {
                            Button { actions.revealInFinder(row) } label: {
                                Image(systemName: context.isAttached(row) ? "folder.fill" : "folder").font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(hoveringFolder ? HubPalette.ink : HubPalette.faint).frame(width: 14, height: 14).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).onHover { hoveringFolder = $0 }.padding(.leading, 4)
                            .tooltip("Show in Finder" + (context.isAttached(row) ? " · kept in Projects" : "")).accessibilityLabel("Show in Finder").accessibilityIdentifier("hub.project.folder.\(row.workspace.name)")
                        }
                        // Beside marks its place is the name's until the pointer is there.
                        if hovering || !crowded {
                        Menu { menu } label: { MockDots() }
                            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                            .foregroundStyle(HubPalette.faint).padding(.leading, 4).padding(.horizontal, 2)
                            .opacity(hovering ? 1 : 0)
                            .accessibilityLabel("Menu")
                            .accessibilityIdentifier("hub.project.menu.\(row.workspace.name)")
                        }
                    }
                    .frame(height: HubProjectRow.nameBox, alignment: .top)
                    Spacer(minLength: 0)
                    HubProjectRow.time(row.primary, host: row.workspace.host)
                }
                // The most urgent conversation's line; its others are listed under it, so no «+N».
                HStack(spacing: 4) {
                    Text(HubRows.line(row, HubProjectRow.line(row.primary))).css(12).foregroundStyle(HubPalette.muted).truncationMode(.tail)
                    // The panel's grip, on hover: at rest the mock has none.
                    if let drag, hovering || drag.isDragged {
                        Spacer(minLength: 0)
                        HubGrip(harness: nil, bright: drag.isDragged, drag: drag, id: row.workspace.name)
                    }
                }
            }
        }
        .padding(.leading, 5).padding(.trailing, 9).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 9).fill(selected ? HubPalette.soft : hovering ? Color.white.opacity(0.035) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? HubPalette.line2 : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: activate)
        .onHover { hovering = $0 }
        .modifier(MentionDrag(provide: isSample || (siblings.isEmpty && SessionMention.target(of: row) == nil) ? nil : { dragged() }))
        .contextMenu { menu }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.project.\(row.workspace.name)")
        .tooltip(RowSummary.of(row, now: now, muted: flags.isMuted, place: .hubProject))
    }

    @ViewBuilder private var menu: some View {
        PanelRowMenu(row: row, flags: flags, compact: false, actions: actions)
        if !isSample {
            Divider()
            context.projectMenu(row)
        }
    }

    private func line(_ member: RowSession, at index: Int) -> some View {
        HubConversationLine(member: member, row: row, director: director, calm: flags.isCalm, actions: actions, queue: queue, now: now,
                            drag: memberDrag(member, index, ordered))
            .onDrop(of: [.item], delegate: HubChildDrop(target: member, row: row, shown: shown, director: director, dragging: $dragging,
                                                        hovered: $dropTarget, move: actions.moveSession,
                                                        moved: actions.mentionMoved))
            // Where it will land: above the line when it comes from below, under it when it comes from above.
            .overlay(alignment: landsUnder(member) ? .bottom : .top) {
                if dropTarget == member.id, dragging != member.id { Rectangle().fill(HubPalette.accent).frame(height: 2) }
            }
            .environment(\.hubLineDragged, { dragging = $0 })
    }
}

private struct HubLineDraggedKey: EnvironmentKey {
    static let defaultValue: (String) -> Void = { _ in }
}

extension EnvironmentValues {
    /// Told which conversation's line a drag began on.
    var hubLineDragged: (String) -> Void {
        get { self[HubLineDraggedKey.self] }
        set { self[HubLineDraggedKey.self] = newValue }
    }
}

/// A conversation of the column (`.row.child`), under its project or under Resting:
/// its lamp, its marks, the panel's card on hover, its menu, its drag.
struct HubConversationLine: View {
    let member: RowSession
    let row: ColumnRow
    var director: String?
    var calm = false
    /// Under Resting the project is not above it: its name is said with it.
    var namesProject = false
    let actions: RowActions
    var queue: WaitingQueueModel?
    let now: Date
    var drag: RowDragState?
    @Environment(\.hubSelection) private var hubSelection
    @Environment(\.hubLineDragged) private var lineDragged
    @State private var hovering = false

    private var selected: Bool { hubSelection == member.id }

    var body: some View {
        let session = member.session
        let card = ColumnRow(id: member.id, workspace: session.workspace, sessions: [session], alias: member.name)
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 9) {
                MockLamp(status: session.status, blinks: !calm).padding(.top, 3).frame(width: 18, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .top, spacing: 9) {
                        HStack(spacing: 4) {
                            Text(namesProject && member.name != HubRows.name(row) ? HubRows.name(row) + " · " + member.name : member.name)
                                .css(12.5, .medium).truncationMode(.tail)
                            if session.activeSubagents > 0 { MockMark(text: "×\(session.activeSubagents)", words: "\(session.activeSubagents) sub-agents at work") }
                        }
                        .frame(height: HubProjectRow.childNameBox, alignment: .top)
                        Spacer(minLength: 0)
                        HubProjectRow.time(session, host: row.workspace.host)
                    }
                    HStack(spacing: 4) {
                        Text(HubProjectRow.line(session)).css(12).foregroundStyle(HubPalette.muted).truncationMode(.tail)
                        // The grip in its agent's colour: on hover, and always when the agent is not Claude Code.
                        if hovering || drag?.isDragged == true || session.harness != .claudeCode {
                            Spacer(minLength: 0)
                            HubGrip(harness: session.harness, bright: false, drag: drag, id: String(member.id.prefix(8)))
                        }
                    }
                }
            }
            .padding(.horizontal, 9).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9).fill(selected ? HubPalette.soft : hovering ? Color.white.opacity(0.035) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? HubPalette.line2 : .clear, lineWidth: 1))
            .contentShape(Rectangle())
            .onTapGesture { actions.openSession(member) }
            .onHover { hovering = $0 }
            .onDrag {
                lineDragged(member.id)
                return actions.mention?(card) ?? NSItemProvider(object: member.id as NSString)
            }
            .contextMenu { HubConversationMenu(member: member, row: row, director: director, actions: actions) }
            .tooltip(RowSummary.of(card, now: now, revealable: false, place: .hubConversation))
            .accessibilityElement(children: .combine)
            .accessibilityLabel([member.name, session.status.label, HubProjectRow.line(session)].joined(separator: ", "))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { actions.openSession(member) }
            .accessibilityIdentifier("sub.\(member.id.prefix(8))")
            if let queue { InlineAskView(queue: queue, sessionIds: [member.id]) }
        }
        .overlay { if let queue { SelectionRing(queue: queue, sessionIds: [member.id]) } }
        .padding(.leading, 18)
        .offset(y: drag?.offset ?? 0)
        .zIndex(drag?.isDragged == true ? 1 : 0)
        .animation(drag?.isDragged == true ? nil : .easeOut(duration: 0.12), value: drag?.offset ?? 0)
        .hubHeight(member.id)
    }
}

/// A conversation's menu, in the column and on the project page: the panel's
/// conversation line's, word for word.
struct HubConversationMenu: View {
    let member: RowSession
    let row: ColumnRow
    var director: String?
    let actions: RowActions

    private var stored: [String] { row.members.map(\.id) }

    private func move(_ step: Int) -> Int? { HubRows.offset(of: member.id, step: step, stored: stored, director: director) }

    var body: some View {
        Button("Open this conversation") { actions.openSession(member) }
        Divider()
        Button("Move up") { if let by = move(-1) { actions.moveSession(row, member, by) } }.disabled(move(-1) == nil)
        Button("Move down") { if let by = move(1) { actions.moveSession(row, member, by) } }.disabled(move(1) == nil)
        Divider()
        Button("Rename this conversation\u{2026}") { actions.renameSession(member) }
        if actions.canFork(member.session) {
            Divider()
            MenuEntriesView(entries: Menus.starts([.fork], accounts: actions.accounts(), form: false)) { command in
                if case .start(let plan) = command { actions.fork(member.session, plan) }
            }
        }
        Divider()
        Button("Remove this row") { actions.dismissSession(member) }
        if actions.canEnd(member.session) { Button("End session\u{2026}") { actions.terminateSession(member) } }
    }
}

/// The panel's grip in the mock's line: where a row is grabbed to be moved, live.
struct HubGrip: View {
    let harness: Harness?
    let bright: Bool
    let drag: RowDragState?
    let id: String

    var body: some View {
        ZStack {
            if let drag { DragHandle(onChanged: drag.onChanged, onEnded: drag.onEnded) }
            AgentGrip(harness: harness, bright: bright, height: 14).allowsHitTesting(false)
        }
        .frame(width: 14, height: 14)
        .drawn("grip:\(id):\(harness?.rawValue ?? "project")")
        .accessibilityElement().accessibilityLabel("Drag to reorder").accessibilityIdentifier("grip.\(id)")
    }
}

/// `.restrow`: the conversations at rest, folded into one line under the projects.
struct HubMockRestingRow: View {
    let summary: RestingSummary
    /// The projects they are in, as the panel's line names them.
    private var names: String { "Resting · \(summary.rows.count) — " + summary.rows.map(HubRows.name).joined(separator: ", ") }
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            MockChevron(open: summary.isOpen).scaleEffect(11 / 14).frame(width: 11, height: 11)
            Text("Resting · \(summary.rows.reduce(0) { $0 + $1.count }) conversation\(summary.rows.reduce(0) { $0 + $1.count } == 1 ? "" : "s")")
                .css(11.5)
            Spacer(minLength: 0)
        }
        .foregroundStyle(HubPalette.faint)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? HubPalette.soft : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: toggle)
        .tooltip(names + ". At rest for twelve hours or more. Click to " + (summary.isOpen ? "fold them." : "list them."))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(names)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("hub.resting")
        .accessibilityValue(summary.isOpen ? "expanded" : "collapsed")
    }
}

/// `.hiddenrow`: the hidden projects, which light up again if one asks.
struct HubMockHiddenRow: View {
    let summary: HiddenSummary
    /// The hidden projects, each with its own menu on the right click.
    var rows: [ColumnRow] = []
    var menu: (ColumnRow) -> AnyView = { _ in AnyView(EmptyView()) }
    var show: (ColumnRow) -> Void = { _ in }
    let reveal: () -> Void
    @State private var hovering = false

    var body: some View {
        let n = summary.workspaceNames.count
        HStack(spacing: 8) {
            // «Lights up if one asks»: its lamp, only then.
            if summary.needsAttention { MockLamp(status: summary.status, blinks: true).drawn("hidden:\(summary.status.rawValue)") }
            Text("\(n) hidden project\(n == 1 ? "" : "s") · lights up if one asks · its items stay in the Inbox").css(12).foregroundStyle(HubPalette.muted)
        }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(hovering ? Color.white.opacity(0.035) : .clear))
            .padding(.horizontal, 2).padding(.top, 2).padding(.bottom, 6)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: reveal)
            .contextMenu {
                ForEach(rows) { row in
                    Menu(HubRows.name(row)) {
                        Button("Show in the column") { show(row) }
                        Divider()
                        menu(row)
                    }
                }
            }
            .tooltip((["Hidden projects: \((rows.isEmpty ? summary.workspaceNames : rows.map(HubRows.name)).joined(separator: ", "))"]
                + (summary.needsAttention ? ["One of them: \(summary.status.label)."] : [])
                + ["Click to bring them all back into the column."]).joined(separator: "\n"))
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("hub.hidden")
    }
}

/// A conversation dropped on another line of its project: it moves to that place
/// in the project's order (the panel's own `moveSession`). From elsewhere — a
/// terminal, another project — nothing is taken here.
struct HubChildDrop: DropDelegate {
    let target: RowSession
    let row: ColumnRow
    let shown: [RowSession]
    /// Always first: it is not moved, and nothing goes above it.
    let director: String?
    @Binding var dragging: String?
    @Binding var hovered: String?
    let move: (ColumnRow, RowSession, Int) -> Void
    /// The drag moved a line: the leave to ask it, given when it began, is taken back.
    let moved: (String) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        dragging.map { id in id != director && target.id != director && shown.contains { $0.id == id } } ?? false
    }
    func dropEntered(info: DropInfo) { if validateDrop(info: info) { hovered = target.id } }
    func dropExited(info: DropInfo) { if hovered == target.id { hovered = nil } }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: validateDrop(info: info) ? .move : .forbidden) }

    func performDrop(info: DropInfo) -> Bool {
        defer { dragging = nil; hovered = nil }
        guard let id = dragging, let from = shown.firstIndex(where: { $0.id == id }),
              let to = shown.firstIndex(where: { $0.id == target.id }), from != to else { return false }
        move(row, shown[from], to - from)
        moved(id)
        Diagnostics.log("column: \(id.prefix(8)) moved from \(from) to \(to)")
        return true
    }
}

/// A mark beside a name while its condition holds: the mock's `.muted-ic`, with
/// the words the panel's own mark says on hover.
struct MockMark: View {
    var text: String? = nil
    var symbol: String? = nil
    var color: Color = HubPalette.faint
    let words: String

    var body: some View {
        Group {
            if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .semibold)) } else { Text(text ?? "").font(.system(size: 11)).monospacedDigit() }
        }
        .foregroundStyle(color).fixedSize().padding(.leading, 4)
        .tooltip(words).accessibilityLabel(words)
    }
}

/// A project dropped on another of the column: it takes its place in the
/// person's order (the panel's own `place`).
struct HubProjectDrop: DropDelegate {
    let target: ColumnRow
    let siblings: [ColumnRow]
    @Binding var moving: String?
    @Binding var over: Bool
    let place: (ColumnRow, Int) -> Void
    let moved: (String) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        moving.map { id in id != target.id && siblings.contains { $0.id == id } && siblings.contains { $0.id == target.id } } ?? false
    }
    func dropEntered(info: DropInfo) { over = validateDrop(info: info) }
    func dropExited(info: DropInfo) { over = false }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: validateDrop(info: info) ? .move : .forbidden) }

    func performDrop(info: DropInfo) -> Bool {
        defer { moving = nil; over = false }
        guard validateDrop(info: info), let row = siblings.first(where: { $0.id == moving }),
              let to = siblings.firstIndex(where: { $0.id == target.id }) else { return false }
        place(row, to)
        // A project of one conversation was dragged as it: the leave to ask it is taken back.
        moved(row.primary.id)
        Diagnostics.log("column: project \(row.workspace.name) moved to \(to)")
        return true
    }
}
