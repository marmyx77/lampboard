import AppKit
import LampBoardCore
import LampBoardMacSource
import SwiftUI

/// A project's heading (`.ph`, 28 points; `.ph.none`, 25): what is true of the project
/// and of no one conversation. A click opens its page, two its most urgent
/// conversation, the panel row's modifiers do what they did; it is dragged to another
/// place in the list, or, with one conversation, into a terminal to ask it.
struct HubHeading: View {
    let ref: HubProjectRef
    let name: String
    /// Its conversations; `nil` for a project with none.
    let group: ProjectColumn.Group?
    /// Under «No session»: dim, with no fill.
    var isNone = false
    let project: ProjectColumn.Project
    /// Kept in Projects, not only seen; its page is at the centre.
    let isAttached: Bool
    let isOpenAtCentre: Bool
    let pageAtCentre: Bool
    let context: HubMockContext
    let actions: RowActions
    let now: Date
    /// Its alerts are off; a sample; where it can be moved.
    var flags: RowFlags?
    var moves: (up: Bool, down: Bool) = (false, false)
    /// A drag began on it.
    var onDragged: (() -> Void)?
    @Environment(\.hubSelection) private var hubSelection
    @State private var hovering = false
    /// The pointer on «…»: its menu is written again as it is reached.
    @State private var reaching = false

    /// The last gesture on a heading, for the tests' report.
    static var lastClick: String?

    private var row: ColumnRow? { group?.row }
    private var isSample: Bool { row.map { Samples.isSample($0.primary.id) } ?? false }
    private var key: String { Workspace(path: ref.root, host: ref.host).key }

    /// Its page is at the centre; or the conversation there is one of the folded ones.
    private var selected: Bool {
        isOpenAtCentre
            || (!pageAtCentre && group?.folded.contains { $0.id == hubSelection } == true)
    }

