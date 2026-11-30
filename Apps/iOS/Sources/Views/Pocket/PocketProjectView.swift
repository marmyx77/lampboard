import LampBoardCore
import SwiftUI

/// A project's page: its goal, its team as a list, what it spends, its recurring work.
struct PocketProjectView: View {
    let name: String
    let desk: PocketDesk
    let show: (PocketSheet) -> Void
    let go: (PocketPlace) -> Void
    let open: (_ session: String) -> Void

    @Environment(\.pocketWide) private var wide
    @State private var all = false

    var body: some View {
        if let project = desk.project(name) {
            VStack(alignment: .leading, spacing: 0) {
                if wide { wideHead(project) } else {
                    Text(name).tracking(-0.52).ink(26, .bold).foregroundStyle(InboxInk.ink).accessibilityAddTraits(.isHeader)
                        .padding(.bottom, 10).accessibilityIdentifier("pocket.title")
                }
                PocketBanner(machines: project.machines, now: desk.source.now)
                if wide { columns(project) } else { column(project) }
            }
        } else {
            PocketSkeleton(lines: 6)
        }
    }

    private func wideHead(_ project: PocketProject) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).tracking(-0.2).ink(20, .bold).foregroundStyle(InboxInk.ink).accessibilityAddTraits(.isHeader).accessibilityIdentifier("pocket.title")
            InboxFlow(spacing: 10, lineSpacing: 4) { ForEach(project.about, id: \.self) { Text($0).ink(12.5).foregroundStyle(InboxInk.muted) } }
                .padding(.top, 4).padding(.bottom, 10)
        }
    }

    private func column(_ project: PocketProject) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            goal(project).padding(.bottom, 16)
            teamHead(project).padding(.bottom, 7)
            team(project).padding(.bottom, 18)
            PocketHeading(title: "Usage").padding(.bottom, 7)
            usage(project).padding(.bottom, 16)
            PocketHeading(title: "Recurring").padding(.bottom, 7)
            routines(project).padding(.bottom, 16)
        }
    }

    private func columns(_ project: PocketProject) -> some View {
        PocketColumns(gap: 22, share: 1.15 / 2.15) {
            VStack(alignment: .leading, spacing: 0) {
                teamHead(project).padding(.bottom, 7)
                team(project)
            }
            VStack(alignment: .leading, spacing: 0) {
                goal(project).padding(.bottom, 16)
                PocketHeading(title: "Usage").padding(.bottom, 7)
                usage(project).padding(.bottom, 16)
                PocketHeading(title: "Recurring").padding(.bottom, 7)
                routines(project)
            }
        }
    }

    // MARK: - The goal

    @ViewBuilder private func goal(_ project: PocketProject) -> some View {
        if let goal = project.goal {
            let card = Pocket.card(goal)
            VStack(alignment: .leading, spacing: 0) {
                Text(card.text).ink(14.5, .semibold, line: 1.35).foregroundStyle(InboxInk.ink).accessibilityIdentifier("pocket.goal.text")
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let current = card.current { Text(current).ink(17, .semibold).monospacedDigit().foregroundStyle(InboxInk.ink) }
                    if let of = card.of { Text(of).ink(12.5).foregroundStyle(InboxInk.muted) }
                    Spacer(minLength: 0)
                    PocketTag(text: card.state, kind: card.tone == .good ? .good : card.tone == .info ? .info : .plain).accessibilityIdentifier("pocket.goal.state")
                }
                .padding(.top, 8)
                if let bar = card.bar { PocketMeter(share: bar).padding(.top, 7) }
                if !card.foot.isEmpty { Text(card.foot).ink(12.5).foregroundStyle(InboxInk.muted).padding(.top, 7) }
                InboxFlow {
                    small("New number", .plain) { show(.number) }
                    small("Change", .ghost) { show(.goal) }
                    small("What works on it", .ghost) { show(.work) }
                }
                .padding(.top, 10)
            }
            .pocketCard()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("pocket.goal")
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(Pocket.noGoal.title).ink(14.5, .semibold, line: 1.35).foregroundStyle(InboxInk.ink)
                Text(Pocket.noGoal.text).ink(12).foregroundStyle(InboxInk.muted).padding(.top, 4)
                Button(Pocket.noGoal.button) { show(.goal) }.buttonStyle(PocketButtonStyle(look: .primary)).padding(.top, 10).accessibilityIdentifier("pocket.goal.add")
            }
            .pocketCard()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("pocket.goal.none")
        }
    }

    private func small(_ title: String, _ look: Pocket.Button.Look, _ press: @escaping () -> Void) -> some View {
        Button(title, action: press).buttonStyle(PocketButtonStyle(look: look, small: true)).accessibilityIdentifier("pocket.button.\(title)")
    }

    // MARK: - The team

    private func teamHead(_ project: PocketProject) -> some View {
        HStack(spacing: 10) {
            PocketHeading(title: "Team")
            Spacer(minLength: 0)
            if let team = project.team.value, !team.roles.isEmpty { pauseAll(project, team) }
        }
        .frame(minHeight: 34)
    }

    @ViewBuilder private func pauseAll(_ project: PocketProject, _ team: PocketTeam) -> some View {
        let state = Pocket.team(team.roles, machines: project.machines).pauseAll
        if state != .none {
            let resume = state == .resume
            Button(resume ? "Resume all" : "Pause all") { desk.press(resume ? .resumeAll : .pauseAll, in: name) }
                .buttonStyle(PocketButtonStyle(look: resume ? .primary : .ghost, small: true, weight: .semibold))
                .disabled(project.machines.contains(where: \.isAway) || desk.source.cannot(resume ? .resumeAll : .pauseAll) != nil)
                .accessibilityHint(desk.source.cannot(resume ? .resumeAll : .pauseAll) ?? "")
                .accessibilityIdentifier("pocket.pauseAll")
        }
    }

    @ViewBuilder private func team(_ project: PocketProject) -> some View {
        switch project.team {
        case .loading: PocketSkeleton(lines: 5)
        case .failed:
            PocketNote(kind: .bad, icon: .know, title: "The team could not be read", text: "Runs already going are not touched.") {
                Button("Try again") { Task { await desk.load(name) } }.buttonStyle(PocketButtonStyle()).accessibilityIdentifier("pocket.team.again")
            }
        case .ready(let team) where team.roles.isEmpty && team.conversations.isEmpty:
            VStack(alignment: .leading, spacing: 4) {
                Text("No team here").ink(14.5, .semibold, line: 1.35).foregroundStyle(InboxInk.ink)
                Text("Add one on the Mac.").ink(12).foregroundStyle(InboxInk.muted)
            }
            .pocketCard()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("pocket.team.none")
        case .ready(let team) where team.roles.isEmpty: conversations(team.conversations)
        case .ready(let team): roles(Pocket.team(team.roles, machines: project.machines, all: all))
        }
    }

    private func roles(_ team: Pocket.Team) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 9) {
                PocketLamp(lamp: .waiting).padding(.top, 3).frame(width: 14, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text("You").ink(13, .semibold).foregroundStyle(InboxInk.ink)
                    Text(team.you).ink(12).foregroundStyle(InboxInk.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 9).padding(.horizontal, 11)
            .inboxBox(InboxInk.accentSoft, InboxInk.accentLine)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("pocket.you")
            ForEach(team.rows) { row in PocketRoleRow(row: row) { go(.role(row.id, in: name)) } }
            if team.more > 0 {
                Button("Show the other \(team.more)") { all = true }.buttonStyle(PocketButtonStyle(small: true)).accessibilityIdentifier("pocket.more")
            }
        }
    }

    private func conversations(_ list: [PocketConversation]) -> some View {
        PocketList {
            ForEach(Array(list.enumerated()), id: \.element.id) { place, one in
                if place > 0 { PocketRule() }
                Button { if let session = one.session { open(session) } } label: {
                    HStack(spacing: 8) {
                        HStack(spacing: 9) {
                            PocketLamp(lamp: one.lamp)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(one.name).ink(13.5).foregroundStyle(InboxInk.ink)
                                Text(one.text).ink(12).foregroundStyle(InboxInk.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        PocketMark(mark: one.mark)
                        PocketIconView(.chevron, size: 11).foregroundStyle(PocketInk.faint).frame(width: 14, alignment: .leading)
                    }
                    .padding(.vertical, 11).padding(.horizontal, 13).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(one.session == nil).accessibilityElement(children: .combine).accessibilityIdentifier("pocket.conversation.\(one.id)")
            }
        }
    }

    // MARK: - Usage and recurring work

    @ViewBuilder private func usage(_ project: PocketProject) -> some View {
        if project.usage.isLoading { PocketSkeleton(lines: 2) } else {
            let rows = Pocket.usageCard(project.usage.value, roles: project.team.value?.roles ?? [])
            PocketList {
                ForEach(Array(rows.enumerated()), id: \.offset) { place, row in
                    if place > 0 { PocketRule() }
                    PocketRow(title: row.title, text: row.text, value: row.value, ink: row.heat == .plain ? InboxInk.muted : PocketInk.heat(row.heat),
                              id: "pocket.usage.\(row.role ?? "all")") {
                        go(row.role.map { .role($0, in: name) } ?? .usage(from: name))
                    }
                }
            }
        }
    }

    @ViewBuilder private func routines(_ project: PocketProject) -> some View {
        PocketList {
            switch project.routines {
            case .loading: PocketSkeleton(lines: 2)
            case .failed: empty("The recurring work could not be read.")
            case .ready(let list) where list.isEmpty: empty(Pocket.noRecurring)
            case .ready(let list):
                ForEach(Array(list.enumerated()), id: \.element.id) { place, routine in
                    let row = Pocket.row(routine)
                    if place > 0 { PocketRule() }
                    PocketRow(title: row.title, text: row.text, value: row.value, id: "pocket.routine.\(row.id)") { show(.routine(row.id)) }
                }
            }
        }
    }

    private func empty(_ text: String) -> some View {
        Text(text).ink(12.5).foregroundStyle(InboxInk.muted).padding(.vertical, 10).padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// `.tn`: a role in the list, under its boss.
struct PocketRoleRow: View {
    let row: Pocket.TeamRow
    let press: () -> Void

    var body: some View {
        Button(action: press) {
            HStack(alignment: .top, spacing: 9) {
                PocketLamp(lamp: row.said.lamp).padding(.top, 3).frame(width: 14, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 9) {
                        Text(row.id).inkLine(13, .semibold).foregroundStyle(InboxInk.ink)
                        Spacer(minLength: 0)
                        PocketMark(mark: row.mark)
                    }
                    Text(row.said.text).ink(12, row.said.tone == .awaiting ? .semibold : .regular).foregroundStyle(PocketInk.tone(row.said.tone))
                    if let cost = row.cost { Text(cost).ink(11.5, .medium).foregroundStyle(PocketInk.heat(row.heat)) }
                }
            }
            .padding(.vertical, 9).padding(.horizontal, 11)
            .background(RoundedRectangle(cornerRadius: 9).fill(InboxInk.window))
            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(edge, style: StrokeStyle(lineWidth: 1, dash: row.ghost ? [3, 3] : [])) }
            .overlay(alignment: .bottom) { if row.said.tone == .working { PocketSweep().padding(.horizontal, 10).padding(.bottom, 3) } }
            .opacity(row.faded ? 0.5 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(alignment: .topLeading) { if row.level > 0 { PocketElbow().opacity(row.faded ? 0.5 : 1) } }
        .padding(.leading, CGFloat(row.level) * 24)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pocket.role.\(row.id)")
    }

    private var edge: Color {
        if row.ghost { return InboxInk.accentLine }
        switch row.said.tone {
        case .awaiting: return PocketInk.amberLine
        case .failed: return InboxInk.redLine
        default: return InboxInk.line
        }
    }
}

/// The line from a boss to who answers to it.
private struct PocketElbow: View {
    var body: some View {
        GeometryReader { box in
            Path { p in
                let x: CGFloat = -10.5, top: CGFloat = -6, foot = box.size.height / 2
                p.move(to: CGPoint(x: x, y: top))
                p.addLine(to: CGPoint(x: x, y: foot - 5))
                p.addQuadCurve(to: CGPoint(x: x + 5, y: foot), control: CGPoint(x: x, y: foot))
                p.addLine(to: CGPoint(x: -2, y: foot))
            }
            .stroke(InboxInk.line2, lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

/// What works shows it: a light along its foot, still where movement is not wanted.
private struct PocketSweep: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.uiTesting) private var uiTesting
    @State private var along = false

    var body: some View {
        GeometryReader { box in
            let width = box.size.width * 0.4
            let still = reduceMotion || uiTesting
            LinearGradient(colors: [.clear, PocketInk.lamp(.working), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: width)
                .offset(x: still ? 0 : along ? box.size.width : -width)
                .onAppear {
                    guard !still else { return }
                    withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { along = true }
                }
        }
        .frame(height: 2)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// Two columns by their share of the width, each as tall as it is.
struct PocketColumns: Layout {
    let gap: CGFloat
    let share: CGFloat

    private func widths(_ width: CGFloat) -> (CGFloat, CGFloat) {
        let left = max(0, (width - gap) * share)
        return (left, max(0, width - gap - left))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 700, (left, right) = widths(width)
        let heights = zip(subviews, [left, right]).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
        return CGSize(width: width, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (left, right) = widths(bounds.width)
        for (place, view) in subviews.prefix(2).enumerated() {
            let width = place == 0 ? left : right
            view.place(at: CGPoint(x: place == 0 ? bounds.minX : bounds.minX + left + gap, y: bounds.minY), proposal: ProposedViewSize(width: width, height: nil))
        }
    }
}

/// Over a page whose machine is silent.
struct PocketBanner: View {
    let machines: [Pocket.Machine]
    let now: Date

    var body: some View {
        if let banner = Pocket.banner(machines, now: now, clock: Pocket.Clock()) {
            PocketNote(kind: .warn, icon: machines.contains(where: \.isAway) ? .off : .wait, title: banner.title, text: banner.text)
                .padding(.bottom, 14)
                .accessibilityIdentifier("pocket.banner")
        }
    }
}
