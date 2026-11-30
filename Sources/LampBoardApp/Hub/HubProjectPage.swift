import LampBoardCore
import SwiftUI

/// What the project page shows, worked out once for the view and the tests' report.
@MainActor
struct HubProjectPageData {
    struct Conversation {
        let id: String
        let name: String
        let status: SessionStatus
        let line: String
        /// «your conversation» beside the name: said only beside a team's agents.
        let mine: Bool
    }
    struct Node {
        let slug: String
        let level: Int
        let name: String
        let badge: String
        /// The lamp: the director's own conversation's when it runs, else the role's state.
        let lamp: SessionStatus
        let stateText: String
        let how: String
        let cost: String?
        let isDirector: Bool
        let needsYou: Bool
        let working: Bool
        let session: String?
    }

    let meta: [String]
    let goal: String?
    let teamHeading: String
    let hasTeam: Bool
    let you: String
    let conversations: [Conversation]
    let nodes: [Node]
    let needsHeading: String
    let open: [RegistroInboxJSON.RowPayload]
    let fyi: [RegistroInboxJSON.RowPayload]
    let rules: [(label: String, value: String)]
    let account: String

    init(teams: HubTeams, store: StateStore, inbox: HubInboxFeed?, ref: HubProjectRef, charter: ProjectPage.Charter) {
        let live = teams.team(ref)?.live
        let rows = (inbox?.inbox?.rows ?? []).filter { $0.project == ref.name }
        let needs = rows.filter { $0.section == "needsYou" }
        let broken = rows.filter { $0.section == "broken" }
        meta = ProjectPage.meta(host: ref.host, team: live, account: charter.account, folder: ref.root,
                                home: ref.host == nil ? AppConfig.homeDirectory.path : nil)
        goal = charter.goal
        teamHeading = ProjectPage.teamHeading(live)
        hasTeam = live != nil
        let here = store.state.sessions.values.filter { $0.workspace.path == ref.root && $0.workspace.host == ref.host }
            .sorted { $0.updatedAt > $1.updatedAt }
        you = ProjectPage.you(needs: needs.count, team: live != nil, conversations: here.count)
        // With a team, each conversation of the person's says its line; alone, its state.
        // A role's own conversation is its node, not one of the person's.
        let agents = live.map(ProjectPage.teamSessions) ?? []
        conversations = here.filter { !agents.contains($0.id) }
            .map { Conversation(id: $0.id, name: $0.displayName, status: $0.status,
                                line: live == nil ? ProjectPage.state($0.status) : HubProjectRow.line($0), mine: live != nil) }
        nodes = live.map { live in
            ProjectPage.nodes(live).map { node in
                // The director's node is its conversation while it runs, as the mock draws it.
                let id = node.isDirector ? live.directorSession : live.roles.first { $0.slug == node.slug }?.session
                let session = id.flatMap { store.state.sessions[$0] }
                // A role's: its conversation's lamp and state while it is not at rest (the mock's `liveStatus`).
                let awake = node.isDirector ? session : session.flatMap { $0.status == .idle ? nil : $0 }
                let lamp = awake?.status ?? HubTeamText.lamp(node.state)
                return Node(slug: node.slug, level: node.level, name: node.name, badge: node.badge, lamp: lamp,
                            stateText: awake.map { node.isDirector ? HubProjectRow.line($0) : lamp == HubTeamText.lamp(node.state) ? node.stateText : ProjectPage.state($0.status) }
                                ?? node.stateText, how: node.how, cost: node.cost,
                            isDirector: node.isDirector, needsYou: lamp == .awaiting, working: lamp == .working, session: session?.id)
            }
        } ?? []
        needsHeading = ProjectPage.needsHeading(needs: needs.count, broken: broken.filter { $0.phase != "back" }.count)
        open = broken + needs
        fyi = rows.filter { $0.section == "fyi" }
        rules = ProjectPage.rules(team: live, charter: charter)
        account = live?.account ?? charter.account ?? "default"
    }