    var body: some View {
        HStack(spacing: 5) {
            chevron.frame(width: 14, height: 22).drawn("h.chevron:\(name)")
            folder.drawn("h.folder:\(name)").frame(width: 15)
            HStack(spacing: 5) {
                Text(name).css(12, isNone ? .regular : .semibold).truncationMode(.tail)
                    .foregroundStyle(nameColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .drawn("h.name:\(name)")
                    .modifier(HubHeadingSpoken(label: sentence(project), value: group?.canFold == true ? (group?.isOpen == true ? "expanded" : "collapsed") : "",
                                               id: row.map { "row.\($0.primary.id.prefix(8))" } ?? "row.none.\(ref.name)",
                                               open: { perform(isSample ? .sample : .page) }, actions: spoken))
                HubHeadingFacts(facts: ProjectColumn.facts(project, group: group)) { hoverButtons }
            }
        }
        .padding(.leading, 5).padding(.trailing, 9)
        .frame(height: isNone ? 25 : 28)
        .background(RoundedRectangle(cornerRadius: 7).fill(fill))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(selected ? HubPalette.line2 : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture(perform: activate)
        .onHover { hovering = $0 }
        .modifier(MentionDrag(provide: onDragged == nil || isSample ? nil : { provide() }))
        .contextMenu { menu }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.project.\(ref.name)")
        .tooltip(later: { ProjectColumn.card(name: name, project, group: group, now: now) })
    }

    private var fill: Color {
        if selected { return HubPalette.soft }
        if isNone { return hovering ? Color.white.opacity(0.04) : .clear }
        return Color.white.opacity(hovering ? 0.06 : 0.03)
    }

    private var nameColor: Color {
        if isNone { return hovering ? HubPalette.muted : HubPalette.faint }
        return selected || hovering ? HubPalette.ink : HubPalette.inkSoft
    }

    @ViewBuilder private var chevron: some View {
        if let group, group.canFold, !isSample {
            Button { actions.toggleExpansion(group.row) } label: {
                MockChevron(open: group.isOpen).scaleEffect(11 / 14).foregroundStyle(HubPalette.faint)
                    .frame(width: 14, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tooltip(group.isOpen ? "Fold the silent ones" : "Show the silent ones")
            .accessibilityLabel(group.isOpen ? "Fold the silent ones" : "Show the silent ones")
            .accessibilityIdentifier("hub.project.twisty.\(ref.name)")
        } else {
            Color.clear
        }
    }

    /// The mock's folder; on hover, filled when the project is kept in Projects, and a
    /// way to its folder on this Mac.
    @ViewBuilder private var folder: some View {
        let kept = isAttached
        let glyph = MockFolder(filled: hovering && kept).foregroundStyle(HubPalette.faint).opacity(isNone ? 0.6 : 1)
        if hovering, ref.host == nil, !isSample {
            Button { FinderReveal.open(ref.root) } label: { glyph.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .tooltip("Show in Finder" + (kept ? " · kept in Projects" : ""))
                .accessibilityLabel("Show in Finder").accessibilityIdentifier("hub.project.folder.\(ref.name)")
        } else {
            glyph.accessibilityHidden(true)
        }
    }

    @ViewBuilder private var hoverButtons: some View {
        if hovering, !isSample {
            Button { context.newSession(ref) } label: { Text("+").css(11).padding(.horizontal, 2).contentShape(Rectangle()).drawn("fact:plus") }
                .buttonStyle(.plain)
                .tooltip("New session here…").accessibilityLabel("New session here").accessibilityIdentifier("hub.project.new.\(ref.name)")
            Menu { menu } label: { MockDots(size: 12).padding(.horizontal, 2).opacity(hovering || reaching ? 1 : 0).drawn("fact:dots") }
                .onHover { reaching = $0 }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Menu").accessibilityIdentifier("hub.project.menu.\(ref.name)")
        }
    }

    @ViewBuilder private var menu: some View {
        if isSample, let row, let flags {
            PanelRowMenu(row: row, flags: flags, compact: false, actions: actions)
        } else {
            context.projectMenu(ref, row, moves)
        }
    }

    // MARK: - Gestures

    /// A project of one conversation is dragged as that conversation, for a terminal to
    /// ask it; a heading of several names nobody (`SessionMention.target`).
    private func provide() -> NSItemProvider {
        onDragged?()
        guard let row, SessionMention.target(of: row) != nil, let mention = actions.mention else {
            return HubDragged.mark(NSItemProvider(), key)
        }
        return HubDragged.mark(mention(row), key)
    }

    /// The panel row's modifiers, and a double click (`HubRows.click`). The second click
    /// of two is told by the event: waiting to know would slow every single one.
    private func activate() {
        let event = NSApp.currentEvent
        let keys = event?.modifierFlags ?? NSEvent.modifierFlags
        let clicks = event.map { [.leftMouseUp, .leftMouseDown].contains($0.type) ? $0.clickCount : 1 } ?? 1
        perform(HubRows.click(clicks: clicks, command: keys.contains(.command), option: keys.contains(.option),
                              shift: keys.contains(.shift), isSample: isSample, isRemote: ref.host != nil))
    }

    private func perform(_ click: HubRows.Click) {
        Diagnostics.log("column: \(ref.name) \(click.rawValue)")
        Self.lastClick = ref.name + " " + click.rawValue
        guard let row else {
            if click == .folder { FinderReveal.open(ref.root) } else { context.openProject(ref) }
            return
        }
        switch click {
        case .sample, .open: actions.open(row)
        case .openInHub: actions.openPlancia(row)
        case .peek: actions.peek(row)
        case .folder: actions.revealInFinder(row)
        case .page: context.openProject(ref)
        }
    }

    // MARK: - Spoken

    private func sentence(_ project: ProjectColumn.Project) -> String {
        guard let group else { return name + ", " + (project.cannotCheck ? "cannot check" : "no session running") + (ref.host.map { ", on \($0)" } ?? "") }
        let urgent = group.row.status
        return [name, "\(group.row.count) live, the most urgent: \(urgent.label)", group.silent > 0 ? "\(group.silent) silent, folded" : nil,
                project.stopped ? "stopped" : nil, ref.host.map { "on \($0)" }].compactMap { $0 }.joined(separator: ", ")
    }

    private var spoken: [(String, () -> Void)] {
        guard let row, !isSample else { return [] }
        return [("Open", { actions.open(row) }), ("Move up", { actions.move(row, -1) }), ("Move down", { actions.move(row, 1) }),
                ("Show in Finder", { actions.revealInFinder(row) })]
    }
}

extension HubHeading: Equatable {
    nonisolated static func == (a: HubHeading, b: HubHeading) -> Bool {
        a.ref == b.ref && a.name == b.name && a.group == b.group && a.isNone == b.isNone && a.project == b.project && a.now == b.now
            && a.isAttached == b.isAttached && a.isOpenAtCentre == b.isOpenAtCentre && a.pageAtCentre == b.pageAtCentre && a.flags == b.flags
            && a.moves.up == b.moves.up && a.moves.down == b.moves.down
    }

    /// With what the Hub knows of the project, asked once and passed as values.
    init(ref: HubProjectRef, name: String, group: ProjectColumn.Group?, isNone: Bool = false, context: HubMockContext, actions: RowActions,
         now: Date, flags: RowFlags? = nil, moves: (up: Bool, down: Bool) = (false, false), onDragged: (() -> Void)? = nil) {
        var project = context.project(ref)
        project.muted = flags?.isMuted ?? project.muted
        self.init(ref: ref, name: name, group: group, isNone: isNone, project: project, isAttached: context.isAttached(ref),
                  isOpenAtCentre: context.selectedProject == Workspace(path: ref.root, host: ref.host).key, pageAtCentre: context.selectedProject != nil, context: context, actions: actions,
                  now: now, flags: flags, moves: moves, onDragged: onDragged)
    }
}

/// What assistive hands read and do on a heading, as on the panel's row.
private struct HubHeadingSpoken: ViewModifier {
    let label: String
    let value: String
    let id: String
    let open: () -> Void
    let actions: [(String, () -> Void)]

    func body(content: Content) -> some View {
        content.accessibilityElement(children: .ignore)
            .accessibilityLabel(label).accessibilityValue(value).accessibilityIdentifier(id)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { open() }
            .accessibilityActions { ForEach(actions, id: \.0) { action in Button(action.0, action: action.1) } }
    }
}

/// `.facts`: the project's own, in the mock's order, with what a hover adds between.
struct HubHeadingFacts<Buttons: View>: View {
    let facts: [ProjectColumn.Fact]
    @ViewBuilder let buttons: () -> Buttons

    private var before: [ProjectColumn.Fact] { facts.filter { !$0.isPlace } }
    private var after: [ProjectColumn.Fact] { facts.filter { $0.isPlace } }

    var body: some View {
        HStack(spacing: 7) {
            ForEach(Array(before.enumerated()), id: \.offset) { HubFact(fact: $0.element) }
            buttons()
            ForEach(Array(after.enumerated()), id: \.offset) { HubFact(fact: $0.element) }
        }
        .foregroundStyle(HubPalette.faint).fixedSize()
    }
}

extension ProjectColumn.Fact {
    /// Where it lives and who leads it: after what a hover adds.
    var isPlace: Bool {
        switch self {
        case .team, .machine: return true
        default: return false
        }
    }
}

struct HubFact: View {
    let fact: ProjectColumn.Fact
    /// The panel's are smaller (`.lph .facts`).
    var size: CGFloat = 11
    var gap: CGFloat = 3
    var ring: CGFloat = 8

    var body: some View {
        switch fact {
        case .stopped:
            Text("STOP").css(size, size < 11 ? .bold : .semibold).foregroundStyle(Color(hub: 0xF7C2BB)).tooltip("You stopped this team").drawn("fact:stop")
        case .mark(let mark):
            HStack(spacing: gap) {
                HubDiamond(status: mark.status)
                Text("\(mark.count)").css(size).monospacedDigit().foregroundStyle(HubDiamond.ink(mark.status))
            }
            .tooltip(mark.words).drawn("fact:\(mark.status.rawValue):\(mark.count)")
        case .silent(let count):
            HStack(spacing: gap) {
                Circle().strokeBorder(Color(hub: 0x9E9E9E), lineWidth: 1.5).frame(width: ring, height: ring)
                Text("\(count)").css(size).monospacedDigit()
            }
            .tooltip("\(count) live and silent: open to see \(count > 1 ? "them" : "it")").drawn("fact:silent:\(count)")
        case .muted:
            Image(systemName: "bell.slash").font(.system(size: 9, weight: .semibold))
                .tooltip("Alerts are off for this project.").accessibilityLabel("alerts off").drawn("fact:muted")
        case .cannotCheck(let host, let since):
            Text("?").css(size, .semibold).foregroundStyle(Color(hub: 0xF7C2BB))
                .tooltip("\(host) does not answer" + (since.map { ", last heard \(RelativeTime.label(for: $0, now: Date()))" } ?? "")
                    + ": its sessions cannot be checked")
                .accessibilityLabel("cannot check \(host)").drawn("fact:cannotcheck:\(host)")
        case .team(let leader):
            MockGrid().tooltip("Org chart: \(leader) leads").accessibilityLabel("org chart, \(leader) leads").drawn("fact:team")
        case .machine(let host):
            MockMachine(letter: HubProjectRow.machine(host), inset: 0).drawn("fact:machine")
                .tooltip(host.map { "On \($0)" } ?? "This Mac").accessibilityLabel(host.map { "On \($0)" } ?? "This Mac")
        }
    }
}

/// `.mk5`: the small rotated square, in the lamp's own colour, and its number's.
struct HubDiamond: View {
    let status: SessionStatus
    var body: some View {
        RoundedRectangle(cornerRadius: 1).fill(MockLamp.color(status)).frame(width: 7, height: 7)
            .rotationEffect(.degrees(45)).padding(.horizontal, 2)
    }

    static func ink(_ status: SessionStatus) -> Color {
        switch status {
        case .failed: return Color(hub: 0xF7C2BB)
        case .awaiting: return Color(hub: 0xFFB27A)
        case .ready: return Color(hub: 0x8FE3AE)
        case .working: return Color(hub: 0xF5D27A)
        case .waiting: return Color(hub: 0xA9CCF8)
        case .idle: return HubPalette.faint
        }
    }
}
