import AppKit
import LampBoardCore
import SwiftUI

/// A project of the wide panel (D195): the same logic as the Hub's column, at the
/// panel's own measures. Its heading, 22 points, says what is the project's; under it
/// every conversation that is not silent keeps its two-line row, and the silent ones,
/// behind the chevron, are slim rows of 20.
struct PanelGroup: View {
    let group: ProjectColumn.Group
    let now: Date
    let flags: RowFlags
    /// The same, of one conversation: its conflict, its focus.
    let lineFlags: (ColumnRow) -> RowFlags
    let actions: RowActions
    let drag: RowDragState?
    let memberDrag: (RowSession, Int) -> RowDragState?
    let queue: WaitingQueueModel?

    private var row: ColumnRow { group.row }
    private var director: String? { row.sessions.first { actions.directors().contains($0.id) }?.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                PanelHeading(group: group, project: project, now: now, flags: flags, actions: actions, drag: drag, mark: RowDragMark(drag)).equatable()
                // An ask of one that is folded, if there is ever one, is never out of sight.
                if let queue, !folded.isEmpty { InlineAskView(queue: queue, sessionIds: folded) }
            }
            .overlay { if let queue, !folded.isEmpty { SelectionRing(queue: queue, sessionIds: Set(folded)) } }
            if !group.lines.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(group.lines.enumerated()), id: \.element.id) { index, member in line(member, at: index) }
                }
                .padding(.leading, 9)
                .overlay(alignment: .topLeading) {
                    Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1).padding(.top, 1).padding(.bottom, 3).offset(x: 8).allowsHitTesting(false)
                }
            }
        }
        // The whole project follows the pointer, and steps aside, animated, when another is dragged past it.
        .offset(y: drag?.offset ?? 0)
        .zIndex(drag?.isDragged == true ? 1 : 0)
        .shadow(color: .black.opacity(drag?.isDragged == true ? 0.35 : 0), radius: drag?.isDragged == true ? 6 : 0, y: 2)
        .animation(drag?.isDragged == true ? nil : .easeOut(duration: 0.12), value: drag?.offset ?? 0)
    }

    private var project: ProjectColumn.Project {
        var project = actions.project(row)
        project.muted = flags.isMuted
        return project
    }

    private var folded: [String] { group.folded.map(\.id) }

    @ViewBuilder private func line(_ member: RowSession, at index: Int) -> some View {
        let card = ColumnRow(id: member.id, workspace: member.session.workspace, sessions: [member.session], alias: member.name)
        // Alone under its heading, its grip moves the project, as its row's did.
        let drag = group.row.count == 1 ? self.drag : memberDrag(member, index)
        let moves = group.row.count > 1
        // Its time and its words move without it: said here, so that it is drawn again when they do.
        let spoken = HubProjectRow.clock(member.session) + HubProjectRow.line(member.session)
        let siblings = row.members.map(\.id) + group.lines.map(\.id) + [director ?? "", actions.menuStamp(member.session)]
        VStack(spacing: 0) {
            if ProjectColumn.isSilent(member.session) {
                SessionSubRow(member: member, now: now, actions: actions, project: row, director: director, flags: lineFlags(card), drag: drag,
                              spoken: spoken, mark: RowDragMark(drag), siblings: siblings)
                    .equatable()
            } else {
                TrafficLightRow(row: card, compact: false, now: now, flags: lineFlags(card), actions: actions, drag: drag,
                                line: PanelLine(member: member, project: row, director: director), spoken: spoken, mark: RowDragMark(drag),
                                siblings: siblings)
                    .equatable()
            }
            if let queue { InlineAskView(queue: queue, sessionIds: [member.id]) }
        }
        .overlay { if let queue { SelectionRing(queue: queue, sessionIds: [member.id]) } }
        .offset(y: moves ? drag?.offset ?? 0 : 0)
        .zIndex(moves && drag?.isDragged == true ? 1 : 0)
        .animation(drag?.isDragged == true ? nil : .easeOut(duration: 0.12), value: moves ? drag?.offset ?? 0 : 0)
    }
}

/// A row that is one conversation of a project, under its heading.
struct PanelLine {
    let member: RowSession
    let project: ColumnRow
    let director: String?
}

/// A project's heading in the panel (`.lph`). A click opens its page in the Hub, two its
/// most urgent conversation, the modifiers do what they did on the row; the chevron
/// folds; it is dragged to another place of the list, which is the Hub's too.
struct PanelHeading: View {
    let group: ProjectColumn.Group
    let project: ProjectColumn.Project
    let now: Date
    let flags: RowFlags
    let actions: RowActions
    let drag: RowDragState?
    let mark: RowDragMark
    @State private var hovering = false

    private var row: ColumnRow { group.row }
    private var isSample: Bool { Samples.isSample(row.primary.id) }
    private var isDragged: Bool { drag?.isDragged ?? false }
    private var name: String { HubRows.name(row) }

