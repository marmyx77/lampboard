import LampBoardCore
import LampBoardMacSource
import SwiftUI

/// A project of the column (`.grp`): its heading, and under it every conversation that
/// is not silent, or all of them when it is open. The asks waiting on the person sit
/// under the line they belong to, ringed while the keys are on them.
struct HubProjectGroup: View {
    let group: ProjectColumn.Group
    let flags: RowFlags
    let actions: RowActions
    let queue: WaitingQueueModel?
    let context: HubMockContext
    let now: Date
    let moves: (up: Bool, down: Bool)
    let conflict: (ColumnRow) -> String?
    let focusedSession: String?
    let measured: Bool
    @State private var gripped: (id: String, translation: CGFloat)?
    @State private var desk = RowDragDesk()

    private var row: ColumnRow { group.row }
    private var director: String? { group.row.sessions.first { context.directors.contains($0.id) }?.id }
    private var foldedIds: [String] { group.folded.map(\.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                HubHeading(ref: row.hubRef, name: HubRows.name(row), group: group, context: context, actions: actions, now: now,
                           flags: flags, moves: moves, onDragged: { HubDragBoard.shared.dragged = .project(row.id) }).equatable()
                // An ask of one that is folded, if there is ever one, is never out of sight.
                if let queue, !foldedIds.isEmpty { InlineAskView(queue: queue, sessionIds: foldedIds) }
            }
            .overlay { if let queue, !foldedIds.isEmpty { SelectionRing(queue: queue, sessionIds: Set(foldedIds)) } }
            if !group.lines.isEmpty {
                VStack(spacing: 1) {
                    ForEach(Array(group.lines.enumerated()), id: \.element.id) { index, member in line(member, at: index) }
                }
                .padding(.leading, 15)
                .overlay(alignment: .topLeading) {
                    Rectangle().fill(HubPalette.line).frame(width: 1).padding(.top, 2).padding(.bottom, 4).offset(x: 11).allowsHitTesting(false)
                }
                .padding(.top, 1)
            }
        }
    }

    private func line(_ member: RowSession, at index: Int) -> some View {
        let drag = desk.standing(member.id, grip(member, at: index))
        let card = ColumnRow(id: member.id, workspace: member.session.workspace, sessions: [member.session], alias: member.name)
        return HubConversationLine(member: member, row: row, director: director, calm: flags.isCalm, modInUse: flags.modInUse,
                                   conflict: conflict(card), isFocused: focusedSession == member.id, actions: actions, queue: queue, now: now,
                                   drag: drag, onDragged: { HubDragBoard.shared.dragged = .line(member.id, project: row.id) },
                                   says: HubProjectRow.line(member.session), clock: HubProjectRow.clock(member.session),
                                   mark: RowDragMark(drag), siblings: row.members.map(\.id) + group.lines.map(\.id) + [actions.menuStamp(member.session)])
            .equatable()
            .hubFrame("l:" + member.id, measured)
    }

    /// The grip's drag, live: the line follows the pointer and the others step aside.
    private func grip(_ member: RowSession, at index: Int) -> RowDragState? {
        let lines = group.lines
        let first = lines.first?.id == director && director != nil ? 1 : 0
        guard index >= first, lines.count - first > 1 else { return nil }
        let pitch: CGFloat = ProjectColumn.isSilent(member.session) ? 27.5 : 50
        func end(_ start: Int, _ translation: CGFloat) -> Int { min(max(start + Int((translation / pitch).rounded()), first), lines.count - 1) }
        var offset: CGFloat = 0, isDragged = false
        if let gripped, let start = lines.firstIndex(where: { $0.id == gripped.id }) {
            let target = end(start, gripped.translation)
            if gripped.id == member.id {
                isDragged = true
                offset = min(max(gripped.translation, -CGFloat(start - first) * pitch), CGFloat(lines.count - 1 - start) * pitch)
            } else if start < target, index > start, index <= target {
                offset = -pitch
            } else if start > target, index >= target, index < start {
                offset = pitch
            }
        }
        return RowDragState(offset: offset, isDragged: isDragged, onChanged: { translation in
            if gripped == nil || gripped?.id == member.id { gripped = (member.id, translation) }
        }, onEnded: {
            guard let current = gripped, current.id == member.id else { return }
            gripped = nil
            guard let start = lines.firstIndex(where: { $0.id == current.id }) else { return }
            let target = end(start, current.translation)
            guard target != start,
                  let by = HubRows.offset(of: member.id, toPlaceOf: lines[target].id, stored: row.members.map(\.id)) else { return }
            Diagnostics.log("column: \(member.id.prefix(8)) moved by its grip, \(start) to \(target)")
            actions.moveSession(row, member, by)
        })
    }
}

