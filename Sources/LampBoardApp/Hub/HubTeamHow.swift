import LampBoardCore
import SwiftUI

/// «How it works» (the mock's `teamView`): who reports to whom, what the
/// director filters, and how the manager wakes. What LampBoard lets the person
/// set is set here and written into the team; what is how LampBoard always
/// works is shown, ticked or not, and cannot be changed.
struct HubTeamHowPage: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    let ref: HubProjectRef
    @State private var director: RoleSettings?

    static let lead = "The director is the filter. A blocked role writes a \"blocked\" item addressed to the director, never to your Inbox; "
        + "a role that tries to write \"only you\" is refused and its item becomes \"blocked\" for the director. The director first tries "
        + "to solve it alone, and only it may write an \"only you\" for you. If the director does not respond for more than 30 minutes "
        + "you get one Broken item, «Director not responding since …», with the count of blocked items waiting: never the roles' "
        + "questions in its place. In Flat mode there is no director, so a role's \"only you\" comes straight to you."

    /// The team digest, as the manager's timer: every 30 or 60 minutes, twice a day, or off.
    static let digests: [(label: String, every: Int?)] = [
        ("Every 30 min, only on a class change", 30), ("Every 60 min, only on a class change", 60), ("Twice a day", 720), ("Off", nil),
    ]

    var body: some View {
        let live = teams.team(ref)?.live
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("\(ref.name) · Team").css(13, .semibold)
                Text(live.map { $0.mode == .org ? "Org chart" : "Flat" } ?? "No team").css(12).foregroundStyle(HubPalette.muted)
                Spacer(minLength: 8)
                Button("Project") { model.openProject(ref) }.buttonStyle(MockButtonStyle(kind: .ghost))
                Button { model.selected = HubModel.inboxId } label: { HStack(spacing: 6) { MockTray(); Text("Inbox") } }
                    .buttonStyle(MockButtonStyle(kind: .ghost))
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Rectangle().fill(HubPalette.line).frame(height: 1)
            ScrollViewReader { reader in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Who reports to whom").css(18, .bold)
                    Text(Self.lead).css(12.5, lines: nil).foregroundStyle(HubPalette.muted).frame(maxWidth: 640, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 4).padding(.bottom, 14)
                    if let live { tree(live).padding(.bottom, 16) }
                    policy(live).padding(.bottom, 12)
                    if let live { measure(ProjectPage.measured(live)).id("measure") }
                }
                .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: model.projectScroll) { _, to in
                guard let to else { return }
                reader.scrollTo(to, anchor: .bottom)
                model.projectScroll = nil
            }
            }
        }
        .background(HubPalette.window)
        .foregroundStyle(HubPalette.ink)
        .accessibilityIdentifier("hub.team.how")
        .task(id: ref) { await load() }
    }

    private func load() async {
        guard let read = await teams.package(ref) else { director = nil; return }
        director = read.team.role(read.team.director ?? read.team.manager)?.settings
    }

    /// `.tree` of `.node`s: you, the manager, the roles under it.
    private func tree(_ live: TeamLive) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            node(level: 0, you: true, lamp: nil, name: "You", right: "board", sub: "Needs you, Broken and FYI come to your Inbox", hot: false)
            ForEach(ProjectPage.nodes(live), id: \.slug) { n in
                node(level: min(n.level, 2), you: false, lamp: HubTeamText.lamp(n.state), name: n.name + (n.isDirector ? " · manager" : ""),
                     right: cost(n, live), sub: n.badge.replacingOccurrences(of: "manager · ", with: "") + " · " + n.how, hot: n.isDirector)
            }
        }
    }

    /// What was measured, «—» where nothing is; the week is said on the manager's.
    private func cost(_ n: ProjectPage.Node, _ live: TeamLive) -> String {
        guard let spent = live.roles.first(where: { $0.slug == n.slug })?.weekTokens else { return "—" }
        return "\(TeamChange.tokens(spent)) tokens" + (n.isDirector ? " this week" : "")
    }

    private func node(level: Int, you: Bool, lamp: SessionStatus?, name: String, right: String, sub: String, hot: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                if let lamp { MockLamp(status: lamp).padding(.top, 2) } else { Circle().fill(HubPalette.accent).frame(width: 9, height: 9).padding(.top, 4) }
            }
            .frame(width: 14, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top) {
                    Text(name).css(13, .semibold)
                    Spacer(minLength: 8)
                    Text(right).css(12, hot ? .semibold : .regular).foregroundStyle(hot ? HubPalette.amberInk : HubPalette.inkSoft)
                }
                Text(sub).css(12, lines: nil).foregroundStyle(HubPalette.muted)
            }
        }
        .padding(.horizontal, 13).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10).fill(you ? HubPalette.accentSoft : HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(you ? Color(hub: 0x33526F) : HubPalette.line, lineWidth: 1))
        .overlay(alignment: .topLeading) {
            // `.node::before`: the elbow from the node above, 16 out and 9 up, to its middle.
            if level > 0 {
                GeometryReader { geo in
                    let h = geo.size.height / 2 + 9
                    Path { p in
                        p.move(to: CGPoint(x: 0.5, y: 0))
                        p.addLine(to: CGPoint(x: 0.5, y: h - 6))
                        p.addQuadCurve(to: CGPoint(x: 6.5, y: h - 0.5), control: CGPoint(x: 0.5, y: h - 0.5))
                        p.addLine(to: CGPoint(x: 12, y: h - 0.5))
                    }
                    .stroke(HubPalette.line2, lineWidth: 1).offset(x: -15, y: -8)
                }
            }
        }
        .padding(.leading, CGFloat(level) * 28)
    }

    private func policy(_ live: TeamLive?) -> some View {
        let org = live?.mode == .org
        let digest = director.map { $0.wake == .timer ? $0.every : nil }
        return VStack(alignment: .leading, spacing: 8) {
            Text("How the manager works without waste, in Org chart mode").css(12.5, .semibold)
            check("Wakes when you write to it", on: true, note: nil)
            check("Wakes when a role is blocked and goes up to it", on: true, note: nil)
            field("Team digest", hint: "A class change is a block, a failure, a delivery or a deadline. Progress rows never wake it."
                  + (live?.roles.first { $0.slug == live?.director }.map { " Now: \($0.how)." } ?? "")) {
                let locked = !org || director == nil || teams.busy
                Menu {
                    ForEach(Self.digests, id: \.label) { d in
                        Button(d.label) { Task { await teams.setDirector(ref, digestEvery: .some(d.every), freshEachWake: nil); await load() } }
                    }
                } label: { select(Self.digests.first { $0.every == (digest ?? nil) }?.label ?? "Every \((digest ?? nil) ?? 0) min") }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).disabled(locked)
                    .accessibilityIdentifier("hub.team.how.digest")
            }
            check("Wakes on every message from a role", on: false, note: "LampBoard's brake reads a role's message with the next digest, never one wake each")
            let locked = !org || director == nil || teams.busy
            Button {
                let on = director?.runs != .task
                Task { await teams.setDirector(ref, digestEvery: nil, freshEachWake: on); await load() }
            } label: { box("Each wake starts from the project brief plus what changed since the last one", on: director?.runs == .task, locked: locked, note: nil) }
                .buttonStyle(.plain).disabled(locked).accessibilityIdentifier("hub.team.how.fresh")
            field("New session with a handoff past", hint: "Not a setting in LampBoard yet: a manager that keeps running compacts as Claude Code does.") {
                select("never").opacity(0.7)
            }
            check("One mailbox: you, the digest and the roles write to it in one queue with receipts; a wake reads the whole queue in one turn",
                  on: true, note: nil)
            check("Roles report progress into the Registro, not into the manager's chat", on: true, note: nil)
            check("The manager and roles may propose new roles", on: true, note: "each proposal comes to Needs you with its cost; nothing is added without you")
            if let result = teams.result { Text(result).css(11.5, lines: nil).foregroundStyle(HubPalette.muted) }
        }
        .padding(.horizontal, 15).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line, lineWidth: 1))
    }

    /// `.measure`: the shown team's own figures, in a dashed frame.
    private func measure(_ m: ProjectPage.Measured) -> some View {
        (Text(m.lead).fontWeight(.semibold).foregroundColor(HubPalette.inkSoft) + Text(m.figures)
            + Text(m.close.isEmpty ? "" : " " + m.close).fontWeight(.semibold).foregroundColor(HubPalette.inkSoft) + Text(m.rest))
            .css(12, lines: nil).foregroundStyle(HubPalette.muted).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 15).padding(.vertical, 11)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line2, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            .accessibilityIdentifier("hub.team.measure")
    }

    /// A rule of how LampBoard works: shown as it is, not a switch, in the mock's own grey.
    private func check(_ text: String, on: Bool, note: String?) -> some View { box(text, on: on, locked: true, note: note) }

    /// `.chk`: a 13-point box, the text 28 in.
    private func box(_ text: String, on: Bool, locked: Bool, note: String?) -> some View {
        HStack(alignment: .top, spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 2).fill(on ? (locked ? Color(hub: 0x757575) : HubPalette.accent) : Color(hub: 0x3B3B3B))
                if on {
                    Path { p in
                        p.move(to: CGPoint(x: 2.8, y: 6.8)); p.addLine(to: CGPoint(x: 5.4, y: 9.4)); p.addLine(to: CGPoint(x: 10.2, y: 3.8))
                    }
                    .stroke(HubPalette.window, style: StrokeStyle(lineWidth: 1.8, lineCap: .square, lineJoin: .miter))
                } else {
                    RoundedRectangle(cornerRadius: 2).strokeBorder(Color(hub: 0x858585), lineWidth: 1)
                }
            }
            .frame(width: 13, height: 13).padding(.top, 2).padding(.leading, 4)
            (Text(text) + Text(note.map { " · " + $0 } ?? "").font(.system(size: 11.5)).foregroundColor(HubPalette.faint)).css(12.5, lines: nil)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 18, alignment: .top).contentShape(Rectangle())
        .accessibilityElement(children: .combine).accessibilityValue(on ? "on" : "off")
    }

    /// `.fld`: the label in 150 points, the control filling the rest, its hint under it.
    private func field<C: View>(_ label: String, hint: String, @ViewBuilder _ control: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Text(label).css(12.5, lines: nil).foregroundStyle(HubPalette.muted).fixedSize(horizontal: false, vertical: true)
                    .frame(width: 150, alignment: .leading)
                control()
            }
            Text(hint).css(11.5, lines: nil).foregroundStyle(HubPalette.faint).fixedSize(horizontal: false, vertical: true).padding(.leading, 160)
        }
    }

    /// `.fld select`.
    private func select(_ text: String) -> some View {
        HStack {
            Text(text).font(.system(size: 12.5)).foregroundStyle(HubPalette.ink)
            Spacer(minLength: 4)
            MockChevron(open: true).foregroundStyle(HubPalette.ink).scaleEffect(0.85)
        }
        .padding(.leading, 12).padding(.trailing, 0).frame(height: 30).frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 6).fill(HubPalette.window))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(HubPalette.line2, lineWidth: 1))
        .contentShape(Rectangle())
    }
}

