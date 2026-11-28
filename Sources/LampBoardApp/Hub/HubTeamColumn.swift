import LampBoardCore
import SwiftUI

/// What the team column says, worked out without SwiftUI so the tests read it.
enum HubTeamText {

    static func state(_ role: TeamLive.Role) -> String {
        switch role.state {
        case .working: return "working" + (role.doing.map { " · \($0)" } ?? "")
        case .needsYou: return "needs you" + (role.doing.map { " · \($0)" } ?? "")
        case .waiting: return "waiting" + (role.doing.map { " · \($0)" } ?? "")
        // A timer role's cadence is said on the line under it, once.
        case .resting: return role.how.hasPrefix("wakes by task") ? "resting · wakes when given a task" : "resting"
        }
    }

    static func how(_ role: TeamLive.Role, in team: TeamLive) -> String {
        let boss = role.reportsTo.flatMap { slug in team.roles.first { $0.slug == slug }?.name }
        return role.how + (boss.map { " · reports to \($0)" } ?? "")
    }

    static func cost(_ role: TeamLive.Role) -> String? {
        if let spent = role.weekTokens { return "\(TeamChange.tokens(spent)) tokens this week" + (role.tokens.map { " of \(TeamChange.tokens($0))" } ?? "") }
        return role.tokens.map { "cap \(TeamChange.tokens($0)) tokens a week" }
    }

    static func badge(_ role: TeamLive.Role, in team: TeamLive) -> String {
        (team.mode == .org && role.slug == team.director ? "manager · " : "") + role.agentLabel
    }

    static func header(_ team: TeamLive?) -> String {
        guard let team else { return "Team · only your conversations" }
        return "Team · " + (team.mode == .org ? "org chart" : "flat") + " · live"
    }

    /// One line a role, as the column draws it: for the tests' report.
    static func lines(_ team: TeamLive) -> [String] {
        team.roles.map { role in
            String(repeating: "  ", count: team.level(role)) + "\(role.name) [\(badge(role, in: team))] \(state(role)) · \(how(role, in: team))"
                + (cost(role).map { " · \($0)" } ?? "")
        }
    }

    static func color(_ state: TeamLive.State) -> Color {
        switch state {
        case .working: return Color(hub: 0xF5D27A)
        case .needsYou: return Color(hub: 0xFFB27A)
        case .waiting: return HubPalette.muted
        case .resting: return HubPalette.muted
        }
    }

    static func lamp(_ state: TeamLive.State) -> SessionStatus {
        switch state {
        case .working: return .working
        case .needsYou: return .awaiting
        case .waiting: return .waiting
        case .resting: return .idle
        }
    }
}

/// The live team of the open project, as the Hub's last column (§4.3, the
/// mock's `.ttree`): you, then the manager, then the roles under it, each with
/// its lamp, what it does, how it runs and what it costs; the role proposals
/// waiting for a yes; the brake's log; the absences.
struct HubTeamColumn: View {
    @ObservedObject var teams: HubTeams
    @ObservedObject var files: HubFilesModel
    let needsYou: (String) -> Int
    let open: (HubTeamPage) -> Void

    private var ref: HubProjectRef? { files.source.map { HubProjectRef(root: $0.root, host: $0.host) } }