    /// The page in words and measures, for the tests' report and the screenshots' mock.
    var report: [String: Any] {
        [
            "meta": meta, "goal": goal ?? NSNull(), "teamHeading": teamHeading, "you": you, "needsHeading": needsHeading,
            "conversations": conversations.map { ["id": $0.id, "name": $0.name, "lamp": $0.status.rawValue, "line": $0.line] },
            "nodes": nodes.map { ["level": $0.level, "name": $0.name, "badge": $0.badge, "lamp": $0.lamp.rawValue, "state": $0.stateText,
                                  "how": $0.how, "cost": $0.cost ?? NSNull(), "director": $0.isDirector,
                                  "session": $0.session ?? NSNull()] as [String: Any] },
            "tree": ["You: " + you] + conversations.map { "  \($0.name)" + ($0.mine ? " [your conversation]" : " [\($0.line)]") } + nodes.map { node in
                String(repeating: "  ", count: node.level) + "\(node.name) [\(node.badge)] \(node.stateText) · \(node.how)"
                    + (node.cost.map { " · \($0)" } ?? "")
            },
            "items": open.map { ["title": $0.title, "section": $0.section, "mark": $0.mark, "time": HubInboxText.time($0, now: Date()),
                                 "phase": $0.phase ?? "", "deadline": $0.deadline != nil] as [String: Any] },
            "fyi": fyi.map { ["title": $0.title, "section": $0.section, "mark": $0.mark, "time": HubInboxText.time($0, now: Date())] },
            "rules": rules.map { [$0.label, $0.value] },
        ]
    }
}

