import LampBoardCore
import SwiftUI

/// «How it works» (the mock's `teamView`): who reports to whom, what the
/// director filters, and how the manager wakes. A ticked line is how LampBoard
/// works now, an unticked one is not, each with its reason; what the team's file
/// keeps and nothing reads is drawn not active (D220).
struct HubTeamHowPage: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    let ref: HubProjectRef
    @State private var director: RoleSettings?

    static let lead = "The manager is the filter. A blocked role writes a \"blocked\" item addressed to the manager, never to your Inbox; "
        + "a role that tries to write \"only you\" is refused and its item becomes \"blocked\" for the manager. A step only you can take "
        + "reaches you after the manager's thirty minutes, with its note. If a manager lampd knows (its conversation, or a run it made) is "
        + "silent for more than 30 minutes you get one Broken item, «Director not responding since …», with the count of blocked items "
        + "waiting: never the roles' questions in its place. In Flat mode there is no manager, so a role's \"only you\" comes straight to you."

    var body: some View {
        let live = teams.team(ref)?.live, lampd = teams.team(ref)?.host != nil
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("\(ref.name) · Team").css(13, .semibold)
                Text(live.map { $0.mode == .org ? "Org chart" : "Flat" } ?? "No team").css(12).foregroundStyle(HubPalette.muted)
                Spacer(minLength: 8)
                Button("Project") { model.openProject(ref) }.buttonStyle(MockButtonStyle(kind: .ghost))
                Button { model.choose(HubModel.inboxId) } label: { HStack(spacing: 6) { MockTray(); Text("Inbox") } }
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
                    if let live { tree(live, lampd: lampd).padding(.bottom, 16) }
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
    private func tree(_ live: TeamLive, lampd: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            node(level: 0, you: true, lamp: nil, name: "You", right: "board", sub: "Needs you, Broken and FYI come to your Inbox", hot: false)
            ForEach(ProjectPage.nodes(live, lampd: lampd), id: \.slug) { n in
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
        let kept = director.map { TeamStanding.kept($0) } ?? []
        return VStack(alignment: .leading, spacing: 8) {
            Text("How the manager works without waste, in Org chart mode").css(12.5, .semibold)
            if !org { Text(DisabledReason.flatTeam).css(11.5, lines: nil).foregroundStyle(HubPalette.faint) }
            check("Wakes when you write to it", on: false, note: "not yet: your words reach its conversation, and Run now leaves a wake for lampd's next round")
            check("Wakes when a role is blocked and goes up to it", on: true, note: "at lampd's next round, \(TeamStanding.wakesWhere)")
            field("Team digest", hint: TeamStanding.Inactive.digest.sentence
                  + " A class change is a block, a failure, a delivery or a deadline. Progress rows never wake it.") {
                HubInactive(.digest, label: "Team digest", value: kept.first { $0.setting == .when }?.value ?? "none kept")
                    .accessibilityIdentifier("hub.team.how.digest")
            }
            check("Wakes on every message from a role", on: false, note: "LampBoard's brake reads a role's message with the next digest, never one wake each")
            check("Each wake starts from the project brief plus what changed since the last one", on: false, note: TeamStanding.Inactive.fresh.sentence)
            field("New session with a handoff past", hint: "LampBoard's own rule, not a setting: between two wakes, a Claude Code manager that wrote a handoff note "
                  + "goes on in a new session past 150k of context, after 55 minutes at rest, or when its instructions changed.") {
                Text("150k").font(.system(size: 12.5)).foregroundStyle(HubPalette.muted)
            }
            check("A wake reads in one turn what changed, what you gave the manager and the answers to its items, each marked delivered", on: true, note: nil)
            check("Roles report progress into the Registro, not into the manager's chat", on: false, note: "asked of agents in docs/09; nothing enforces it")
            check("The manager and roles may propose new roles", on: true,
                  note: "a role's proposal goes to the manager first; nothing is added without you; there is no switch for it")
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
                Spacer(minLength: 0)
            }
            Text(hint).css(11.5, lines: nil).foregroundStyle(HubPalette.faint).fixedSize(horizontal: false, vertical: true).padding(.leading, 160)
        }
    }
}

/// A role at rest, on a click (the mock's `runView`): what is known of it, read
/// only, and «Run now», which leaves the manager a wake on its machine.
struct HubRoleRunPage: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    let ref: HubProjectRef
    let slug: String

    var body: some View {
        let found = teams.team(ref), live = found?.live, lampd = found?.host != nil
        let role = live?.roles.first { $0.slug == slug }
        let director = live?.director == slug && live?.mode == .org
        // STOP and an unreachable machine hold it; a role that is not the manager is not started by anything.
        let now = DisabledReason.runNow(stopped: live?.projectStopped == true, reach: teams.reach(ref), running: role?.state == .working, isManager: director)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    MockLamp(status: role.map { HubTeamText.lamp($0.state) } ?? .idle)
                    Text(role?.name ?? slug).css(13, .semibold)
                }
                Text("\(ref.name) · \(director ? "manager · " : "")at rest, read only").css(12).foregroundStyle(HubPalette.muted)
                Spacer(minLength: 8)
                // A wake left in the manager's ledger: the round's waker takes it through the brake.
                Button(role?.state == .working ? "Running…" : "Run now") {
                    let machine = teams.team(ref)?.host ?? "its machine"
                    guard AppConfig.isUsingHomeOverride || Alerts.confirm(
                        title: "Wake \(role?.name ?? slug)?",
                        message: "The wake waits for the next round of lampd on \(machine), which takes it where its config.json has `executor` on and names "
                            + "this project in `teams`; elsewhere it waits there and nothing runs. lampd's own limits on tasks and STOP hold the run.",
                        confirmTitle: "Run now") else { return }
                    teams.act(TeamAction(verb: .wake, project: ref.name, role: director ? nil : slug), ref: ref)
                }
                .buttonStyle(MockButtonStyle(kind: .primary))
                // lampd's round runs a woken director; nothing starts another role yet.
                .disabled(!now.enabled)
                .tooltip(now.words)
                .accessibilityIdentifier("hub.role.runNow")
                Button("Project") { model.openProject(ref) }.buttonStyle(MockButtonStyle(kind: .ghost))
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Rectangle().fill(HubPalette.line).frame(height: 1)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Self.lines(role: role, live: live, lampd: lampd) + (now.enabled ? [] : [now.words + "."]), id: \.self) { line in
                        Text("⏺ " + line).font(.system(size: 12, design: .monospaced)).foregroundStyle(HubPalette.faint)
                            .lineSpacing(12 * 0.55 - 2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(Color(hub: 0x101418))
            Text("Read only: a role at rest has no live session. \(director ? "Next: \(TeamStanding.manager(lampd: lampd))" : "Next: \(TeamStanding.notStarted)").")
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
    static func lines(role: TeamLive.Role?, live: TeamLive?, lampd: Bool) -> [String] {
        guard let role, let live else { return ["This role is not in the team any more."] }
        var out = ["\(role.name) · \(role.agentLabel) · \(ProjectPage.how(role, in: live, lampd: lampd))", "State: \(ProjectPage.state(role))"]
        if let spent = role.weekTokens { out.append("\(TeamChange.tokens(spent)) tokens this week") }
        let skips = live.brake.filter { $0.contains(" · \(role.slug) · ") }
        out += skips.isEmpty ? ["Its runs are not shown here yet: lampd sends the team's state, not its runs. `lampd task list` has them on its machine."] : skips
        return out
    }
}
