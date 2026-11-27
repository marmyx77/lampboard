import SwiftUI
import LampBoardCore

/// What a row needs to know beyond its sessions.
struct RowFlags: Equatable {
    var expanded = false
    var calm = false
    var focused = false
    var muted = false
    /// Its machine is silent or late: what it shows may no longer be true.
    var dimmed = false
    /// Open on the right of the iPad's column.
    var selected = false
    /// Listed under «Resting»: one line.
    var singleLine = false
}

/// One row, the panel's row (D150): lamp, context ring, the name with its marks and
/// time, and under them the machine and what the session is doing. Nothing on it
/// moves when its state changes (D23); the lamp lights where it is.
///
/// Two departures from the Mac, both for a hand instead of a pointer: no grip (rows
/// move in Edit mode, which brings the system's own handles), and the machine is
/// written out at the start of the second line, as the Mac writes `@host` on a
/// remote row, instead of a letter in a badge.
struct LightRowView: View {
    let row: LightRow
    let now: Date
    /// The machine's name as the pairing gives it.
    let machine: String
    let flags: RowFlags

    @Environment(\.rowMetrics) private var m

    var body: some View {
        HStack(spacing: m.spacing) {
            HStack(spacing: m.dotToRing) {
                LampView(status: row.status, size: m.dot, calm: flags.calm, listening: row.listeners > 0,
                         style: row.lampStyle(now: now), glowScale: m.scale)
                ContextRingView(gauge: row.context, metrics: m)
                    .opacity(row.primary.agent == .command ? 0 : 1)
            }
            .opacity(flags.dimmed ? Self.dimmedOpacity : 1)

            VStack(alignment: .leading, spacing: 2 * m.scale) {
                HStack(alignment: .firstTextBaseline, spacing: m.spacing) {
                    Text(row.displayName)
                        .font(.system(size: m.name, weight: .medium, design: .rounded))
                        .foregroundStyle(flags.dimmed ? Theme.time : row.status == .idle ? Theme.restingName : Color.white)
                        .lineLimit(m.lineLimit)
                        .truncationMode(.middle)
                    RowMarks(row: row, flags: flags)
                    Spacer(minLength: 4)
                    Text(RowText.timeLabel(for: row, now: now))
                        .font(.system(size: m.time, weight: .regular, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.time)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                if !flags.singleLine {
                    secondLine
                        .font(.system(size: m.activity, design: .rounded))
                        .foregroundStyle(Theme.time)
                        .lineLimit(m.lineLimit)
                        .truncationMode(.tail)
                }
            }
        }
        .padding(.horizontal, m.horizontalPadding)
        .padding(.vertical, 3 * m.scale)
        .frame(minHeight: flags.singleLine ? m.singleRowHeight : m.rowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6 * m.scale, style: .continuous)
                .fill(flags.selected ? Theme.selection : Color.clear)
        )
        .contentShape(Rectangle())
    }

    /// A silent machine's lamps are faded: what they show may no longer be true. Its
    /// words are not, so «last heard 3m ago» stays readable (WCAG AA on the column's ground).
    static let dimmedOpacity = 0.45

    /// `@build · Bash: npm publish`: where, then what.
    private var secondLine: Text {
        var line = Text("@" + RowText.machineShort(machine)).fontWeight(.semibold)
        if flags.dimmed {
            line = line + Text(" · last heard \(ShortSpan.label(since: row.updatedAt, now: now)) ago")
        }
        return line + Text(" · " + RowText.activity(for: row, now: now))
    }
}

/// The small marks after a name, each one an SF Symbol or a number, never a letter
/// to decode: the colour the lamp covers, subagents, the block's count, the warm
/// cache, a file conflict, the focus pin, unread answers, a Codex conversation.
struct RowMarks: View {
    let row: LightRow
    let flags: RowFlags
    @Environment(\.rowMetrics) private var m

    var body: some View {
        HStack(spacing: 5 * m.scale) {
            // The colour the lamp is covering, while the block is closed.
            if !flags.expanded, let covered = row.recalledStatus {
                Circle().fill(Theme.lamp(covered)).frame(width: m.recall, height: m.recall)
            }
            if row.count == 1, row.activeSubagents > 0 {
                Capsuled("×\(row.activeSubagents)")
            }
            if row.count > 1 {
                HStack(spacing: 3 * m.scale) {
                    if !flags.expanded {
                        Text("\(row.count)").font(.system(size: m.badge, weight: .semibold, design: .rounded))
                    }
                    Image(systemName: flags.expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: m.chevron, weight: .bold))
                }
                .foregroundStyle(Theme.badgeForeground)
                .padding(.horizontal, 5 * m.scale)
                .padding(.vertical, 1.5 * m.scale)
                .background(Capsule().fill(Theme.badgeBackground))
                .fixedSize()
            }
            if row.status.isWaitingOnPerson, let minutes = row.primary.cacheMinutes, minutes > 0 {
                HStack(spacing: 2 * m.scale) {
                    Image(systemName: "clock.arrow.circlepath")
                    Text("\(minutes)m").monospacedDigit()
                }
                .font(.system(size: m.badge, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.time)
                .fixedSize()
            }
            if row.sessions.contains(where: { $0.fileConflict != nil }) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: m.badge, weight: .semibold))
                    .foregroundStyle(Theme.lamp(.failed))
            }
            if flags.focused {
                Image(systemName: "pin.fill")
                    .font(.system(size: m.badge, weight: .semibold))
                    .foregroundStyle(Theme.lampMaster)
            }
            if let unread = row.unreadBadge {
                HStack(spacing: 2 * m.scale) {
                    Image(systemName: "envelope.fill")
                    Text(String(unread.dropFirst())).monospacedDigit()
                }
                .font(.system(size: m.badge, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.lampMaster)
                .fixedSize()
            }
            if row.count == 1, row.primary.agent == .codex {
                AgentTag(agent: .codex)
            }
        }
        .accessibilityHidden(true)
    }
}