/// The project page at the centre (the approved mock's `projView`), opened by
/// a click on a project in the column: its name and line, its goal, its team as
/// an org chart with the director on top and each role's state, what waits on
/// the person here, the FYI, the rules. Drawn to the mock's measures.
struct HubProjectPage: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    @ObservedObject var store: StateStore
    @ObservedObject var inbox: HubInboxFeed
    let ref: HubProjectRef
    @State private var charter = ProjectPage.Charter()
    /// The mock's inline «+ Add role» form, open under the chart.
    @State private var adding = false

    var body: some View {
        let page = HubProjectPageData(teams: teams, store: store, inbox: inbox, ref: ref, charter: charter)
        let stopped = teams.team(ref)?.live.projectStopped == true
        VStack(spacing: 0) {
            header
            // The mock's `.stopbanner` and `.confirm`.
            if stopped { stopBanner }
            if teams.stopAsk == ref { stopConfirm }
            if teams.addedPaused.contains(ref) {
                RecNote(tone: .plain, icon: .pause, title: "The new roles are paused", text: "They were added paused, with their recurring work. Recurring work is turned on in Recurring.") {
                    Button("Resume all") {
                        teams.act(TeamAction(verb: .rolesResume, project: ref.name), ref: ref)
                        teams.addedPaused.remove(ref)
                    }
                    .buttonStyle(RecButtonStyle(kind: .primary)).accessibilityIdentifier("hub.project.resumeAll")
                }
                .padding(.horizontal, 24).padding(.top, 12)
            }
            ScrollViewReader { reader in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(ref.name).tracking(-0.2).css(20, .bold).foregroundStyle(HubPalette.ink)
                    // 10 apart in the mock; 9.75 here, where each word's width is rounded up to a pixel.
                    HStack(spacing: 9.75) {
                        ForEach(Array(page.meta.enumerated()), id: \.offset) { index, part in
                            if index > 0 { Text("·") }
                            Text(part)
                        }
                    }
                    .css(12.5).foregroundStyle(HubPalette.muted)
                    .padding(.top, 4).padding(.bottom, 10)
                    goal(page.goal).padding(.bottom, 14)
                    teamSection(page).id("team")
                    needsSection(page).id("needs")
                    if !page.fyi.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            MockSectionHeading(title: "FYI", withLink: false) { EmptyView() }
                            list(page.fyi)
                        }
                        .padding(.bottom, 16)
                    }
                    recurring(page, stopped: stopped).id("recurring")
                    if let skills = model.deps.skills {
                        HubCraftSection(skills: skills, teams: teams, ref: ref, host: teams.team(ref)?.host ?? ref.host) {
                            let host = teams.team(ref)?.host ?? ref.host ?? ""
                            skills.opened(list: true)
                            teams.page = .craft(.skills(host, ref))
                        }
                    }
                    rulesSection(page).id("rules")
                }
                .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // «+ Add role» of the team column opens the form here (P30).
            .onChange(of: model.addingRole, initial: true) { _, asked in
                guard asked == ref else { return }
                adding = true
                model.addingRole = nil
            }
            .onChange(of: model.projectScroll) { _, to in
                guard let to else { return }
                reader.scrollTo(to, anchor: .top)
                model.projectScroll = nil
            }
            }
        }
        .background(HubPalette.window)
        .foregroundStyle(HubPalette.ink)
        .accessibilityIdentifier("hub.project.page")
        .task(id: ref) { charter = await Self.charter(ref) }
        .onAppear { teams.reload(ref) }
    }

    // MARK: - Header (`.chead`)

    private var header: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(ref.name).css(13, .semibold)
                Text("Project").css(12).foregroundStyle(HubPalette.muted)
                Spacer(minLength: 8)
                HStack(spacing: 3.59) {
                    Button("Resume a past conversation…") { model.resumeAsked = ProjectList.key(path: ref.root, host: ref.host) }
                        .buttonStyle(MockButtonStyle()).accessibilityIdentifier("hub.project.resume")
                    Menu {
                        MenuEntriesView(entries: Menus.starts([.keepsRunning, .endsWhenClosed],
                                                              accounts: NewSession.Account.found(in: AppConfig.homeDirectory.path),
                                                              on: ref.host, startsIn: Preferences().sessionPermissions)) { command in
                            switch command {
                            case .start(let plan):
                                model.startSession(folder: ref.root, host: ref.host, keepsRunning: plan.keepsRunning,
                                                   permissions: plan.permissions, account: plan.account)
                            case .newSessionHere: model.openNewSession?(ref.host, ref.root)
                            default: break
                            }
                        }
                    } label: {
                        Text("New session ▾")
                    }
                    .menuStyle(.button).buttonStyle(MockButtonStyle(kind: .primary)).menuIndicator(.hidden).fixedSize()
                    .accessibilityIdentifier("hub.project.newSession")
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Rectangle().fill(HubPalette.line).frame(height: 1)
        }
        .background(HubPalette.window)
    }

    private var stopBanner: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5).strokeBorder(Color(hub: 0xF7C2BB), lineWidth: 1.4).frame(width: 9, height: 9)
                .frame(width: 14, height: 14)
            Text("This team is stopped. Nothing new starts in \(ref.name); its deadlines wait.").css(12.5)
            Spacer(minLength: 8)
            Button(ActionName.resumeTeam.label) { teams.act(TeamAction(verb: .resume, project: ref.name), ref: ref) }
                .buttonStyle(MockButtonStyle()).accessibilityIdentifier("hub.project.resumeTeam")
        }
        .foregroundStyle(Color(hub: 0xF7C2BB))
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Color(hub: 0x3A2224))
        .overlay(alignment: .bottom) { Rectangle().fill(Color(hub: 0x5A3034)).frame(height: 1) }
        .accessibilityIdentifier("hub.project.stopped")
    }

    private var stopConfirm: some View {
        HStack(spacing: 8) {
            Text("Stop the \(ref.name) team? Nothing new starts there; a turn already running is not interrupted. The other projects go on.").css(12.5)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Stop this team") { teams.act(TeamAction(verb: .stop, project: ref.name), ref: ref) }
                .buttonStyle(MockWarnButtonStyle()).accessibilityIdentifier("hub.project.stopTeam")
            Button("Cancel") { teams.stopAsk = nil }.buttonStyle(MockButtonStyle())
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Color(hub: 0x2A1C1E))
        .overlay(alignment: .bottom) { Rectangle().fill(Color(hub: 0x5A3034)).frame(height: 1) }
    }

    @ViewBuilder private func goal(_ goal: String?) -> some View {
        if let goal {
            (Text("Goal").font(.system(size: 13, weight: .semibold)).foregroundColor(HubPalette.ink) + Text(" · " + goal))
                .css(13, lines: nil).foregroundStyle(HubPalette.inkSoft)
        } else {
            HStack(spacing: 0) {
                (Text("Goal").font(.system(size: 13, weight: .semibold)).foregroundColor(HubPalette.ink) + Text(" · not set yet. "))
                    .css(13).foregroundStyle(HubPalette.inkSoft)
                Button("Add a goal") { model.revealFile?("CLAUDE.md") }.buttonStyle(MockLinkStyle(size: 13, weight: .regular))
                    .accessibilityIdentifier("hub.project.addGoal")
            }
        }
    }

    // MARK: - Team (`.ttree`)

    private func teamSection(_ page: HubProjectPageData) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MockSectionHeading(title: page.teamHeading, withLink: page.hasTeam) {
                if page.hasTeam, teams.team(ref)?.host != nil {
                    Button("Add a ready-made team") { teams.page = .craft(.gallery(ref)) }.buttonStyle(MockLinkStyle())
                        .accessibilityIdentifier("hub.project.readyMadeMore")
                }
                if page.hasTeam {
                    Button("How it works") { model.openTeamHow(ref) }.buttonStyle(MockLinkStyle())
                        .accessibilityIdentifier("hub.project.howItWorks")
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                you(page.you)
                ForEach(page.conversations, id: \.id) { conversation($0) }
                if page.hasTeam {
                    ForEach(page.nodes, id: \.slug) { role($0) }
                    legend
                    if adding { HubAddRoleForm(teams: teams, ref: ref, account: page.account) { adding = false } }
                    HStack(spacing: 3.49) {
                        Button("+ Add role") { adding.toggle() }
                            .buttonStyle(MockButtonStyle(kind: .ghost)).accessibilityIdentifier("hub.project.addRole")
                        Button("Change team…") { teams.open(.changeTeam(ref), from: .project(ref)) }
                            .buttonStyle(MockButtonStyle(kind: .ghost)).accessibilityIdentifier("hub.project.changeTeam")
                    }
                    .padding(.top, 8 + 6 + 8 - 6).padding(.trailing, 2).padding(.bottom, 6)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("No team yet: only your conversations.").css(12.5).foregroundStyle(HubPalette.muted)
                        Button("Add a ready-made team") { teams.page = .craft(.gallery(ref)) }
                            .buttonStyle(MockButtonStyle(kind: .ghost)).padding(.top, 8).accessibilityIdentifier("hub.project.readyMade")
                        Button("Add a team…") { teams.open(.addTeam(ref), from: .project(ref)) }
                            .buttonStyle(MockButtonStyle(kind: .primary)).padding(.top, 8)
                            .accessibilityIdentifier("hub.project.addTeam")
                    }
                    .padding(.trailing, 2).padding(.vertical, 6)
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
        }
        .padding(.bottom, 16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.project.team")
    }

    private func you(_ line: String) -> some View {
        HubTreeNode(level: 0, border: Color(hub: 0x33526F), fill: HubPalette.accentSoft, working: false) {
            Circle().fill(HubPalette.accent).frame(width: 9, height: 9).padding(.top, 4)
        } content: {
            Text("You").css(12.5, .semibold)
            Text(line).css(11.5).foregroundStyle(HubPalette.muted)
        }
    }

    private func conversation(_ c: HubProjectPageData.Conversation) -> some View {
        HubTreeNode(level: 1, border: c.status == .awaiting ? Color(hub: 0x6B4A1E) : HubPalette.line, fill: HubPalette.window,
                        working: c.status == .working) {
                MockLamp(status: c.status).padding(.top, 2)
            } content: {
                (Text(c.name + (c.mine ? " " : "")).font(.system(size: 12.5, weight: .semibold))
                    + Text(c.mine ? "your conversation" : "").font(.system(size: 11)).foregroundColor(HubPalette.faint))
                    .css(12.5, .semibold).truncationMode(.tail)
                Text(c.line).css(11.5).foregroundStyle(Self.stateColor(c.status))
            }
        .modifier(HubNodeGestures(model: model, id: c.id) { model.openConversation(c.id) })
        .accessibilityIdentifier("hub.project.conversation.\(c.id.prefix(8))")
    }

    private func role(_ node: HubProjectPageData.Node) -> some View {
        HubTreeNode(level: node.level, border: node.needsYou ? Color(hub: 0x6B4A1E) : HubPalette.line,
                        fill: HubPalette.window, working: node.working) {
                MockLamp(status: node.lamp).padding(.top, 2)
            } content: {
                (Text(node.name + " ").font(.system(size: 12.5, weight: .semibold))
                    + Text(node.badge).font(.system(size: 11)).foregroundColor(HubPalette.faint))
                    .css(12.5, .semibold).truncationMode(.tail)
                Text(node.stateText).css(11.5, lines: nil).foregroundStyle(Self.stateColor(node.lamp))
                Text(node.how).css(10.5, lines: nil).foregroundStyle(HubPalette.faint)
                if let cost = node.cost {
                    Text(cost).css(10.5, .medium).foregroundStyle(node.isDirector ? HubPalette.amberInk : HubPalette.greenInk)
                }
            }
        .modifier(HubNodeGestures(model: model, id: node.session) {
            // A live conversation opens; a role at rest shows its last run, read only (the mock's `runView`).
            if let id = node.session { model.openConversation(id) } else { teams.page = .roleRun(ref, node.slug) }
        })
        .accessibilityIdentifier("hub.project.role.\(node.slug)")
    }

    /// `.tn .st` and its colours by state.
    static func stateColor(_ status: SessionStatus) -> Color {
        switch status {
        case .working: return Color(hub: 0xF5D27A)
        case .awaiting: return Color(hub: 0xFFB27A)
        case .failed: return Color(hub: 0xF7C2BB)
        case .ready: return Color(hub: 0x8FE3AE)
        case .idle, .waiting: return HubPalette.muted
        }
    }

    private var legend: some View {
        HubFlow(spacing: 12, lineSpacing: 6) {
            ForEach([("working", SessionStatus.working), ("needs you", .awaiting), ("waiting", .waiting)], id: \.0) { item in
                legendItem(Circle().fill(MockLamp.color(item.1)).frame(width: 8, height: 8), item.0)
            }
            legendItem(Circle().strokeBorder(MockLamp.color(.idle), lineWidth: 2).frame(width: 5, height: 5), "resting")
        }
        .foregroundStyle(HubPalette.faint)
        .padding(.top, 6).padding(.horizontal, 2)
    }

    /// `.tlegend span`: the mark sitting on the text's baseline, then the word.
    private func legendItem<M: View>(_ mark: M, _ word: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            mark.alignmentGuide(.firstTextBaseline) { $0[.bottom] }
            Text(word).font(.system(size: 11))
        }
        .frame(height: MockLine.box(11))
        .fixedSize()
    }

    // MARK: - What waits here (`.pplist` of `.irow`)

    private func needsSection(_ page: HubProjectPageData) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MockSectionHeading(title: page.needsHeading) {
                Button("See in Inbox") { inbox.showOnly(ref.name); model.choose(HubModel.inboxId) }.buttonStyle(MockLinkStyle())
                    .accessibilityIdentifier("hub.project.seeInInbox")
            }
            if !page.open.isEmpty { list(page.open) }
        }
        .padding(.bottom, 16)
    }

    private func list(_ rows: [RegistroInboxJSON.RowPayload]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { Rectangle().fill(HubPalette.hairline).frame(height: 1) }
                HubProjectItemRow(row: row) {
                    inbox.chosen = row.id
                    model.choose(HubModel.inboxId)
                }
            }
        }
        .padding(1)
        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line, lineWidth: 1))
    }

    // MARK: - Recurring (parity mock 6)

    /// Shown where a machine keeps some, or could: elsewhere nothing is said of it.
    @ViewBuilder private func recurring(_ page: HubProjectPageData, stopped: Bool) -> some View {
        if let recurring = model.deps.recurring, !recurring.rows(ref.name).isEmpty || teams.team(ref)?.host != nil {
            HubRecurringSection(recurring: recurring, project: ref.name, stopped: stopped,
                                pause: teams.team(ref)?.host == nil ? nil : {
                                    if stopped { teams.act(TeamAction(verb: .resume, project: ref.name), ref: ref) } else { teams.stopAsk = ref }
                                },
                                all: { model.openRecurring() }, open: { model.openRecurring(.routine($0)) })
        }
    }

    // MARK: - Rules (`.charter`)

    private func rulesSection(_ page: HubProjectPageData) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MockSectionHeading(title: "Rules") {
                Button("Edit") { model.revealFile?("CLAUDE.md") }.buttonStyle(MockLinkStyle())
            }
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(page.rules, id: \.label) { rule in
                    GridRow {
                        Text(rule.label).css(12.5).foregroundStyle(HubPalette.muted).frame(width: 150, alignment: .leading)
                        Text(rule.value).css(12.5, lines: nil).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 11)
            .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line, lineWidth: 1))
        }
        .padding(.bottom, 16)
    }

    // MARK: - Data

    /// CLAUDE.md read off the main thread, here or on its machine.
    static func charter(_ ref: HubProjectRef) async -> ProjectPage.Charter {
        let path = ref.root + "/CLAUDE.md"
        let text: String?
        if let host = ref.host {
            text = await ProjectSource.ssh(host, NewSession.posix("head -c 65536 " + NewSession.shellQuoted(path) + " 2>/dev/null"))
        } else {
            text = await Task.detached { Self.readHere(path) }.value
        }
        return ProjectPage.charter(claudeMD: text ?? "")
    }

    nonisolated static func readHere(_ path: String) -> String? {
        (try? Data(contentsOf: URL(fileURLWithPath: path)).prefix(65_536)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// What the page says, for the tests' report: the lines it draws.
    static func report(teams: HubTeams, store: StateStore, inbox: HubInboxFeed?, ref: HubProjectRef) -> [String: Any] {
        let charter = ref.host == nil ? ProjectPage.charter(claudeMD: readHere(ref.root + "/CLAUDE.md") ?? "") : .init()
        var out = HubProjectPageData(teams: teams, store: store, inbox: inbox, ref: ref, charter: charter).report
        out["title"] = ref.name
        return out
    }
}

/// A conversation's node on the project page does what its line in the column does:
/// the same card, menu and drag; its context and time on hover, at the right.
struct HubNodeGestures: ViewModifier {
    @ObservedObject var model: HubModel
    let id: String?
    let open: () -> Void
    @State private var hovering = false

    func body(content: Content) -> some View {
        // A tap and not a Button: a Button that can be dragged may keep the click.
        gestures(content.contentShape(Rectangle()).onTapGesture(perform: open))
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { open() }
    }

    @ViewBuilder private func gestures<V: View>(_ content: V) -> some View {
        if let id, let session = model.deps.store.state.sessions[id], let row = model.row(of: id),
           let member = row.members.first(where: { $0.id == id }), let actions = model.rowActions?() {
            let card = ColumnRow(id: id, workspace: session.workspace, sessions: [session], alias: member.name)
            content
                .overlay(alignment: .topTrailing) {
                    if hovering { HubProjectRow.time(session, host: session.workspace.host).padding(.trailing, 10).padding(.top, 9).allowsHitTesting(false) }
                }
                .onHover { hovering = $0 }
                .onDrag { actions.mention?(card) ?? NSItemProvider() }
                .contextMenu {
                    HubConversationMenu(member: member, row: row,
                                        director: row.sessions.first { model.deps.teams?.directors.contains($0.id) == true }?.id, actions: actions)
                }
                .tooltip(RowSummary.of(card, now: Date(), revealable: false, place: .hubConversation))
        } else {
            content
        }
    }
}

/// A node of the chart (`.tn`): its lamp, its lines, its frame, the elbow from
/// the node above (`.tn.l1::before`), and the sweep under a working one.
struct HubTreeNode<Mark: View, Content: View>: View {
    let level: Int
    let border: Color
    let fill: Color
    let working: Bool
    @ViewBuilder let mark: () -> Mark
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            mark().frame(width: 14, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 1, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 9).fill(fill))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(border, lineWidth: 1))
        .overlay(alignment: .bottom) { if working { HubSweep().padding(.horizontal, 10).padding(.bottom, 4) } }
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
        .padding(.leading, CGFloat(level) * 26)
        .contentShape(Rectangle())
    }
}

