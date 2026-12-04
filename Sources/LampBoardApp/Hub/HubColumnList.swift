import LampBoardCore
import LampBoardMacSource
import SwiftUI
import UniformTypeIdentifiers

/// What the Hub tells the panel's column so it draws its projects as the approved
/// mock's (§22: `.grp`, `.ph`, `.kids`, `.nosess`): which project page is open, who
/// directs, what a click on a heading does, and what is known of a project besides
/// its sessions. `nil` in the panel.
struct HubMockContext {
    /// `Workspace.key` of the project whose page is at the centre.
    var selectedProject: String?
    /// The conversations that direct a team: first among their project's.
    var directors: Set<String>
    var openProject: (HubProjectRef) -> Void
    /// The one project menu (D193): its row, when it has one, and whether it has a place above and under it.
    var projectMenu: (HubProjectRef, ColumnRow?, (up: Bool, down: Bool)) -> AnyView
    /// «+» on a heading: the new session form on its machine and folder.
    var newSession: (HubProjectRef) -> Void
    /// What a heading and its card say besides its sessions.
    var project: (HubProjectRef) -> ProjectColumn.Project
    /// The list as the rules make it, for the state and the options the column has.
    var list: (TrafficLightState, ColumnOptions, Set<String>) -> ProjectColumn.List
    /// Kept in Projects by the person, not only seen in a session.
    var isAttached: (HubProjectRef) -> Bool
    /// The name the person gave a folder.
    var name: (ProjectList.Entry) -> String
    var showHidden: ([ProjectList.Entry]) -> Void
    /// «Forget» on a team whose project is in no line (item 57): forgotten on its machine.
    var forget: (ProjectColumn.LooseTeam) -> Void = { _ in }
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

extension ColumnRow {
    var hubRef: HubProjectRef { HubProjectRef(root: workspace.path, host: workspace.host) }
}

/// Where each group and each line is drawn, for what is dragged among them.
struct HubFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

extension View {
    /// Only while something is carried: seventy measured views, for nothing, at every redraw.
    func hubFrame(_ id: String, _ measured: Bool) -> some View {
        background {
            if measured {
                GeometryReader { geo in
                    Color.clear.preference(key: HubFrames.self, value: [id: geo.frame(in: .named(HubColumnList.space))])
                }
            }
        }
    }
}

/// The Hub's projects, whole: the headings with what speaks under them, the hidden
/// ones' line, and «No session» at the foot.
struct HubColumnList: View {
    static let space = "hub.column.list"

    let list: ProjectColumn.List
    let actions: RowActions
    let queue: WaitingQueueModel?
    let context: HubMockContext
    let now: Date
    let flags: (ColumnRow) -> RowFlags
    /// What one conversation's ⚠ says.
    let conflict: (ColumnRow) -> String?
    let focusedSession: String?
    let reveal: () -> Void
    let filterNote: AnyView?
    @AppStorage("hub.noSessionShown", store: Preferences.sharedDefaults) private var noneShown = false
    /// Where everything is drawn: read when something is dragged, so a place that changes
    /// draws nothing again.
    @State private var places = HubPlaces()
    @State private var landing: HubLanding?
    @ObservedObject private var board = HubDragBoard.shared

