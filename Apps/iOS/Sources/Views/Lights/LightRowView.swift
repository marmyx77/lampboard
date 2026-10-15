import SwiftUI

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

/// One row, the panel's row (D150): lamp, context ring, the machine's mark, the name
/// with its badges and time, and under them what the session is doing. Nothing on
/// it moves when its state changes (D23); the lamp lights where it is.
struct LightRowView: View {
    let row: LightRow
    let now: Date
    /// The machine's name as the pairing gives it: its initial is the mark.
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
            MachineMark(machine: machine, metrics: m)
                .opacity(flags.dimmed ? Self.dimmedOpacity : 1)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: m.spacing) {
                    Text(row.displayName)
                        .font(.system(size: m.name, weight: .medium, design: .rounded))
                        .foregroundStyle(flags.dimmed ? Theme.time : row.status == .idle ? Theme.restingName : Color.white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    badges
                    Spacer(minLength: 4)
                    Text(RowText.timeLabel(for: row, now: now))
                        .font(.system(size: m.time, weight: .regular, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.time)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
                if !flags.singleLine {
                    Text(activity)
                        .font(.system(size: m.activity, design: .rounded))
                        .foregroundStyle(Theme.time)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            AgentGrip(agent: nil, metrics: m)
        }
        .padding(.horizontal, m.horizontalPadding)
        .frame(minHeight: flags.singleLine ? m.singleRowHeight : m.rowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6 * m.scale, style: .continuous)
                .fill(Color.white.opacity(flags.selected ? 0.14 : 0))
        )
        .contentShape(Rectangle())
    }

    /// A silent machine's lamps are faded: what they show may no longer be true. Its
    /// words are not, so «last heard 3m ago» stays readable (WCAG AA on the column's ground).
    static let dimmedOpacity = 0.45

    private var activity: String {
        let line = RowText.activity(for: row, now: now)
        guard flags.dimmed else { return line }
        return "last heard \(ShortSpan.label(since: row.updatedAt, now: now)) ago · " + line
    }

    @ViewBuilder
    private var badges: some View {
        // The colour the lamp is covering, while the block is closed.
        if !flags.expanded, let covered = row.recalledStatus {
            Circle().fill(Theme.lamp(covered)).frame(width: m.recall, height: m.recall)
                .accessibilityHidden(true)
        }
        if row.count == 1, row.activeSubagents > 0 {
            Text("×\(row.activeSubagents)")
                .font(.system(size: m.badge, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.badgeForeground)
                .padding(.horizontal, 4 * m.scale)
                .padding(.vertical, 1 * m.scale)
                .background(Capsule().fill(Theme.badgeBackground))
                .fixedSize()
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
            .padding(.horizontal, 4 * m.scale)
            .padding(.vertical, 1 * m.scale)
            .background(Capsule().fill(Theme.badgeBackground))
            .fixedSize()
        }
        if row.status.isWaitingOnPerson, let minutes = row.primary.cacheMinutes, minutes > 0 {
            Text("⟳\(minutes)m")
                .font(.system(size: m.badge, weight: .medium, design: .rounded))
                .monospacedDigit()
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
            Text(unread)
                .font(.system(size: m.badge, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.lampMaster)
                .fixedSize()
        }
    }
}

/// The «R» of the panel, with the machine's initial in it (the study's proposal:
/// on a phone every row is remote, so the letter says which machine).
struct MachineMark: View {
    let machine: String
    let metrics: RowMetrics

    var body: some View {
        Text(RowText.machineInitial(machine))
            .font(.system(size: metrics.place, weight: .bold, design: .rounded))
            .foregroundStyle(Theme.badgeForeground)
            .padding(.horizontal, 3 * metrics.scale)
            .padding(.vertical, 0.5 * metrics.scale)
            .background(RoundedRectangle(cornerRadius: 3 * metrics.scale, style: .continuous).fill(Theme.badgeBackground))
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// A conversation inside an opened project: same lamp size, always calm, its own ring,
/// a lighter name, and the grip in its agent's colour.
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
                .foregroundStyle(Color.white.opacity(session.status == .idle ? 0.55 : 0.85))
                .lineLimit(1)
                .truncationMode(.middle)
            if session.activeSubagents > 0 {
                Text("×\(session.activeSubagents)")
                    .font(.system(size: m.badge, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.badgeForeground)
                    .padding(.horizontal, 4 * m.scale)
                    .padding(.vertical, 1 * m.scale)
                    .background(Capsule().fill(Theme.badgeBackground))
                    .fixedSize()
            }
            Spacer(minLength: 4)
            Text(RowText.timeLabel(for: session, updatedAt: session.updatedAt, now: now))
                .font(.system(size: m.subName, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Theme.time)
                .layoutPriority(1)
            AgentGrip(agent: session.agent, metrics: m)
        }
        .padding(.horizontal, m.horizontalPadding)
        .frame(minHeight: m.subRowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 5 * m.scale, style: .continuous)
            .fill(Color.white.opacity(selected ? 0.14 : 0)))
        .contentShape(Rectangle())
    }
}