/// The mock's `sweep`: a short light running along the bottom of a working node.
struct HubSweep: View {
    @State private var phase = -0.4

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            LinearGradient(colors: [.clear, Color(hub: 0xFABF29), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: w * 0.4, height: 2)
                .offset(x: w * 0.6 * phase)
        }
        .frame(height: 2)
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .onAppear {
            guard !AppConfig.isUsingHomeOverride else { phase = 0.5; return }
            withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { phase = 1.4 }
        }
    }
}

/// An Inbox item of the project (`.irow` in `.pplist`): its mark, its title,
/// the project, the time on the right.
struct HubProjectItemRow: View {
    let row: RegistroInboxJSON.RowPayload
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 10) {
                mark.frame(width: 14, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.title).css(13, .semibold, lines: nil).foregroundStyle(HubPalette.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text(row.project + (row.count > 1 ? " · ×\(row.count)" : "") + (row.maybeAnswered ? " · maybe answered" : ""))
                        .css(12).foregroundStyle(HubPalette.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(HubInboxText.time(row, now: Date())).css(11.5).monospacedDigit().foregroundStyle(timeColor).padding(.top, 1)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(hovering ? Color.white.opacity(0.03) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier("hub.project.item.\(row.id)")
    }

    @ViewBuilder private var mark: some View {
        switch (row.section, row.mark) {
        case ("needsYou", _):
            RoundedRectangle(cornerRadius: 1).fill(HubPalette.amber).frame(width: 8, height: 8).rotationEffect(.degrees(45))
                .padding(.leading, 1).padding(.top, 4)
        case ("broken", "hollow"):
            Circle().strokeBorder(HubPalette.red, lineWidth: 2).frame(width: 9, height: 9).padding(.top, 4)
        case ("broken", "green"):
            Circle().fill(HubPalette.green).frame(width: 9, height: 9).padding(.top, 4)
        case ("broken", _):
            Circle().fill(HubPalette.red).frame(width: 9, height: 9).padding(.top, 4)
        default:
            Circle().fill(HubPalette.faint).frame(width: 5, height: 5).padding(.top, 7).padding(.leading, 2)
        }
    }

    private var timeColor: Color {
        switch (row.section, row.phase) {
        case ("broken", "back"?): return HubPalette.greenInk
        case ("broken", _): return Color(hub: 0xF7C2BB)
        // Due: a deadline less than two hours away, as the mock colours it.
        case ("needsYou", _) where (row.deadline?.timeIntervalSinceNow ?? .infinity) < 7200: return HubPalette.amberInk
        default: return HubPalette.faint
        }
    }
}

/// The mock's `.addrole2`: a role's name, its agent, when it wakes, how it runs,
/// its permissions and its cap, the account from the project; «Add role» writes
/// it into the team under the director.
struct HubAddRoleForm: View {
    @ObservedObject var teams: HubTeams
    let ref: HubProjectRef
    let account: String
    let done: () -> Void
    @State private var name = ""
    @State private var agent = "claude"
    @State private var every = 0
    @State private var runs = "task"
    @State private var permissions = "deny"
    @State private var cap = "2 M"
    @State private var failed: String?


    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("", text: $name, prompt: Text("Role name, e.g. clip editor")).textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("hub.addRole.name")
            Picker("Agent", selection: $agent) {
                ForEach(RoleSettings.Agent.allCases.filter { $0 != .codex || HubAgents.installed(host: ref.host).contains("codex") }, id: \.rawValue) {
                    Text(AgentChoice($0).label).tag($0.rawValue)
                }
            }
            Picker("When", selection: $every) { ForEach(TeamPickers.whens, id: \.value) { Text($0.label).tag($0.value) } }
            Picker("Runs", selection: $runs) { ForEach(TeamPickers.runs, id: \.value) { Text($0.label).tag($0.value.rawValue) } }
            // A role nobody watches can only skip, or deny instead of asking (I11).
            Picker("Permissions", selection: $permissions) {
                ForEach(TeamPickers.permissions(attended: every == 0 && runs != "task"), id: \.value) { Text($0.label).tag($0.value.rawValue) }
            }
            Text("Account: \(account), from the project").css(11.5).foregroundStyle(HubPalette.faint)
            TextField("Cap", text: $cap).textFieldStyle(.roundedBorder).accessibilityLabel("Cap in tokens")
            HStack(spacing: 8) {
                Button("Add role") {
                    Task {
                        if await teams.addRole(ref, name: name, agent: agent, wake: every == 0 ? nil : every, runs: runs,
                                               tokens: HubTeamEditor.tokens(cap), permissions: permissions) { done() } else { failed = teams.result }
                    }
                }
                .buttonStyle(MockButtonStyle(kind: .primary)).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || teams.busy)
                .accessibilityIdentifier("hub.addRole.add")
                if let failed { Text(failed).css(11.5, lines: nil).foregroundStyle(HubPalette.red) }
            }
        }
        .font(.system(size: 12))
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 9).fill(HubPalette.window))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(HubPalette.line2, lineWidth: 1))
        .padding(.top, 8)
        .frame(maxWidth: 720, alignment: .leading)
        .accessibilityIdentifier("hub.addRole")
    }
}