    var body: some View {
        VStack(spacing: 0) {
            if let ref {
                let found = teams.team(ref)
                HStack {
                    Text(HubTeamText.header(found?.live).uppercased())
                        .font(.system(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(HubPalette.faint)
                    Spacer()
                    Text(ref.name + (ref.host.map { " · \($0)" } ?? "")).font(.system(size: 11)).foregroundStyle(HubPalette.muted).lineLimit(1)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                Rectangle().fill(HubPalette.line).frame(height: 1)
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 6) {
                        you(ref)
                        if let found { team(found.live, host: found.host, ref: ref) } else { noTeam(ref) }
                        if let result = teams.result {
                            Text(result).font(.system(size: 11)).foregroundStyle(HubPalette.muted)
                                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("hub.team.result")
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onAppear { teams.reload(ref) }
                .onChange(of: ref) { _, next in teams.reload(next) }
            } else {
                Spacer()
                Text("Open a session or a project: its team shows here.").font(.system(size: 12)).foregroundStyle(HubPalette.muted)
                Spacer()
            }
        }
        .frame(minWidth: 260, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(HubPalette.window)
        .accessibilityIdentifier("hub.team")
    }

    private func you(_ ref: HubProjectRef) -> some View {
        let n = needsYou(ref.name)
        return HStack(alignment: .top, spacing: 8) {
            Circle().fill(HubPalette.accent).frame(width: 9, height: 9).padding(.top, 4)
            VStack(alignment: .leading, spacing: 1) {
                Text("You").font(.system(size: 12.5, weight: .semibold))
                Text(n > 0 ? "\(n) need\(n == 1 ? "s" : "") you in this project" : "nothing needs you here")
                    .font(.system(size: 11.5)).foregroundStyle(HubPalette.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9).fill(HubPalette.accentSoft))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color(hub: 0x33526F)))
    }

    @ViewBuilder
    private func team(_ team: TeamLive, host: String?, ref: HubProjectRef) -> some View {
        if !team.problems.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text("The team's folder does not check: nothing of it runs until it does.")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(HubPalette.red)
                ForEach(team.problems, id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(HubPalette.muted) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("hub.team.problems")
        }
        ForEach(team.roles, id: \.slug) { role in node(role, in: team) }
        legend
        HStack(spacing: 8) {
            Button("+ Add role") { open(.changeTeam(ref)) }.buttonStyle(HubButtonStyle()).accessibilityIdentifier("hub.team.addRole")
            Button("Change team…") { open(.changeTeam(ref)) }.buttonStyle(HubButtonStyle()).accessibilityIdentifier("hub.team.change")
        }
        .padding(.top, 2)
        if !team.proposals.isEmpty {
            section("Proposed roles")
            ForEach(team.proposals, id: \.item) { proposal($0, host: host, ref: ref) }
        }
        if !team.absences.isEmpty {
            section("Nobody will pick these up")
            ForEach(team.absences, id: \.self) { line in
                Text(line).font(.system(size: 11.5)).foregroundStyle(HubPalette.amberInk).fixedSize(horizontal: false, vertical: true)
            }
        }
        if !team.brake.isEmpty {
            section("Wakes skipped")
            ForEach(team.brake, id: \.self) { line in
                Text(line).font(HubPalette.monoSmall).foregroundStyle(HubPalette.muted).lineLimit(1).truncationMode(.tail)
            }
        }
    }

    private func node(_ role: TeamLive.Role, in team: TeamLive) -> some View {
        let level = team.mode == .org ? team.level(role) + 1 : 1
        return HStack(alignment: .top, spacing: 8) {
            Group {
                if role.state == .resting {
                    Circle().stroke(HubPalette.muted, lineWidth: 1.5).frame(width: 9, height: 9)
                } else {
                    HubLamp(color: StatusPalette.color(for: HubTeamText.lamp(role.state)), size: 9)
                }
            }
            .padding(.top, 3)
            VStack(alignment: .leading, spacing: 1) {
                (Text(role.name).font(.system(size: 12.5, weight: .semibold))
                    + Text("  " + HubTeamText.badge(role, in: team)).font(.system(size: 11)).foregroundColor(HubPalette.faint))
                    .lineLimit(1).truncationMode(.tail)
                Text(HubTeamText.state(role)).font(.system(size: 11.5)).foregroundStyle(HubTeamText.color(role.state)).lineLimit(2)
                Text(HubTeamText.how(role, in: team)).font(.system(size: 10.5)).foregroundStyle(HubPalette.faint).lineLimit(2)
                if let cost = HubTeamText.cost(role) {
                    Text(cost).font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(role.weekTokens == nil ? HubPalette.greenInk : HubPalette.amberInk)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9).fill(HubPalette.window))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(role.state == .needsYou ? Color(hub: 0x6B4A1E) : HubPalette.line))
        .overlay(alignment: .topLeading) {
            // The chart's elbow, from the node above.
            Path { p in
                p.move(to: CGPoint(x: -12, y: -7))
                p.addLine(to: CGPoint(x: -12, y: 14))
                p.addQuadCurve(to: CGPoint(x: -3, y: 19), control: CGPoint(x: -12, y: 19))
            }
            .stroke(Color(hub: 0x3A434B), lineWidth: 1)
        }
        .padding(.leading, CGFloat(level) * 18)
        .accessibilityIdentifier("hub.team.role.\(role.slug)")
    }

    private func proposal(_ p: TeamLive.Proposal, host: String?, ref: HubProjectRef) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Add a role: \(p.name)").font(.system(size: 12.5, weight: .semibold))
            Text(p.why).font(.system(size: 11.5)).foregroundStyle(HubPalette.muted).fixedSize(horizontal: false, vertical: true)
            Text("Budget \(TeamChange.tokens(p.tokens)) tokens a week" + (p.estimatedTokens.map { ", expected \(TeamChange.tokens($0))" } ?? "")
                 + (p.reportsTo.map { " · reports to \($0)" } ?? "") + (p.by.map { " · proposed by \($0)" } ?? ""))
                .font(.system(size: 10.5)).foregroundStyle(HubPalette.faint)
            HStack(spacing: 8) {
                Button("Add \(p.name)") { Task { await teams.answer(p, host: host, ref: ref, add: true) } }
                    .buttonStyle(HubButtonStyle()).accessibilityIdentifier("hub.team.proposal.add.\(p.role)")
                Button("Not now") { Task { await teams.answer(p, host: host, ref: ref, add: false) } }
                    .buttonStyle(HubButtonStyle()).accessibilityIdentifier("hub.team.proposal.notNow.\(p.role)")
            }
            .disabled(teams.busy)
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 9).fill(HubPalette.window))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(HubPalette.amber.opacity(0.45)))
    }

    private func noTeam(_ ref: HubProjectRef) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No team yet: only your conversations.").font(.system(size: 12.5)).foregroundStyle(HubPalette.muted)
            Button("Add a team…") { open(.addTeam(ref)) }.buttonStyle(HubButtonStyle(kind: .primary))
                .accessibilityIdentifier("hub.team.add")
        }
        .padding(.top, 4)
    }

    private func section(_ title: String) -> some View {
        Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(HubPalette.faint)
            .padding(.top, 10)
    }

    private var legend: some View {
        // Each word whole, the line wrapping between them: never wider than the column.
        HubFlow(spacing: 12, lineSpacing: 4) {
            ForEach([("working", TeamLive.State.working), ("needs you", .needsYou), ("waiting", .waiting)], id: \.0) { item in
                HStack(spacing: 4) { Circle().fill(StatusPalette.color(for: HubTeamText.lamp(item.1))).frame(width: 8, height: 8); Text(item.0) }
                    .fixedSize()
            }
            HStack(spacing: 4) { Circle().stroke(HubPalette.muted, lineWidth: 1.5).frame(width: 7, height: 7); Text("resting") }.fixedSize()
        }
        .font(.system(size: 11)).foregroundStyle(HubPalette.faint)
        .padding(.top, 2)
    }
}