    /// The groups a hand can move: an invented one writes no order (U4).
    private var movable: [ProjectColumn.Group] { list.groups.filter { !Samples.isSample($0.row.primary.id) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(list.groups) { group in
                let place = movable.firstIndex { $0.id == group.id }
                HubProjectGroup(group: group, flags: flags(group.row), actions: actions, queue: queue, context: context, now: now,
                                moves: (place.map { $0 > 0 } ?? false, place.map { $0 < movable.count - 1 } ?? false),
                                conflict: conflict, focusedSession: focusedSession, measured: board.carrying)
                    .hubFrame("g:" + group.id, board.carrying)
                    .padding(.bottom, 3)
            }
            // Made here, or with a team: a heading of its own though nothing runs in it yet.
            ForEach(list.standing) { entry in
                HubHeading(ref: entry.ref, name: context.name(entry), group: nil, context: context, actions: actions, now: now).equatable()
                    .padding(.bottom, 3)
            }
            ForEach(list.unchecked) { entry in
                HubHeading(ref: entry.ref, name: context.name(entry), group: nil, context: context, actions: actions, now: now).equatable()
                    .padding(.bottom, 3)
            }
            // A machine not asked yet, as at launch: one line, not a heading for each of its folders (item 45).
            if !list.checking.isEmpty { HubCheckingRow(entries: list.checking) }
            // A team its machine keeps for a project no longer here: forgotten from the app, not a terminal (item 57).
            ForEach(list.loose) { loose in HubLooseTeamRow(loose: loose) { context.forget(loose) } }
            if let filterNote { filterNote }
            if list.hiddenCount > 0 {
                HubMockHiddenRow(list: list, context: context, actions: actions, reveal: reveal)
            }
            // The margins of the mock's blocks are the larger of the two, not their sum.
            if !list.noSession.isEmpty { foot.padding(.top, list.hiddenCount > 0 ? 8 : 5) } else if list.hiddenCount > 0 { Color.clear.frame(height: 6) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .coordinateSpace(name: Self.space)
        .onPreferenceChange(HubFrames.self) { places.frames = $0 }
        .overlay(alignment: .topLeading) { landingLine }
        .onDrop(of: HubDragged.types, delegate: HubListDrop(list: list, movable: movable, directors: context.directors, places: places,
                                                           dragged: Binding(get: { HubDragBoard.shared.dragged }, set: { HubDragBoard.shared.dragged = $0 }), landing: $landing, actions: actions))
        // A drag let go elsewhere (a terminal, another window) ends with no word here.
        .onChange(of: list.groups.map(\.id)) {
            landing = nil
            // A card describes what was under the pointer.
            Tooltip.hide()
        }
    }

    /// `.nosess` and `.ph.none`: the projects with no living session.
    private var foot: some View {
        VStack(alignment: .leading, spacing: 0) {
        HubNoSessionRow(count: list.noSession.count, open: noneShown) { noneShown.toggle() }
        if noneShown {
            ForEach(list.noSession) { entry in
                HubHeading(ref: entry.ref, name: context.name(entry), group: nil, isNone: true, context: context, actions: actions, now: now).equatable()
            }
        }
        }
    }

    @ViewBuilder private var landingLine: some View {
        if let landing {
            Rectangle().fill(HubPalette.accent).frame(height: 2)
                .padding(.leading, landing.indent)
                .offset(y: landing.y - 1)
                .allowsHitTesting(false)
                .drawn("landing")
        }
    }
}

extension ProjectList.Entry {
    var ref: HubProjectRef { HubProjectRef(root: path, host: host) }
}

/// What a hand carries in the column: a project by its heading, or a conversation by its line.
enum HubDragged: Equatable {
    case project(String)
    case line(String, project: String)

    /// Ours, so that a file or a text from elsewhere is never read as a move. Its data
    /// is for the drop here alone; what a terminal types is the mention's own text.
    static let type = UTType(exportedAs: "com.lampboard.column-row", conformingTo: .data)
    static let types: [UTType] = [type]

    /// Marks a provider as a drag of the column's.
    ///
    /// A provider of this type alone starts no drag: the type is declared nowhere the
    /// system looks, and a project of several conversations could not be moved at all
    /// (2.6.0). So it carries plain data too, which no terminal takes as text.
    static func mark(_ provider: NSItemProvider, _ id: String) -> NSItemProvider {
        let data = Data(id.utf8)
        if provider.registeredTypeIdentifiers.isEmpty {
            provider.registerDataRepresentation(forTypeIdentifier: UTType.data.identifier, visibility: .all) { done in
                done(data, nil)
                return nil
            }
        }
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { done in
            done(data, nil)
            return nil
        }
        return provider
    }
}

/// The frames of the groups and the lines, kept without drawing anything again.
final class HubPlaces {
    var frames: [String: CGRect] = [:]
}

/// What is being carried now: set as a drag begins on a heading or a line.
@MainActor
final class HubDragBoard: ObservableObject {
    static let shared = HubDragBoard()
    @Published private(set) var carrying = false
    var dragged: HubDragged? { didSet { if carrying != (dragged != nil) { carrying = dragged != nil } } }
}

/// Where it would land, as drawn.
struct HubLanding: Equatable {
    /// The gap: before the one at this place, or after the last.
    let gap: Int
    let y: CGFloat
    let indent: CGFloat
}

/// One place takes every drop of the column, so that there is no line or gap of it
/// where a project or a conversation cannot be let go.
struct HubListDrop: DropDelegate {
    let list: ProjectColumn.List
    let movable: [ProjectColumn.Group]
    let directors: Set<String>
    let places: HubPlaces
    private var frames: [String: CGRect] { places.frames }
    @Binding var dragged: HubDragged?
    @Binding var landing: HubLanding?
    let actions: RowActions

    func validateDrop(info: DropInfo) -> Bool { dragged != nil && info.hasItemsConforming(to: HubDragged.types) }
    func dropEntered(info: DropInfo) { landing = place(info.location.y) }
    func dropExited(info: DropInfo) { landing = nil }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        landing = place(info.location.y)
        return DropProposal(operation: landing == nil ? .forbidden : .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        defer { dragged = nil; landing = nil }
        guard let dragged, let landing = place(info.location.y) else { return false }
        switch dragged {
        case .project(let id):
            guard let row = movable.first(where: { $0.id == id })?.row else { return false }
            let anchor = landing.gap < movable.count ? movable[landing.gap].row.workspace.key : nil
            actions.placeBefore(row, anchor, movable.last?.row.workspace.key)
            // A project of one conversation was dragged as it: the leave to ask it is taken back.
            actions.mentionMoved(row.primary.id)
            Diagnostics.log("column: project \(row.workspace.name) put before \(anchor ?? "nothing")")
        case .line(let id, let project):
            guard let group = movable.first(where: { $0.id == project }), let from = group.lines.firstIndex(where: { $0.id == id }) else { return false }
            let target = group.lines[landing.gap > from ? landing.gap - 1 : landing.gap]
            guard let by = HubRows.offset(of: id, toPlaceOf: target.id, stored: group.row.members.map(\.id)) else { return false }
            actions.moveSession(group.row, group.lines[from], by)
            actions.mentionMoved(id)
            Diagnostics.log("column: \(id.prefix(8)) moved from \(from) to \(landing.gap)")
        }
        return true
    }

    private func place(_ y: CGFloat) -> HubLanding? {
        switch dragged {
        case .project(let id)?:
            let boxes = movable.compactMap { frames["g:" + $0.id] }
            guard boxes.count == movable.count, let from = movable.firstIndex(where: { $0.id == id }),
                  let gap = HubRows.gap(at: y, among: boxes.map { ($0.minY, $0.maxY) }, from: from) else { return nil }
            return HubLanding(gap: gap, y: gap < boxes.count ? boxes[gap].minY - 1.5 : boxes[boxes.count - 1].maxY + 1.5, indent: 0)
        case .line(let id, let project)?:
            guard let group = movable.first(where: { $0.id == project }), let from = group.lines.firstIndex(where: { $0.id == id }) else { return nil }
            let boxes = group.lines.compactMap { frames["l:" + $0.id] }
            guard boxes.count == group.lines.count, let first = boxes.first, let last = boxes.last, y > first.minY - 8, y < last.maxY + 8,
                  let gap = HubRows.gap(at: y, among: boxes.map { ($0.minY, $0.maxY) }, from: from) else { return nil }
            // The director's line is not moved, and nothing goes above it.
            let held = directors.contains(group.lines[0].id)
            guard !directors.contains(id), !held || gap > 0 else { return nil }
            return HubLanding(gap: gap, y: gap < boxes.count ? boxes[gap].minY : last.maxY, indent: 21)
        case nil: return nil
        }
    }
}

/// The projects of machines not asked yet: being checked, then each where it belongs (item 45).
struct HubCheckingRow: View {
    let entries: [ProjectList.Entry]

    static func text(_ entries: [ProjectList.Entry]) -> String {
        var hosts: [String] = []
        for entry in entries { if let host = entry.host, !hosts.contains(host) { hosts.append(host) } }
        return "Checking \(hosts.joined(separator: " and "))… · \(entries.count)"
    }

    var body: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini).scaleEffect(0.8).frame(width: 11, height: 11)
            Text(Self.text(entries)).css(11.5)
            Spacer(minLength: 0)
        }
        .foregroundStyle(HubPalette.faint)
        .padding(.leading, 4).padding(.trailing, 8).padding(.vertical, 6)
        .tooltip("Their machine has not answered yet since LampBoard started: each project takes its place once it does.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.text(entries)).accessibilityIdentifier("hub.column.checking")
    }
}

/// `.nosess`: how many projects have no living session; a click lists them.
struct HubNoSessionRow: View {
    let count: Int
    let open: Bool
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(HubPalette.line).frame(height: 1)
            HStack(spacing: 6) {
                MockChevron(open: open).scaleEffect(11 / 14).frame(width: 11, height: 11)
                Text("No session · \(count)").css(11.5)
                Spacer(minLength: 0)
            }
            .padding(.leading, 4).padding(.trailing, 8).padding(.vertical, 6)
        }
        .foregroundStyle(hovering ? HubPalette.muted : HubPalette.faint)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: toggle)
        .tooltip("Projects where no session runs. Click to " + (open ? "fold them." : "list them."))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("No session, \(count) projects")
        .accessibilityValue(open ? "expanded" : "collapsed")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggle() }
        .accessibilityIdentifier("hub.nosession")
    }
}