/// A role at rest, on a click (the mock's `runView`): what is known of it, read
/// only, and «Run now», which asks the role's machine to wake it.
struct HubRoleRunPage: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    let ref: HubProjectRef
    let slug: String

    var body: some View {
        let live = teams.team(ref)?.live
        let role = live?.roles.first { $0.slug == slug }
        let director = live?.director == slug && live?.mode == .org
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    MockLamp(status: role.map { HubTeamText.lamp($0.state) } ?? .idle)
                    Text(role?.name ?? slug).css(13, .semibold)
                }
                Text("\(ref.name) · \(director ? "manager · " : "")last run, read only").css(12).foregroundStyle(HubPalette.muted)
                Spacer(minLength: 8)
                // Through lampd's brake (`team wake`): STOP holds it, the caps bound it.
                let stopped = live?.projectStopped == true
                Button(role?.state == .working ? "Running…" : "Run now") {
                    // The role's cap is written in its file and shown; nothing enforces it yet. What holds a
                    // run is STOP and lampd's own limits on tasks.
                    let cap = role?.tokens.map { "Its cap, \(TeamChange.tokens($0)) tokens a week, is not enforced yet" } ?? "It has no cap"
                    guard AppConfig.isUsingHomeOverride || Alerts.confirm(
                        title: "Wake \(role?.name ?? slug) now?",
                        message: "It runs one task on \(teams.team(ref)?.host ?? "its machine"). \(cap); lampd's own limits on tasks and STOP hold it.",
                        confirmTitle: "Run now") else { return }
                    teams.act(TeamAction(verb: .wake, project: ref.name, role: director ? nil : slug), ref: ref)
                }
                .buttonStyle(MockButtonStyle(kind: .primary))
                // lampd's round runs a woken director; another role runs from its own trigger only.
                .disabled(teams.team(ref)?.host == nil || stopped || role?.state == .working || !director)
                .tooltip(director ? "Wakes the director through lampd's brake: the next round runs it" : "lampd wakes this role on its own trigger only")
                .accessibilityIdentifier("hub.role.runNow")
                Button("Project") { model.openProject(ref) }.buttonStyle(MockButtonStyle(kind: .ghost))
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Rectangle().fill(HubPalette.line).frame(height: 1)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Self.lines(role: role, live: live), id: \.self) { line in
                        Text("⏺ " + line).font(.system(size: 12, design: .monospaced)).foregroundStyle(HubPalette.faint)
                            .lineSpacing(12 * 0.55 - 2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(Color(hub: 0x101418))
            Text("Read only: a role at rest has no live session. Next: \(role?.how ?? "when its trigger comes").")
                .font(.system(size: 12.5, design: .monospaced)).foregroundStyle(HubPalette.muted)
                .padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color(hub: 0x101418)))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(HubPalette.line2, lineWidth: 1))
                .padding(.horizontal, 18).padding(.top, 8)
            Text("\(ref.name) · \(role?.name ?? slug) · no session kept open").font(.system(size: 11, design: .monospaced))
                .foregroundStyle(HubPalette.muted).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 12)
        }
        .background(HubPalette.window)
        .foregroundStyle(HubPalette.ink)
        .accessibilityIdentifier("hub.role.run")
    }

    /// What the machine said of the role: who it is, its state, the wakes its brake skipped.
    static func lines(role: TeamLive.Role?, live: TeamLive?) -> [String] {
        guard let role, let live else { return ["This role is not in the team any more."] }
        var out = ["\(role.name) · \(role.agentLabel) · \(ProjectPage.how(role, in: live))", "State: \(ProjectPage.state(role))"]
        if let spent = role.weekTokens { out.append("\(TeamChange.tokens(spent)) tokens this week") }
        let skips = live.brake.filter { $0.contains(" · \(role.slug) · ") }
        out += skips.isEmpty ? ["No run of it is reported to this Mac yet: lampd sends the team's state, not its runs' transcripts."] : skips
        return out
    }
}
