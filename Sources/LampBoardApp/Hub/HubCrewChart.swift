import LampBoardCore
import SwiftUI

/// The team of the project page (approved mock 4): you, your conversations, each
/// role with its life, its run and its cap; the proposed and the unfinished among
/// them; several chosen to be paused or resumed.
struct HubCrewChart: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    @ObservedObject var crew: HubCrew
    let ref: HubProjectRef
    let page: HubProjectPageData
    /// The form under the chart, for a team no lampd runs.
    let addHere: () -> Void
    @State private var filter = CrewChart.Filter.all
    @State private var find = ""
    @State private var all = false
    @State private var choosing = false
    @State private var showsLeft = false
    @State private var chosen: Set<String> = []
    /// The roster's agent filter (T-L29); nil for all.
    @State private var agent: String?
    @State private var bulk = false

    var body: some View {
        let live = teams.team(ref)
        let host = live?.host
        let key = HubCrew.Key(host: host ?? "", project: ref.name, role: nil)
        let nodes = live.map { self.nodes($0.live, crew.teams[key], host: host) } ?? []
        let many = nodes.count > CrewChart.many
        let some = CrewChart.filtered(nodes, filter, find: find, agent: agent)
        let drawn = all || some.count <= CrewChart.shown + 2 ? some : Array(some.prefix(CrewChart.shown))
        VStack(alignment: .leading, spacing: 0) {
            if let wrong = live?.live.problems, !wrong.isEmpty {
                CrewNote(look: .bad, icon: .know, title: "The team could not be read", text: wrong.joined(separator: " ") + " Runs already going are not touched, no new one starts.") {
                    Button("Try again") { teams.reload(ref); if let host { Task { await crew.reload(team: ref.name, host: host) } } }.crew(.plain, .small)
                    Button("Open the file") { model.revealFile?(TeamFormat.entry) }.crew(.plain, .small)
                }
                .padding(.bottom, 8)
            }
            if let problem = crew.problems[key], host != nil { old(problem, crew.teams[key]?.at, host: host ?? "") }
            if let why = crew.teams[key]?.problem { CrewNote(look: .bad, icon: .know, title: "The team's life could not be read", text: why) { retry(host) } }
            if let host, let team = crew.teams[key], let on = team.rolesRun { HubRolesRun(crew: crew, project: ref.name, host: host, on: on, engineOn: team.engineOn ?? false) }
            if let host, crew.teams[key] != nil { HubTeamSetup(crew: crew, project: ref.name, host: host, stamp: crew.teams[key]?.at) }
            let roles = nodes.filter { $0.kind == .role }
            if CrewChart.offersFilters(roles.count) || filter != .all || agent != nil { filters(many: many, agents: CrewChart.agents(roles)) } else { Color.clear.frame(height: 8) }
            VStack(alignment: .leading, spacing: 6) {
                you(page.you)
                ForEach(page.conversations, id: \.id) { conversation($0) }
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(drawn) { node($0, faded: crew.problems[key] != nil && host != nil) }
                }
                let left = live.map { CrewChart.left($0.live, crew.teams[key]) } ?? []
                if showsLeft { ForEach(left) { node($0, faded: false) } }
                if !left.isEmpty { Button(showsLeft ? "Hide those that left" : "\(left.count) left the team") { showsLeft.toggle() }.crew(.ghost, .small).accessibilityIdentifier("hub.crew.left") }
                if drawn.count < some.count { Button("Show the other \(some.count - drawn.count)") { all = true }.crew(.plain, .small) }
            }
            legend
            if let refused = crew.refused { Text(refused).crewWords(12).foregroundStyle(CrewInk.redInk).padding(.top, 6).accessibilityIdentifier("hub.crew.refused") }
            if choosing { choosingRow(host) } else { actions(live?.live, host: host) }
        }
        .frame(maxWidth: 760, alignment: .leading)
        .task(id: key) { if let host { await crew.reload(team: ref.name, host: host) } }
        // Each time the machine says its teams again, its roles' life is read again.
        .onChange(of: live?.live.at) { _, _ in if let host { Task { await crew.reload(team: ref.name, host: host) } } }
    }

    // MARK: - What cannot be read now

    private func old(_ why: String, _ at: Date?, host: String) -> some View {
        let connected = crew.isConnected(host)
        return CrewNote(look: .warn, icon: connected ? .wait : .off, title: connected ? "As of \(at.map { CrewWords.Clock().hm($0) } ?? "never")" : "\(host) does not answer",
                        text: connected ? why : "Its roles are as of \(at.map { CrewWords.Clock().hm($0) } ?? "never"). You cannot stop or pause them from here until it answers.") { retry(host) }
    }

    private func retry(_ host: String?) -> some View {
        Button("Try again") { if let host { Task { await crew.reload(team: ref.name, host: host) } } }.crew(.plain, .small)
    }

    private func filters(many: Bool, agents: [String]) -> some View {
        HStack(spacing: 6) {
            if many { CrewField(label: "Find a role", text: $find, width: 150) }
            ForEach(CrewChart.Filter.allCases, id: \.self) { one in
                Button(one.label) { filter = one }.crew(filter == one ? .on : .plain, .small).accessibilityAddTraits(filter == one ? .isSelected : [])
                    .accessibilityIdentifier("hub.crew.filter.\(one.rawValue)")
            }
            // Paperclip's harness filter: only where the team has more than one agent.
            if agents.count > 1 || agent != nil {
                CrewPick(label: "Agent", value: $agent, choices: [(String?.none, "All agents")] + agents.map { (String?.some($0), $0) })
                    .frame(width: 160).accessibilityIdentifier("hub.crew.filter.agent")
            }
        }
        .padding(.bottom, 8)
    }

    // MARK: - The nodes (`.tn`)

    private func you(_ line: String) -> some View {
        CrewNodeFrame(level: 0, frame: .plain, fill: HubPalette.accentSoft, stroke: CrewInk.accentLine) {
            CrewLamp(lamp: .waiting).padding(.top, 3)
        } content: {
            Text("You").css(13, .semibold)
            Text(line).css(12).foregroundStyle(HubPalette.muted)
        }
    }

    private func conversation(_ c: HubProjectPageData.Conversation) -> some View {
        CrewNodeFrame(level: 1, frame: c.status == .awaiting ? .awaiting : c.status == .working ? .working : .plain) {
            MockLamp(status: c.status).padding(.top, 3)
        } content: {
            (Text(c.name + (c.mine ? " " : "")).font(.system(size: 13, weight: .semibold))
                + Text(c.mine ? "your conversation" : "").font(.system(size: 11.5)).foregroundColor(CrewInk.faint)).css(13, .semibold).truncationMode(.tail)
            Text(c.line).css(12).foregroundStyle(HubProjectPage.stateColor(c.status))
        }
        .modifier(HubNodeGestures(model: model, id: c.id) { model.openConversation(c.id) })
        .accessibilityIdentifier("hub.project.conversation.\(c.id.prefix(8))")
    }

    private func node(_ node: CrewChart.Node, faded: Bool) -> some View {
        CrewNodeFrame(level: node.level, frame: node.frame, selected: choosing && chosen.contains(node.slug)) {
            if choosing, node.kind == .role { check(chosen.contains(node.slug)) } else { CrewLamp(lamp: node.lamp).padding(.top, 3) }
        } content: {
            HStack(spacing: 9) {
                (Text(node.name + " ").font(.system(size: 13, weight: .semibold)) + Text(node.badge).font(.system(size: 11.5)).foregroundColor(CrewInk.faint))
                    .css(13, .semibold).truncationMode(.tail)
                Spacer(minLength: 4)
                Text(HubProjectRow.machine(ref.host)).font(.system(size: 10, weight: .semibold)).foregroundStyle(CrewInk.faint)
                    .padding(.horizontal, 5).frame(minWidth: 16, minHeight: 16)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(HubPalette.line2, lineWidth: 1))
            }
            Text((faded ? lastHeard : "") + node.text).crewWords(12, node.tone == .awaiting ? .semibold : .regular).foregroundStyle(CrewInk.tone(node.tone))
            if !node.how.isEmpty { Text(node.how).crewWords(11.5).foregroundStyle(CrewInk.faint) }
            if let boss = node.boss { Text(boss).crewWords(12).foregroundStyle(HubPalette.amberInk) }
            if let lost = node.lost { Text(lost).crewWords(12).foregroundStyle(CrewInk.redInk) }
            if let cost = node.cost { Text(cost).crewWords(11.5, .medium).foregroundStyle(CrewInk.heat(node.heat)) }
        }
        .opacity(faded ? 0.5 : 1)
        .modifier(HubNodeGestures(model: model, id: node.session.flatMap { model.deps.store.state.sessions[$0] == nil ? nil : $0 }) { press(node) })
        .accessibilityIdentifier("hub.project.role.\(node.slug)")
    }

    private var lastHeard: String {
        let key = HubCrew.Key(host: teams.team(ref)?.host ?? "", project: ref.name, role: nil)
        return crew.teams[key].map { "last heard \(CrewWords.Clock().hm($0.at)) · " } ?? ""
    }

    private func press(_ node: CrewChart.Node) {
        guard !choosing else {
            guard node.kind == .role else { return }
            chosen = chosen.contains(node.slug) ? chosen.subtracting([node.slug]) : chosen.union([node.slug])
            return
        }
        switch node.kind {
        // A team no lampd runs has no life to show: its last run, as it was.
        case .role: teams.page = teams.team(ref)?.host == nil ? .roleRun(ref, node.slug) : .role(ref, node.slug)
        case .proposal, .draft: teams.page = .role(ref, node.id)
        }
    }

    private func check(_ on: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(on ? HubPalette.accent : HubPalette.window)
            RoundedRectangle(cornerRadius: 5).strokeBorder(on ? HubPalette.accent : HubPalette.line2, lineWidth: 1.5)
            if on { CrewGlyph(icon: .check, size: 12).foregroundStyle(HubPalette.window) }
        }
        .frame(width: 18, height: 18).padding(.leading, -2)
    }

    private var legend: some View {
        HubFlow(spacing: 14, lineSpacing: 6) {
            ForEach(CrewChart.legend, id: \.word) { item in
                HStack(spacing: 5) { CrewLamp(lamp: item.lamp, size: 9); Text(item.word).css(11.5) }.fixedSize()
            }
        }
        .foregroundStyle(CrewInk.faint)
        .padding(.horizontal, 2).padding(.top, 10).padding(.bottom, 8)
    }

    // MARK: - Under the chart

    private func actions(_ live: TeamLive?, host: String?) -> some View {
        HubFlow(spacing: 6, lineSpacing: 6) {
            Button("+ Add role") { addRole() }.crew(.plain, .acts).accessibilityIdentifier("hub.project.addRole")
            Button("Change team…") { teams.open(.changeTeam(ref), from: .project(ref)) }.crew(.plain, .acts).accessibilityIdentifier("hub.project.changeTeam")
            if host != nil {
                Button("Choose several") { choosing = true; chosen = [] }.crew(.ghost, .acts).accessibilityIdentifier("hub.crew.choose")
                if live?.projectStopped == true {
                    Button("Resume the project") { teams.act(TeamAction(verb: .resume, project: ref.name), ref: ref) }.crew(.primary, .acts)
                } else {
                    // The question the project's menu asks: nothing new starts; a turn that runs is not cut.
                    Button("Pause the project") { teams.stopAsk = ref }.crew(.ghost, .acts).accessibilityIdentifier("hub.crew.pauseProject")
                }
            }
        }
        .padding(.top, 14)
    }

    private func addRole() {
        guard let host = teams.team(ref)?.host else { return addHere() }
        Self.setUp(ref, host: host, teams: teams, crew: crew)
    }

    /// A role begun on its machine, and its page opened once it is there.
    static func setUp(_ ref: HubProjectRef, host: String, teams: HubTeams, crew: HubCrew) {
        let id = UUID().uuidString.lowercased()
        Task {
            let answer = await crew.act(.init(.draftNew, project: ref.name, text: "new role", draft: id), host: host)
            if answer?.ok == true { teams.page = .role(ref, "draft:" + id) }
        }
    }

    private func nodes(_ live: TeamLive, _ team: CrewTeam?, host: String?) -> [CrewChart.Node] {
        var awake: [String: CrewChart.Awake] = [:]
        for role in live.roles {
            let director = live.mode == .org && role.slug == live.director
            guard let id = director ? live.directorSession ?? role.session : role.session, let session = model.deps.store.state.sessions[id] else { continue }
            guard director || session.status != .idle else { continue }
            awake[role.slug] = .init(lamp: Self.lamp(session.status), text: director ? HubProjectRow.line(session) : ProjectPage.state(session.status))
        }
        let drafts = (team?.drafts ?? []).map { draft in
            CrewChart.Draft(id: draft.id, name: draft.text("name"), agent: AgentChoice(RoleSettings.Agent(rawValue: draft.text("agent")) ?? .claude).label,
                            saved: CrewWords.Clock().day(draft.savedAt, now: HubClock.now()).replacingOccurrences(of: "Yesterday", with: "yesterday"))
        }
        return CrewChart.nodes(live, crew: team, awake: awake, drafts: drafts, machine: host ?? "this Mac")
    }

    static func lamp(_ status: SessionStatus) -> CrewWords.Lamp {
        switch status {
        case .idle: return .idle
        case .working: return .working
        case .awaiting: return .awaiting
        case .ready: return .ready
        case .waiting: return .waiting
        case .failed: return .stopped
        }
    }

    private func choosingRow(_ host: String?) -> some View {
        HStack(spacing: 6) {
            Button("Pause \(chosen.count)") { several(.pause, host) }.crew(.primary, .acts).disabled(chosen.isEmpty || host == nil)
            Button("Resume \(chosen.count)") { several(.resume, host) }.crew(.plain, .acts).disabled(chosen.isEmpty || host == nil)
            // Paperclip's bulk settings sheet: one model for the chosen roles of one agent (T-L29).
            Button("Settings for \(chosen.count)…") { bulk = true }.crew(.plain, .acts).disabled(chosen.isEmpty || host == nil)
                .accessibilityIdentifier("hub.crew.bulkSettings")
                .sheet(isPresented: $bulk) {
                    if let host, let live = teams.team(ref)?.live {
                        HubCrewBulkSheet(crew: crew, project: ref.name, host: host,
                                         chosen: live.roles.filter { chosen.contains($0.slug) }.map { role in (slug: role.slug, name: role.name, agent: RoleSettings.Agent(rawValue: role.agent) ?? .command, label: role.agentLabel) }) {
                            bulk = false
                            choosing = false
                        }
                    }
                }
            Button("Cancel") { choosing = false }.crew(.ghost, .acts).keyboardShortcut(.cancelAction)
        }
        .padding(.top, 14)
    }

    private func several(_ verb: CrewAsk.Verb, _ host: String?) {
        guard let host else { return }
        let slugs = chosen.sorted()
        choosing = false
        Task {
            var done = 0
            for slug in slugs { if await crew.act(.init(verb, project: ref.name, role: slug), host: host)?.ok == true { done += 1 } }
            crew.show("\(done)" + (verb == .pause ? " paused" : " resumed"))
        }
    }
}