/// `×2`: a number in the panel's badge capsule.
private struct Capsuled: View {
    let text: String
    @Environment(\.rowMetrics) private var m
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: m.badge, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.badgeForeground)
            .padding(.horizontal, 4 * m.scale)
            .padding(.vertical, 1 * m.scale)
            .background(Capsule().fill(Theme.badgeBackground))
            .fixedSize()
    }
}

/// The agent, written, where the Mac tints a grip: only for an agent other than Claude Code.
struct AgentTag: View {
    let agent: Agent
    @Environment(\.rowMetrics) private var m

    var body: some View {
        Text(agent.displayName)
            .font(.system(size: m.badge, weight: .semibold, design: .rounded))
            .foregroundStyle(agent == .codex ? Theme.codex : Theme.badgeForeground)
            .padding(.horizontal, 5 * m.scale)
            .padding(.vertical, 1 * m.scale)
            .background(Capsule().fill(agent == .codex ? Theme.codexSoft : Theme.badgeBackground))
            .fixedSize()
    }
}

/// A conversation inside an opened project: same lamp size, always calm, its own ring,
/// a lighter name; its agent written when it is not Claude Code.
struct SubRowView: View {
    let session: LightSession
    let now: Date
    let selected: Bool

    @Environment(\.rowMetrics) private var m

    var body: some View {
        HStack(spacing: m.spacing) {
            HStack(spacing: m.dotToRing) {
                LampView(status: session.status, size: m.dot, calm: true, listening: session.listeners > 0,
                         glowScale: m.scale)
                ContextRingView(gauge: session.context, metrics: m)
            }
            Text(session.displayName)
                .font(.system(size: m.subName, weight: .regular, design: .rounded))
                .foregroundStyle(Color.white.opacity(session.status == .idle ? 0.62 : 0.85))
                .lineLimit(m.lineLimit)
                .truncationMode(.middle)
            if session.activeSubagents > 0 {
                Capsuled("×\(session.activeSubagents)")
            }
            if session.agent == .codex { AgentTag(agent: .codex) }
            Spacer(minLength: 4)
            Text(RowText.timeLabel(for: session, updatedAt: session.updatedAt, now: now))
                .font(.system(size: m.subName, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.time)
                .layoutPriority(1)
        }
        .padding(.horizontal, m.horizontalPadding)
        .frame(minHeight: m.subRowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 5 * m.scale, style: .continuous)
            .fill(selected ? Theme.selection : Color.clear))
        .contentShape(Rectangle())
    }
}

/// Allow / Deny under an amber row whose terminal the phone may use: the Mac panel's
/// strip, at a thumb's size. The question itself is the row's second line, just above.
struct AskButtons: View {
    let session: LightSession
    let answer: (PermissionAnswer) -> Void
    @Environment(\.rowMetrics) private var m

    var body: some View {
        HStack(spacing: 10) {
            Button { answer(.no) } label: {
                Text("Deny").frame(maxWidth: .infinity)
            }
            .buttonStyle(AskButtonStyle(prominent: false))
            .accessibilityIdentifier("ask.deny.\(session.id.prefix(8))")
            .accessibilityHint("Answers no to \(session.pendingAsk ?? "the question")")

            Button { answer(.yes) } label: {
                Text("Allow").frame(maxWidth: .infinity)
            }
            .buttonStyle(AskButtonStyle(prominent: true))
            .accessibilityIdentifier("ask.allow.\(session.id.prefix(8))")
            .accessibilityHint("Answers yes to \(session.pendingAsk ?? "the question")")
        }
        .padding(.leading, m.horizontalPadding + m.dot + m.dotToRing + m.ring + m.spacing)
        .padding(.trailing, m.horizontalPadding)
        .padding(.bottom, 6)
    }
}

/// A capsule a thumb can hit: 44 points tall, filled in the accent for the answer that
/// lets the work go on, quiet for the other.
struct AskButtonStyle: ButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.subheadline, design: .rounded).weight(.semibold))
            .foregroundStyle(prominent ? Theme.onAccent : Theme.ink)
            .frame(minHeight: 44)
            .background(
                Capsule().fill(prominent ? Theme.accent : Color.white.opacity(0.12))
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
            .sensoryFeedback(.impact(weight: .medium), trigger: configuration.isPressed) { _, pressed in pressed }
    }
}