    var body: some View {
        // The panel has no team mark: it is the Hub's, and the card says who leads.
        let facts = ProjectColumn.facts(project, group: group).filter { if case .team = $0 { return false } else { return true } }
        return HStack(spacing: 4) {
            chevron.frame(width: 11)
            folder.frame(width: 13)
            HStack(spacing: 4) {
                Text(name).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(HubPalette.inkSoft)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .drawn("p.name:\(name)")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel([name, "\(row.count) live, the most urgent: \(row.status.label)",
                                         group.silent > 0 ? "\(group.silent) silent, folded" : nil].compactMap { $0 }.joined(separator: ", "))
                    // For the tests' real hands: the project by its most urgent session, as `lbhands` finds it.
                    .accessibilityIdentifier("row.\(row.primary.id.prefix(8))")
                    .accessibilityValue(group.canFold ? (group.isOpen ? "expanded" : "collapsed") : "")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { perform(isSample ? .sample : .page) }
                    .accessibilityAction(named: "Open") { actions.open(row) }
                    .accessibilityAction(named: "Move up") { if !isSample { actions.move(row, -1) } }
                    .accessibilityAction(named: "Move down") { if !isSample { actions.move(row, 1) } }
                    .accessibilityAction(named: "Show in Finder") { if !isSample { actions.revealInFinder(row) } }
                HStack(spacing: 6) {
                    ForEach(Array(facts.enumerated()), id: \.offset) { HubFact(fact: $0.element, size: 10, gap: 2, ring: 7) }
                }
                // The panel's own second ink: its material is lighter than the mock's.
                .foregroundStyle(StatusPalette.timeColor).fixedSize()
            }
            // The heading is its own handle: a click goes through it, a drag moves the project.
            .overlay { handle }
        }
        .padding(.leading, 2).padding(.trailing, 4)
        .frame(height: Layout.headingHeight)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(isDragged ? 0.18 : hovering ? 0.05 : 0.045)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu { PanelRowMenu(row: row, flags: flags, compact: false, actions: actions) }
        .tooltip(later: { ProjectColumn.card(name: name, project, group: group, now: now) })
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("panel.project.\(row.workspace.name)")
    }

    @ViewBuilder private var chevron: some View {
        if group.canFold, !isSample {
            Button { actions.toggleExpansion(row) } label: {
                MockChevron(open: group.isOpen).scaleEffect(9 / 14).foregroundStyle(StatusPalette.timeColor)
                    .frame(width: 11, height: Layout.headingHeight).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tooltip(group.isOpen ? "Fold the silent ones" : "Show the silent ones")
            .accessibilityLabel(group.isOpen ? "Fold the silent ones" : "Show the silent ones")
            .accessibilityIdentifier("panel.project.twisty.\(row.workspace.name)")
        } else {
            Color.clear
        }
    }

    /// The folder; on hover, a way to it on this Mac.
    @ViewBuilder private var folder: some View {
        let glyph = MockFolder(size: 11).foregroundStyle(StatusPalette.timeColor)
        if hovering, !row.workspace.isRemote, !isSample {
            Button { actions.revealInFinder(row) } label: { glyph.contentShape(Rectangle()) }
                .buttonStyle(.plain).tooltip("Show in Finder").accessibilityLabel("Show in Finder")
        } else {
            glyph.accessibilityHidden(true)
        }
    }

    private var handle: some View {
        PanelHeadingHandle(onClick: { clicks, keys in
            perform(HubRows.click(clicks: clicks, command: keys.contains(.command), option: keys.contains(.option),
                                  shift: keys.contains(.shift), isSample: isSample, isRemote: row.workspace.isRemote))
        }, onChanged: isSample ? nil : drag?.onChanged, onEnded: isSample ? nil : drag?.onEnded)
    }

    private func perform(_ click: HubRows.Click) {
        Diagnostics.log("panel: \(row.workspace.name) \(click.rawValue)")
        HubHeading.lastClick = row.workspace.name + " panel " + click.rawValue
        switch click {
        case .sample, .open: actions.open(row)
        case .openInHub: actions.openPlancia(row)
        case .peek: actions.peek(row)
        case .folder: actions.revealInFinder(row)
        case .page: actions.openProject(row)
        }
    }
}

extension PanelHeading: Equatable {
    nonisolated static func == (a: PanelHeading, b: PanelHeading) -> Bool {
        a.group == b.group && a.project == b.project && a.now == b.now && a.flags == b.flags && a.mark == b.mark
    }
}

/// What a hand does on a heading of the panel: an AppKit view, because a SwiftUI gesture
/// there moves the panel instead of the row (`DragHandle`). Pressed and let go where it
/// was it is a click, with its count and its keys; carried, it moves the project.
struct PanelHeadingHandle: NSViewRepresentable {
    let onClick: (Int, NSEvent.ModifierFlags) -> Void
    let onChanged: ((CGFloat) -> Void)?
    let onEnded: (() -> Void)?

    func makeNSView(context: Context) -> HandleView { HandleView() }

    func updateNSView(_ view: HandleView, context: Context) {
        view.onClick = onClick
        view.onChanged = onChanged
        view.onEnded = onEnded
    }

    final class HandleView: NSView {
        var onClick: ((Int, NSEvent.ModifierFlags) -> Void)?
        var onChanged: ((CGFloat) -> Void)?
        var onEnded: (() -> Void)?
        private var origin: NSPoint?
        private var carried = false
        private var pending: DispatchWorkItem?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            origin = NSEvent.mouseLocation
            carried = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let origin, let onChanged else { return }
            let travelled = origin.y - NSEvent.mouseLocation.y
            guard carried || abs(travelled) > 4 else { return }
            carried = true
            onChanged(travelled)
        }

        /// What carrying it this far down does, for the tests: the pointer is the hand's.
        func carried(by travelled: CGFloat) {
            for step in 1...4 { onChanged?(travelled * CGFloat(step) / 4) }
            onEnded?()
        }

        override func mouseUp(with event: NSEvent) {
            origin = nil
            if carried { onEnded?(); return }
            pending?.cancel()
            let clicks = event.clickCount, keys = event.modifierFlags
            // Under the menu bar's icon the page taking the keys puts the panel away, and
            // the second click of two would land on whatever is under it: the first waits.
            guard clicks == 1, window?.level == .popUpMenu, keys.isDisjoint(with: [.command, .option, .shift]) else {
                onClick?(clicks, keys)
                return
            }
            let work = DispatchWorkItem { [weak self] in self?.onClick?(1, keys) }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
        }
    }
}