/// A conversation of the column (`.kids .row`; silent, `.row.slim`): its lamp, its
/// marks while they hold, the panel's card on hover, its menu, its drag.
struct HubConversationLine: View {
    let member: RowSession
    let row: ColumnRow
    var director: String?
    var calm = false
    var modInUse = false
    var conflict: String?
    var isFocused = false
    let actions: RowActions
    var queue: WaitingQueueModel?
    let now: Date
    var drag: RowDragState?
    var onDragged: () -> Void = {}
    /// Its line and its time, which move without it.
    let says: String
    let clock: String
    var mark = RowDragMark(nil)
    var siblings: [String] = []
    @Environment(\.hubSelection) private var hubSelection
    @State private var hovering = false
    /// The pointer on «…»: its menu is written again as it is reached.
    @State private var reaching = false

    private var session: SessionState { member.session }
    private var selected: Bool { hubSelection == member.id }
    private var slim: Bool { ProjectColumn.isSilent(session) }
    /// The conversation as a row of its own: what the panel's marks and card are asked of.
    private var card: ColumnRow { ColumnRow(id: member.id, workspace: session.workspace, sessions: [session], alias: member.name) }

    var body: some View {
        let card = self.card
        VStack(spacing: 0) {
            Group { if slim { slimLine } else { fullLine(card) } }
                .padding(.leading, 7).padding(.trailing, 9).padding(.vertical, slim ? 4 : 6)
                .background(RoundedRectangle(cornerRadius: 9).fill(selected ? HubPalette.soft : hovering ? Color.white.opacity(0.035) : .clear))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? HubPalette.line2 : .clear, lineWidth: 1))
                .contentShape(Rectangle())
                .onTapGesture { actions.openSession(member) }
                .onHover { hovering = $0 }
                .onDrag {
                    onDragged()
                    return HubDragged.mark(actions.mention?(card) ?? NSItemProvider(), member.id)
                }
                .contextMenu { HubConversationMenu(member: member, row: row, director: director, actions: actions) }
                .tooltip(RowSummary.of(card, now: now, revealable: false, place: .hubConversation))
                .accessibilityElement(children: .combine)
                .accessibilityLabel([member.name, session.status.label, says,
                                     session.context.map { "context " + $0.label }].compactMap { $0 }.joined(separator: ", "))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { actions.openSession(member) }
                .accessibilityAction(named: "Move up") { if let by = step(-1) { actions.moveSession(row, member, by) } }
                .accessibilityAction(named: "Move down") { if let by = step(1) { actions.moveSession(row, member, by) } }
                .accessibilityIdentifier("sub.\(member.id.prefix(8))")
            if let queue { InlineAskView(queue: queue, sessionIds: [member.id]) }
        }
        .overlay { if let queue { SelectionRing(queue: queue, sessionIds: [member.id]) } }
        .offset(y: drag?.offset ?? 0)
        .zIndex(drag?.isDragged == true ? 1 : 0)
        .animation(drag?.isDragged == true ? nil : .easeOut(duration: 0.12), value: drag?.offset ?? 0)
    }

    private func step(_ by: Int) -> Int? {
        HubRows.offset(of: member.id, step: by, stored: row.members.map(\.id), director: director)
    }

    private func fullLine(_ card: ColumnRow) -> some View {
        HStack(alignment: .top, spacing: 8) {
            MockLamp(status: session.status, blinks: !calm, style: card.lampStyle(now: now, modInUse: modInUse), listening: card.listeners > 0)
                .padding(.top, 3).frame(width: 16, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .top, spacing: 8) {
                    HStack(spacing: 0) {
                        Text(member.name).css(12.5, .medium).truncationMode(.tail).drawn("l.name:\(member.name)")
                        marks(card)
                        dots
                    }
                    .frame(height: Self.nameBox, alignment: .top)
                    Spacer(minLength: 0)
                    HubLineTime(session: session, clock: clock)
                }
                HStack(spacing: 4) {
                    Text(says).css(12).foregroundStyle(HubPalette.muted).truncationMode(.tail).drawn("l.sub:\(member.name)")
                    grip
                }
            }
        }
    }

    private var slimLine: some View {
        HStack(alignment: .center, spacing: 8) {
            MockLamp(status: session.status, size: 10, ring: 1.5).padding(.horizontal, 1).frame(width: 16, alignment: .leading)
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    Text(member.name).css(12, .medium).truncationMode(.tail).foregroundStyle(HubPalette.muted).drawn("l.name:\(member.name)")
                    marks(card)
                    dots
                }
                .frame(height: Self.slimBox, alignment: .top)
                Spacer(minLength: 0)
                grip
                HubLineTime(session: session, clock: clock)
            }
        }
    }

    /// The name's line: made taller by the hidden «…» beside it, as the mock's is.
    private static let nameBox: CGFloat = 19.19
    private static let slimBox: CGFloat = 18.47

    /// The grip in its agent's colour: on hover, and always when the agent is not Claude Code.
    @ViewBuilder private var grip: some View {
        if hovering || drag?.isDragged == true || session.harness != .claudeCode {
            Spacer(minLength: 0)
            HubGrip(harness: session.harness, bright: false, drag: drag, id: String(member.id.prefix(8)))
        }
    }

    /// `.rowmore`: its menu, on hover; beside marks its place is the name's until then.
    @ViewBuilder private var dots: some View {
        if hovering || !marked {
            Menu { HubConversationMenu(member: member, row: row, director: director, actions: actions) } label: { MockDots() }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .foregroundStyle(HubPalette.faint).padding(.leading, 4).padding(.horizontal, 2)
                .opacity(hovering || reaching ? 1 : 0)
                .onHover { reaching = $0 }
                .accessibilityLabel("Menu").accessibilityIdentifier("sub.menu.\(member.id.prefix(8))")
        }
    }

    private var cacheMinutes: Int? { session.status.isWaitingOnPerson ? CacheClock.minutesLeft(session.context, now: now) : nil }

    private var marked: Bool {
        session.activeSubagents > 0 || cacheMinutes != nil || isFocused || card.unreadBadge != nil || conflict != nil
    }

    /// The marks the panel's row shows while their condition holds, each with its words
    /// on hover, in the mock's small faint type: a conversation's own, on its line.
    @ViewBuilder private func marks(_ card: ColumnRow) -> some View {
        if session.activeSubagents > 0 { MockMark(text: "×\(session.activeSubagents)", words: "\(session.activeSubagents) sub-agents at work") }
        if let minutes = cacheMinutes {
            MockMark(text: "⟳\(minutes)m", words: "The prompt cache stays warm \(minutes) more minutes: an answer now rereads this conversation cheaply")
        }
        if let conflict { MockMark(symbol: "exclamationmark.triangle.fill", color: HubPalette.red, words: conflict) }
        if isFocused {
            MockMark(symbol: "pin.fill", color: Color(hub: 0x40C7B8), words: "In focus: the other sessions' notifications wait until you take it off")
        }
        if let unread = card.unreadBadge {
            MockMark(text: unread, color: Color(hub: 0x40C7B8), words: "\(unread.dropFirst()) answers since you last looked")
        }
    }
}

