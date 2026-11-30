import LampBoardCore
import SwiftUI

/// A silent conversation of an opened project (`.lps`, 20 points): its lamp small and
/// still, its ring, its name, its marks while they hold, its time and its grip.
///
/// It draws less than a row on purpose: nothing of it is for anybody, and an opened
/// project of seven must not walk the panel off the screen.
struct SessionSubRow: View {
    let member: RowSession
    let now: Date
    let actions: RowActions
    /// The project it is under, and who directs it, for its menu (D193) and its place.
    let project: ColumnRow
    let director: String?
    var flags: RowFlags
    /// What the block tells this line about the drag in progress.
    var drag: RowDragState? = nil
    /// What tells a line that has not changed (`TrafficLightRow`).
    var spoken = ""
    var mark = RowDragMark(nil)
    var siblings: [String] = []
    @State private var hovering = false

    private var session: SessionState { member.session }

    /// The conversation as a row of its own, which is what the card knows how to
    /// read. Without it the only second layer in an opened project would be the
    /// parent's, and the parent's card can only speak for the project.
    private var card: ColumnRow {
        ColumnRow(id: member.id, workspace: session.workspace, sessions: [session], alias: member.name)
    }

    var body: some View {
        HStack(spacing: 5) {
            TrafficLightDot(status: session.status, calm: true, listening: false)
                .scaleEffect(9 / Layout.dotSize).frame(width: Layout.dotSize)
            ContextRing(reading: session.context)
            HStack(spacing: 5) {
                Text(member.name)
                    .font(.system(size: 11, weight: .regular, design: .rounded))
                    .foregroundStyle(StatusPalette.timeColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                marks
                Spacer(minLength: 4)
                Text(timeLabel)
                    .font(.system(size: 11, weight: .regular, design: .rounded))
                    .foregroundStyle(StatusPalette.timeColor)
                    .lineLimit(1)
                    .layoutPriority(1)
                    .monospacedDigit()
            }
            // A grip that is drawn has to work: it moves the line among its project's.
            if let drag {
                ZStack {
                    DragHandle(onChanged: drag.onChanged, onEnded: drag.onEnded)
                    AgentGrip(harness: session.harness, height: Layout.slimHeight).allowsHitTesting(false)
                }
                .frame(width: Layout.lineGripWidth, height: Layout.slimHeight)
            } else {
                Color.clear.frame(width: Layout.lineGripWidth, height: 1)
            }
        }
        .padding(.leading, 8).padding(.trailing, 2)
        .frame(height: Layout.slimHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.white.opacity(drag?.isDragged == true ? 0.16 : hovering ? 0.05 : 0))
        )
        .contentShape(Rectangle())
        // For the tests' real hands, as the row above is found (`lbhands`).
        .accessibilityElement(children: .combine)
        .accessibilityLabel([member.name, session.status.label, session.context.map { "context " + $0.label }].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("sub.\(member.id.prefix(8))")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { actions.openSession(member) }
        .onHover { hovering = $0 }
        .onTapGesture(perform: activate)
        .tooltip(RowSummary.of(card, now: now, muted: flags.isMuted))
        .contextMenu {
            HubConversationMenu(member: member, row: project, director: director, actions: actions)
        }
    }

    /// The row's own modifiers, on the conversation.
    private func activate() {
        let keys = NSEvent.modifierFlags
        if keys.contains(.command) {
            actions.openPlancia(card)
        } else if keys.contains(.option) {
            actions.peek(card)
        } else if keys.contains(.shift), !session.workspace.isRemote {
            actions.revealInFinder(card)
        } else {
            actions.openSession(member)
        }
    }

    /// What holds even while it is silent: sub-agents left running, a cache still warm, a
    /// file two sessions wrote, the focus.
    @ViewBuilder private var marks: some View {
        if session.activeSubagents > 0 { MockMark(text: "×\(session.activeSubagents)", words: "\(session.activeSubagents) sub-agents at work") }
        if let minutes = CacheClock.minutesLeft(session.context, now: now) {
            MockMark(text: "⟳\(minutes)m", words: "The prompt cache stays warm \(minutes) more minutes: an answer now rereads this conversation cheaply")
        }
        if let conflict = flags.conflict { MockMark(symbol: "exclamationmark.triangle.fill", color: StatusPalette.color(for: .failed), words: conflict) }
        if flags.isFocused {
            MockMark(symbol: "pin.fill", color: StatusPalette.lampMasterTint, words: "In focus: the other sessions' notifications wait until you take it off")
        }
    }

    /// The same rule the row uses: how long while it is going, why it stopped
    /// when it failed, and when otherwise.
    private var timeLabel: String {
        switch session.status {
        case .working, .waiting:
            return CompactDuration.label(seconds: session.statusDuration(at: now))
        case .failed:
            return (session.failureReason ?? .unknown).shortLabel
        case .idle, .awaiting, .ready:
            return RelativeTime.label(for: session.updatedAt, now: now)
        }
    }
}

/// The grip you drag a line by, tinted with the agent that owns it.
///
/// Six dots in two columns rather than three lines. Three horizontal lines are
/// also what a menu looks like, and this one is only ever a handle; a grip of
/// dots is the mark half the system uses for a sortable list and says nothing
/// else. It is also drawn brighter than the old one: the comment above the
/// handle said a mark you have to hover to find is a mark nobody finds, and then
/// drew it at 30 percent.
///
/// The colour is the last free space on the row, and it is far from the dot: the
/// grip sits in the last cell, two hundred points away, and every line has one.
/// A tint that is always there reads as a label, not as an alarm.
struct AgentGrip: View {
    /// `nil` is the project's own grip, which belongs to no agent.
    let harness: Harness?
    var bright: Bool = false
    var height: CGFloat = Layout.subRowHeight

    var body: some View {
        Group {
            if harness == nil {
                // Six dots in two columns for the project. Three horizontal lines
                // are also what a menu looks like, and this one is only ever a
                // handle; a grip of dots is the mark half the system uses for a
                // sortable list and says nothing else.
                VStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { _ in
                        HStack(spacing: 3) { dot; dot }
                    }
                }
            } else {
                // Three lines for a conversation, and the difference is the point:
                // two handles sit a few points apart and each moves a different
                // thing. Same shape twice would have been the panel asking you to
                // remember which row you were on.
                VStack(spacing: 2) {
                    ForEach(0..<3, id: \.self) { _ in bar }
                }
            }
        }
        .frame(width: 14, height: height)
    }

    /// Whole points, and one implementation for both places. The first version
    /// drew 2.5 point dots on the row and 2 point dots on the conversations,
    /// which is two mistakes at once: the two grips did not match, and a 2.5
    /// point circle lands on half a device pixel, so the same dot rendered
    /// heavier or lighter depending on where its row fell. Reported as "they look
    /// like different sizes", which is exactly what was happening.
    private var dot: some View {
        Circle().fill(tint).frame(width: 2, height: 2)
    }

    private var bar: some View {
        RoundedRectangle(cornerRadius: 0.5, style: .continuous)
            .fill(tint)
            .frame(width: 9, height: 1)
    }

    private var tint: Color {
        guard let harness else { return StatusPalette.neutralGrip.opacity(bright ? 1 : 0.72) }
        return StatusPalette.agentTint(for: harness)
    }
}

extension SessionSubRow: Equatable {
    nonisolated static func == (a: SessionSubRow, b: SessionSubRow) -> Bool {
        a.member == b.member && a.now == b.now && a.flags == b.flags && a.director == b.director && a.mark == b.mark
            && a.spoken == b.spoken && a.siblings == b.siblings
    }
}