/// `.hiddenrow`: the hidden projects, with a session or without, which light up if one asks.
struct HubMockHiddenRow: View {
    let list: ProjectColumn.List
    let context: HubMockContext
    let actions: RowActions
    let reveal: () -> Void
    @State private var hovering = false

    private var asks: HiddenSummary? { list.hidden.flatMap { $0.needsAttention ? $0 : nil } }

    var body: some View {
        let n = list.hiddenCount
        HStack(spacing: 8) {
            // «Lights up if one asks»: its lamp, only then.
            if let asks { MockLamp(status: asks.status, blinks: true).drawn("hidden:\(asks.status.rawValue)") }
            Text("\(n) hidden project\(n == 1 ? "" : "s") · lights up if one asks").css(12).foregroundStyle(HubPalette.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(hovering ? Color.white.opacity(0.035) : .clear))
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { show() }
        .contextMenu {
            ForEach(list.hiddenRows) { row in
                Menu(HubRows.name(row)) {
                    Button("Show in the column") { actions.toggleHidden(row) }
                    Divider()
                    context.projectMenu(row.hubRef, row, (false, false))
                }
            }
            ForEach(list.hiddenEmpty) { entry in
                Menu(context.name(entry)) { context.projectMenu(entry.ref, nil, (false, false)) }
            }
        }
        .tooltip((["Hidden projects: \((list.hiddenRows.map(HubRows.name) + list.hiddenEmpty.map(context.name)).joined(separator: ", "))"]
            + (asks.map { ["One of them: \($0.status.label)."] } ?? [])
            + ["Its items stay in the Inbox. Click to bring them all back into the column."]).joined(separator: "\n"))
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("hub.hidden")
    }

    private func show() {
        if !list.hiddenRows.isEmpty { reveal() } else { context.showHidden(list.hiddenEmpty) }
    }
}

/// A team its machine keeps for a project that is in no line of the column: what it is, and «Forget».
struct HubLooseTeamRow: View {
    let loose: ProjectColumn.LooseTeam
    let forget: () -> Void

    static func text(_ loose: ProjectColumn.LooseTeam) -> String { "Team of \(loose.project) on \(loose.host), not in Projects" }

    var body: some View {
        HStack(spacing: 6) {
            Text(Self.text(loose)).css(11.5).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Button("Forget", action: forget).buttonStyle(.borderless).font(.system(size: 11.5))
                .tooltip("Stops its team on \(loose.host) and forgets it there, with its open items. Its folder stays.")
                .accessibilityIdentifier("hub.column.loose.forget")
        }
        .foregroundStyle(HubPalette.faint)
        .padding(.leading, 4).padding(.trailing, 8).padding(.vertical, 4)
        .accessibilityElement(children: .contain).accessibilityIdentifier("hub.column.loose")
    }
}