/// A node's frame (`.tn`): its lamp, its lines, the elbow from the node above, and
/// the sweep under a working one.
struct CrewNodeFrame<Mark: View, Content: View>: View {
    let level: Int
    var frame: CrewChart.Frame = .plain
    var fill: Color = HubPalette.window
    var stroke: Color?
    var selected = false
    @ViewBuilder let mark: () -> Mark
    @ViewBuilder let content: () -> Content
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            mark().frame(width: 14, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 1, content: content).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 9).fill(selected || hovering && stroke == nil ? HubPalette.panel : fill))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(border, style: StrokeStyle(lineWidth: 1, dash: frame == .ghost ? [3, 2] : [])))
        .overlay(alignment: .bottom) { if frame == .working { HubSweep().padding(.horizontal, 10).padding(.bottom, 3) } }
        .overlay(alignment: .topLeading) {
            if level > 0 {
                GeometryReader { geo in
                    let h = geo.size.height / 2 + 7
                    Path { p in
                        p.move(to: CGPoint(x: 0.5, y: 0))
                        p.addLine(to: CGPoint(x: 0.5, y: h - 5))
                        p.addQuadCurve(to: CGPoint(x: 5.5, y: h - 0.5), control: CGPoint(x: 0.5, y: h - 0.5))
                        p.addLine(to: CGPoint(x: 9, y: h - 0.5))
                    }
                    .stroke(HubPalette.line2, lineWidth: 1)
                    .offset(x: -12, y: -7)
                }
            }
        }
        .padding(.leading, CGFloat(min(2, level)) * 24)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private var border: Color {
        if let stroke { return stroke }
        if selected { return HubPalette.accent }
        switch frame {
        case .plain, .working: return hovering ? HubPalette.line2 : HubPalette.line
        case .awaiting: return CrewInk.amberLine
        case .failed: return CrewInk.redLine
        case .ghost: return CrewInk.accentLine
        }
    }
}
