import LampBoardCore
import LampBoardMacSource
import SwiftUI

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

/// The mock's heights, for the column's drag arithmetic.
enum HubMockMetrics {
    static let project: CGFloat = 56.42
    static let child: CGFloat = 51.73
    static let ask: CGFloat = 64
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
    let drag: RowDragState?
    let queue: WaitingQueueModel?
    let context: HubMockContext
    let now: Date
    @Environment(\.hubSelection) private var hubSelection
    @State private var hovering = false
    /// The conversation being dragged, while it is: dropped on another line of the
    /// project it moves there; dropped on a terminal it is mentioned.
    @State private var dragging: String?
    @State private var dropTarget: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                project
                if let queue, !open { InlineAskView(queue: queue, sessionIds: row.sessions.map(\.id)) }
            }
            .overlay { if let queue, !open { SelectionRing(queue: queue, sessionIds: Set(row.sessions.map(\.id))) } }
            if open {
                ForEach(ordered, id: \.id) { member in child(member) }
            }
        }
        .offset(y: drag?.offset ?? 0)
        .zIndex(drag?.isDragged == true ? 1 : 0)
        .animation(drag?.isDragged == true ? nil : .easeOut(duration: 0.12), value: drag?.offset ?? 0)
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

    private var selected: Bool { context.selectedProject == row.workspace.key }

    private var project: some View {
        HStack(alignment: .top, spacing: 6) {
            Button { actions.toggleExpansion(row) } label: {
                MockChevron(open: open).foregroundStyle(HubPalette.faint).frame(width: 16, height: 14).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.top, 1)
            .accessibilityLabel(open ? "Hide conversations" : "Show conversations")
            .accessibilityIdentifier("hub.project.twisty.\(row.workspace.name)")
            MockLamp(status: row.status).padding(.top, 3).frame(width: 18, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top, spacing: 6) {
                    HStack(alignment: .center, spacing: 0) {
                        Text(row.displayName).css(13, .semibold).truncationMode(.tail)
                        if flags.isMuted { Text("muted").font(.system(size: 11)).foregroundStyle(HubPalette.faint).padding(.leading, 4) }
                        Menu { menu } label: { MockDots() }
                            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                            .foregroundStyle(HubPalette.faint).padding(.leading, 4).padding(.horizontal, 2)
                            .opacity(hovering ? 1 : 0)
                            .accessibilityLabel("Menu")
                            .accessibilityIdentifier("hub.project.menu.\(row.workspace.name)")
                    }
                    .frame(height: HubProjectRow.nameBox, alignment: .top)
                    Spacer(minLength: 0)
                    HubProjectRow.time(row.primary, host: row.workspace.host)
                }
                // The most urgent conversation's line; its others are listed under it, so no «+N».
                Text(HubProjectRow.line(row.primary)).css(12).foregroundStyle(HubPalette.muted).truncationMode(.tail)
            }
        }
        .padding(.leading, 5).padding(.trailing, 9).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 9).fill(selected ? HubPalette.soft : hovering ? Color.white.opacity(0.035) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? HubPalette.line2 : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { context.openProject(row) }
        .onHover { hovering = $0 }
        .gesture(DragGesture(minimumDistance: 6).onChanged { drag?.onChanged($0.translation.height) }.onEnded { _ in drag?.onEnded() },
                 including: drag == nil ? .none : .all)
        .contextMenu { menu }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.project.\(row.workspace.name)")
    }

    @ViewBuilder private var menu: some View {
        PanelRowMenu(row: row, flags: flags, compact: false, actions: actions)
        Divider()
        context.projectMenu(row)
    }

    private func child(_ member: RowSession) -> some View {
        let session = member.session
        let card = ColumnRow(id: member.id, workspace: row.workspace, sessions: [session], alias: member.name)
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 9) {
                MockLamp(status: session.status).padding(.top, 3).frame(width: 18, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .top, spacing: 9) {
                        HStack(spacing: 4) {
                            Text(member.name).css(12.5, .medium).truncationMode(.tail)
                            if session.activeSubagents > 0 {
                                Text("×\(session.activeSubagents)").font(.system(size: 11)).foregroundStyle(HubPalette.faint)
                            }
                        }
                        .frame(height: HubProjectRow.childNameBox, alignment: .top)
                        Spacer(minLength: 0)
                        HubProjectRow.time(session, host: row.workspace.host)
                    }
                    Text(HubProjectRow.line(session)).css(12).foregroundStyle(HubPalette.muted).truncationMode(.tail)
                }
            }
            .padding(.horizontal, 9).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9).fill(hubSelection == member.id ? HubPalette.soft : .clear))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(hubSelection == member.id ? HubPalette.line2 : .clear, lineWidth: 1))
            .contentShape(Rectangle())
            .onTapGesture { actions.openSession(member) }
            .onDrag {
                dragging = member.id
                return actions.mention?(card) ?? NSItemProvider(object: member.id as NSString)
            }
            .onDrop(of: [.item], delegate: HubChildDrop(target: member, row: row, shown: shown, director: director, dragging: $dragging,
                                                        hovered: $dropTarget, move: actions.moveSession,
                                                        moved: actions.mentionMoved))
            // Where it will land: above the line when it comes from below, under it when it comes from above.
            .overlay(alignment: landsUnder(member) ? .bottom : .top) {
                if dropTarget == member.id, dragging != member.id { Rectangle().fill(HubPalette.accent).frame(height: 2) }
            }
            .contextMenu { childMenu(member) }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("sub.\(member.id.prefix(8))")
            if let queue { InlineAskView(queue: queue, sessionIds: [member.id]) }
        }
        .overlay { if let queue { SelectionRing(queue: queue, sessionIds: [member.id]) } }
        .padding(.leading, 18)
    }

    /// A conversation's menu: the panel's conversation line's, word for word.
    @ViewBuilder private func childMenu(_ member: RowSession) -> some View {
        Button("Open this conversation") { actions.openSession(member) }
        Divider()
        Button("Move up") { actions.moveSession(row, member, -1) }
        Button("Move down") { actions.moveSession(row, member, 1) }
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
        Button("End this session\u{2026}") { actions.terminateSession(member) }
    }
}

/// `.restrow`: the conversations at rest, folded into one line under the projects.
struct HubMockRestingRow: View {
    let summary: RestingSummary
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
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("hub.resting")
        .accessibilityValue(summary.isOpen ? "expanded" : "collapsed")
    }
}

/// `.hiddenrow`: the hidden projects, which light up again if one asks.
struct HubMockHiddenRow: View {
    let summary: HiddenSummary
    let reveal: () -> Void
    @State private var hovering = false

    var body: some View {
        let n = summary.workspaceNames.count
        Text("\(n) hidden project\(n == 1 ? "" : "s") · lights up if one asks · its items stay in the Inbox")
            .css(12).foregroundStyle(HubPalette.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(hovering ? Color.white.opacity(0.035) : .clear))
            .padding(.horizontal, 2).padding(.top, 2).padding(.bottom, 6)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: reveal)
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
