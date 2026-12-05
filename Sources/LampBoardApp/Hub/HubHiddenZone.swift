import LampBoardCore
import LampBoardMacSource
import SwiftUI

/// The zone «Hidden» at the foot of the Hub's column, below «No session» (the person's decision,
/// 5 December 2026): closed by default, its header says only a count; opened, each hidden project
/// is drawn as any other, its sessions running. «Show» in a project's menu brings it back, and so
/// does dragging its heading up out of the zone.
extension HubColumnList {

    /// `Workspace.key`s of the hidden projects whose Inbox has something for the person.
    private var inboxWaiting: Set<String> {
        let refs = list.hiddenRows.map(\.hubRef) + list.hiddenEmpty.map(\.ref)
        return Set(refs.filter { ref in
            let project = context.project(ref)
            return project.needsYou > 0 || project.broken > 0
        }.map { Workspace(path: $0.root, host: $0.host).key })
    }

    @ViewBuilder var hiddenZone: some View {
        let zone = list.hiddenZone(waiting: inboxWaiting)
        let names: [String] = list.hiddenRows.map(HubRows.name) + list.hiddenEmpty.map(context.name)
        let asks: HiddenSummary? = list.hidden?.needsAttention == true ? list.hidden : nil
        VStack(alignment: .leading, spacing: 0) {
            HubHiddenHeader(zone: zone, asks: asks, names: names, open: hiddenShown) { hiddenShown.toggle() }
            if hiddenShown {
                ForEach(list.hiddenGroups) { group in
                    HubProjectGroup(group: group, flags: flags(group.row), actions: actions, queue: queue, context: context, now: now,
                                    moves: (false, false), conflict: conflict, focusedSession: focusedSession, measured: board.carrying)
                        .padding(.bottom, 3)
                }
                ForEach(list.hiddenEmpty) { entry in
                    HubHeading(ref: entry.ref, name: context.name(entry), group: nil, isNone: true, context: context, actions: actions, now: now,
                               onDragged: { HubDragBoard.shared.dragged = .project(entry.workspaceKey) }).equatable()
                }
            }
        }
        .hubFrame(HubHiddenZoneDrop.frame, board.carrying)
    }

    /// A hidden project let go above the zone: shown again, and put where it was let go.
    func showDragged(_ key: String, before anchor: String?) {
        if let row = list.hiddenRows.first(where: { $0.workspace.key == key }) {
            actions.toggleHidden(row)
            actions.placeBefore(row, anchor, movable.last?.row.workspace.key)
            Diagnostics.log("column: hidden project \(row.workspace.name) shown again before \(anchor ?? "nothing")")
        } else if let entry = list.hiddenEmpty.first(where: { $0.workspaceKey == key }) {
            context.showHidden([entry])
        }
    }
}

/// Where a hidden project dragged up out of the zone lands among the projects of the main part.
enum HubHiddenZoneDrop {
    static let frame = "zone:hidden"

    /// Above the zone, the gap nearest the pointer; in the zone or under it, nowhere.
    static func landing(y: CGFloat, boxes: [CGRect], zone: CGRect?) -> HubLanding? {
        guard let zone, y < zone.minY - 2 else { return nil }
        guard let last = boxes.last else { return HubLanding(gap: 0, y: max(zone.minY - 3, 0), indent: 0) }
        let gap = boxes.firstIndex { y < $0.midY } ?? boxes.count
        return HubLanding(gap: gap, y: gap < boxes.count ? boxes[gap].minY - 1.5 : last.maxY + 1.5, indent: 0)
    }
}

/// The zone's header: a chevron, «Hidden · 1 waiting» or «Hidden · 3», and a lamp only when one asks.
struct HubHiddenHeader: View {
    let zone: ProjectColumn.HiddenZone
    let asks: HiddenSummary?
    let names: [String]
    let open: Bool
    let toggle: () -> Void
    @State private var hovering = false

    /// Its card: which projects, the one that asks, and what a click and Show do.
    private var card: String {
        var lines: [String] = ["Hidden projects: " + names.joined(separator: ", ")]
        if let asks { lines.append("One of them: " + asks.status.label + ".") }
        lines.append("They stay here whatever their agents do, and their sessions keep running.")
        let click: String = open ? "Click to fold them." : "Click to list them."
        lines.append(click + " Show, in a project's menu, brings it back.")
        return lines.joined(separator: "\n")
    }

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(HubPalette.line).frame(height: 1)
            HStack(spacing: 6) {
                MockChevron(open: open).scaleEffect(11 / 14).frame(width: 11, height: 11)
                Text(zone.header).css(11.5).drawn("zone:" + zone.header)
                if let asks { MockLamp(status: asks.status, blinks: false).scaleEffect(0.8).drawn("hidden:\(asks.status.rawValue)") }
                Spacer(minLength: 0)
            }
            .padding(.leading, 4).padding(.trailing, 8).padding(.vertical, 6)
        }
        .foregroundStyle(hovering ? HubPalette.muted : HubPalette.faint)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: toggle)
        .tooltip(card)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(zone.header)
        .accessibilityValue(open ? "expanded" : "collapsed")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggle() }
        .accessibilityIdentifier("hub.hidden")
    }
}