/// Drawn again only when something of it changed: every hook of any session draws the
/// column, and a column of forty lines is thirty-nine that did not change.
extension HubConversationLine: Equatable {
    nonisolated static func == (a: HubConversationLine, b: HubConversationLine) -> Bool {
        a.member == b.member && a.says == b.says && a.clock == b.clock && a.director == b.director && a.calm == b.calm
            && a.modInUse == b.modInUse && a.conflict == b.conflict && a.isFocused == b.isFocused && a.now == b.now
            && a.mark == b.mark && a.siblings == b.siblings
    }
}

/// `.tm` of a line: the panel's ring with the model's letter where the mock writes the
/// figure, then the time. The machine is its heading's.
struct HubLineTime: View {
    let session: SessionState
    let clock: String

    var body: some View {
        HStack(spacing: 0) {
            if HubRows.showsRing(session) {
                HubContextRing(session: session)
                Text(" · ").css(11)
            }
            Text(clock).css(11).monospacedDigit()
        }
        .foregroundStyle(HubPalette.faint).fixedSize()
        .drawn("l.tm:\(session.id.prefix(8))")
        .tooltip((session.workspace.host ?? "This Mac") + " · " + HubConversationView.surface(session))
    }
}

/// A conversation's menu, in the column and on the project page: the one it has everywhere (D193).
struct HubConversationMenu: View {
    let member: RowSession
    let row: ColumnRow
    let director: String?
    let actions: RowActions
    /// SwiftUI writes a menu again only when what it is made from changed: with the
    /// conversation alone, it went on saying where it no longer runs.
    private let stamp: String

    init(member: RowSession, row: ColumnRow, director: String? = nil, actions: RowActions) {
        self.member = member
        self.row = row
        self.director = director
        self.actions = actions
        stamp = actions.menuStamp(member.session)
    }

    var body: some View { ConversationMenu(context: actions.conversation(member, row, director, actions)) }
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
