import LampBoardCore
import SwiftUI

// The pages the centre shows for the teams (§4.7), drawn as the mock's `.np`:
// a header, sections in cards, fields with their label on the left, a footer.

/// A page's frame: its header, and its content scrolling under it.
struct HubPage<Content: View>: View {
    let title: String
    let meta: String
    let cancel: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(title).font(.system(size: 15, weight: .bold)).lineLimit(1)
                Text(meta).font(.system(size: 12)).foregroundStyle(HubPalette.muted).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                Button("Cancel", action: cancel).buttonStyle(HubButtonStyle()).keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("hub.page.cancel")
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            Rectangle().fill(HubPalette.line).frame(height: 1)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12, content: content)
                    .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 40)
                    .frame(maxWidth: 860, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(HubPalette.window)
        .foregroundStyle(HubPalette.ink)
    }
}

/// A card of the page (`.npsec`): «1 · What it is» and its subtitle.
struct HubPageSection<Content: View>: View {
    let title: String
    var sub: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                if let sub { Text(sub).font(.system(size: 11.5, weight: .medium)).foregroundStyle(HubPalette.faint) }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            Rectangle().fill(HubPalette.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 8, content: content).padding(.horizontal, 14).padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(HubPalette.line))
    }
}

/// A field (`.fld`): its label in a column of its own, the control, a hint under.
struct HubPageField<Content: View>: View {
    let label: String
    var hint: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .center, spacing: 10) {
                Text(label).font(.system(size: 12.5)).foregroundStyle(HubPalette.muted).frame(width: 150, alignment: .leading)
                content().font(.system(size: 12.5)).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let hint {
                Text(hint).font(.system(size: 11.5)).foregroundStyle(HubPalette.faint).padding(.leading, 160)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The read-only value of a field (`.ro`): monospaced, light blue.
struct HubPageValue: View {
    let text: String
    var body: some View { Text(text).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Color(hub: 0xCFE2F4)).textSelection(.enabled) }
}

/// What stops the page, in red (`.formerr`).
struct HubPageProblems: View {
    let problems: [String]
    var body: some View {
        if !problems.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(problems, id: \.self) { Text($0) }
            }
            .font(.system(size: 12)).foregroundStyle(HubPalette.red)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("hub.page.problems")
        }
    }
}

/// The agents the machine has, for a role's Agent field: this Mac's are
/// looked for; another machine's are not known, so all but Codex are offered.
enum HubAgents {
    static func installed(host: String?) -> Set<String> {
        guard host == nil else { return [] }
        // The same look as New session's Agent field (AgentRoster, r5.3 §21).
        let home = AppConfig.homeDirectory.path
        return AgentChoice.installed(folders: AgentRoster.folders(path: ProcessInfo.processInfo.environment["PATH"], home: home), home: home)
    }
}

/// Where a team starts in a sheet (§4.7).
enum HubTeamStart: Hashable {
    case none, blank, template(String), interview, current

    var label: String {
        switch self {
        case .none: return "No team: just my conversations"
        case .blank: return "Blank: one lead role"
        case .template(let slug): return TeamCatalog.template(slug).map { "\($0.name) (template)" } ?? slug
        case .interview: return "Interview me (not here yet)"
        case .current: return "Current team"
        }
    }
}

/// The team's part of a page (`teamSectionHTML`): where it starts, its shape,
/// its manager, and each role with its agent, wake, permissions, how it runs and
/// its cap. Shared by New project, «Add a team…» and «Change team…».
struct HubTeamEditor: View {
    @Binding var draft: TeamDraft?
    @Binding var start: HubTeamStart
    let starts: [HubTeamStart]
    let account: String
    let host: String?
    @State private var newRole = ""
    private var installed: Set<String> { HubAgents.installed(host: host) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if starts.count > 1 {
                HubPageField(label: "Start from") {
                    Picker("", selection: $start) {
                        ForEach(starts, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().fixedSize().accessibilityIdentifier("hub.team.start")
                }
            }
            if start == .interview {
                Text("LampMaster will ask three or four questions and propose a plan and a team; proposing a team is not hiring it. Not here yet: start from a template or from Blank.")
                    .font(.system(size: 12)).foregroundStyle(HubPalette.muted).padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(HubPalette.window))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("hub.team.interview")
            }
            if let draft = Binding($draft) { editor(draft) }
        }
    }

    @ViewBuilder
    private func editor(_ draft: Binding<TeamDraft>) -> some View {
        HubPageField(label: "Shape", hint: draft.wrappedValue.mode == .org
                     ? "A manager keeps the plan and delegates. It runs per wake: on your messages, on a blocked role and on a digest only when a class changes; never kept awake."
                     : "Roles wake per task. A blocked role is told to decide under the rules: only what is yours reaches your Inbox.") {
            Picker("", selection: draft.mode) {
                Text("Flat").tag(RegistroRouting.Mode.flat)
                Text("Org chart").tag(RegistroRouting.Mode.org)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityIdentifier("hub.team.mode")
        }
        if draft.wrappedValue.mode == .org {
            HubPageField(label: "Manager") {
                Picker("", selection: draft.director) {
                    Text("Choose a role").tag(String?.none)
                    ForEach(draft.wrappedValue.on) { Text($0.name).tag(String?.some($0.slug)) }
                }
                .labelsHidden().fixedSize().accessibilityIdentifier("hub.team.manager")
            }
        }
        Text("Every role runs on the project's account (\(account)). A role nobody watches can skip permissions or deny instead of asking; «Always yours» stays blocked even with Skip permissions.")
            .font(.system(size: 11.5)).foregroundStyle(HubPalette.faint).fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(draft.roles) { role in roleRow(role, mode: draft.wrappedValue.mode, manager: draft.wrappedValue.manager) }
        }
        HStack(spacing: 8) {
            TextField("Role name, e.g. clip editor", text: $newRole).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                .accessibilityIdentifier("hub.team.newRole")
            Button("+ Add role") {
                if draft.wrappedValue.addRole(name: newRole) != nil { newRole = "" }
            }
            .buttonStyle(HubButtonStyle()).disabled(TeamFormat.slugify(newRole).isEmpty)
        }
        HubPageProblems(problems: draft.wrappedValue.problems)
    }

    private func roleRow(_ role: Binding<TeamDraft.Role>, mode: RegistroRouting.Mode, manager: String?) -> some View {
        let r = role.wrappedValue
        let first = r.instructions.split(separator: "\n").first.map(String.init) ?? ""
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Toggle("", isOn: role.on).labelsHidden().toggleStyle(.checkbox).accessibilityIdentifier("hub.team.on.\(r.slug)")
                Text(r.name).font(.system(size: 12.5, weight: .semibold))
                Text((r.title.map { $0 + " · " } ?? "") + first + (mode == .org && r.slug != manager ? " · reports to the manager" : ""))
                    .font(.system(size: 11.5)).foregroundStyle(HubPalette.muted).lineLimit(1).truncationMode(.tail)
            }
            .opacity(r.on ? 1 : 0.55)
            if r.on {
                HubFlow(spacing: 6) {
                    option("Agent") {
                        Picker("", selection: Binding(get: { AgentChoice(role.wrappedValue.settings.agent) },
                                                      set: { role.wrappedValue.settings.agent = $0.agent })) {
                            ForEach(AgentChoice.offered(installed: installed, current: AgentChoice(r.settings.agent)), id: \.self) {
                                Text($0.label).tag($0)
                            }
                        }
                    }
                    option("When") {
                        Picker("", selection: Binding(get: { Self.when(role.wrappedValue.settings) },
                                                      set: { Self.setWhen($0, &role.wrappedValue.settings) })) {
                            ForEach(TeamPickers.whens, id: \.value) { Text($0.label).tag($0.value) }
                        }
                    }
                    option("Runs") {
                        Picker("", selection: role.settings.runs) {
                            ForEach(TeamPickers.runs, id: \.value) { Text($0.label).tag($0.value) }
                        }
                    }
                    option("Permissions") {
                        Picker("", selection: role.settings.permissions) {
                            ForEach(TeamPickers.permissions(attended: r.settings.runs == .terminal), id: \.value) { Text($0.label).tag($0.value) }
                        }
                    }
                    option("Cap, tokens a week") {
                        TextField("none", text: Binding(get: { role.wrappedValue.settings.tokens.map { TeamChange.tokens($0) } ?? "" },
                                                        set: { role.wrappedValue.settings.tokens = Self.tokens($0) }))
                            .textFieldStyle(.roundedBorder).frame(width: 90)
                    }
                }
                .padding(.leading, 24)
            }
        }
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Rectangle().fill(Color(hub: 0x20262B)).frame(height: 1) }
        .accessibilityIdentifier("hub.team.role.\(r.slug)")
    }

    private func option<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 10.5)).foregroundStyle(HubPalette.faint)
            content().labelsHidden().fixedSize().font(.system(size: 12))
        }
    }

    /// When a role wakes: by task, or every so many minutes.
    static func when(_ s: RoleSettings) -> Int { s.wake == .timer ? (s.every ?? 60) : 0 }

    static func setWhen(_ minutes: Int, _ s: inout RoleSettings) {
        if minutes == 0 { s.wake = .task; s.every = nil } else { s.wake = .timer; s.every = minutes }
        if s.wake == .timer, s.runs == .terminal { s.runs = .task }
        if s.runs != .terminal, s.permissions == .ask { s.permissions = .deny }
    }

    /// «2 M», «500k», «300000»: tokens; empty or unreadable is no cap.
    static func tokens(_ text: String) -> Int? {
        let t = text.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: "")
        if t.hasSuffix("m"), let n = Double(t.dropLast()) { return Int(n * 1_000_000) }
        if t.hasSuffix("k"), let n = Double(t.dropLast()) { return Int(n * 1000) }
        return Int(t).flatMap { $0 > 0 ? $0 : nil }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// «Add a team…» and «Change team…» (§4.7): the same team section as a new
/// project. Change starts from the team as it runs, and shows the diff — who
/// enters, who leaves, who changes, and where a leaving role's items go —
/// before anything is applied.
struct HubTeamChangePage: View {
    @ObservedObject var teams: HubTeams
    let ref: HubProjectRef
    let change: Bool
    /// The project's conversations: one may become the manager (I21).
    let conversations: [(id: String, name: String)]
    /// Applied: the team's column shows it.
    var done: () -> Void = {}
    @State private var draft: TeamDraft?
    @State private var original: TeamPackage?
    /// The files it was read from: what is written is compared with them (T-L21).
    @State private var base: [String: String]?
    @State private var start: HubTeamStart = .blank
    @State private var reviewing = false
    @State private var managerFrom: String = ""
    @State private var loaded = false

    var body: some View {
        HubPage(title: (change ? "Change team · " : "Add a team to ") + ref.name,
                meta: change ? "Starts from the team as it is; nothing changes before you apply the diff"
                             : "The project, its folder and its conversations stay as they are",
                cancel: { teams.close() }) {
            if !loaded {
                ProgressView().controlSize(.small)
            } else if change && original == nil {
                Text("The team of \(ref.name) could not be read: \(teams.result ?? "no answer").").foregroundStyle(HubPalette.muted)
            } else if reviewing, let original, let draft {
                review(TeamChange(project: ref.name, from: original, to: draft.package(slug: TeamDraft.slug(folder: ref.name))))
            } else {
                form
            }
        }
        .task { await load() }
        .onChange(of: start) { _, next in pick(next) }
    }

    private var account: String { original?.account ?? draft?.account ?? "default" }

    @ViewBuilder private var form: some View {
        Text(change ? "This is the team as it runs today. Change what you need, then review the diff before anything is applied."
                    : "The same team section as a new project. Your conversations stay where they are; the agents below join them.")
            .font(.system(size: 12.5)).foregroundStyle(HubPalette.muted)
        if !change, draft?.mode == .org, !conversations.isEmpty {
            HubPageSection(title: "Manager", sub: "so that no second manager is born") {
                Picker("", selection: $managerFrom) {
                    ForEach(conversations, id: \.id) { Text("Make “\($0.name)” the manager").tag($0.id) }
                    Text("A new manager").tag("")
                }
                .pickerStyle(.radioGroup).labelsHidden().accessibilityIdentifier("hub.team.managerFrom")
            }
        }
        HubPageSection(title: "Team") {
            HubTeamEditor(draft: $draft, start: $start, starts: change ? [.current] : [.blank] + TeamCatalog.templates.map { .template($0.slug) } + [.interview],
                          account: account, host: ref.host)
        }
        if let result = teams.result, !teams.busy { Text(result).font(.system(size: 12)).foregroundStyle(HubPalette.muted) }
        HStack(spacing: 8) {
            if change {
                Button("Review changes") { reviewing = true }.buttonStyle(HubButtonStyle(kind: .primary))
                    .disabled(draft?.problems.isEmpty != true).accessibilityIdentifier("hub.team.review")
            } else {
                Button("Add team") { Task { await addTeam() } }.buttonStyle(HubButtonStyle(kind: .primary))
                    .disabled(draft?.problems.isEmpty != true || teams.busy).accessibilityIdentifier("hub.team.apply")
            }
            Button("Cancel") { teams.close() }.buttonStyle(HubButtonStyle())
        }
    }

    private func review(_ diff: TeamChange) -> some View {
        Group {
            HubPageSection(title: "What changes", sub: "who joins, who leaves, who changes") {
                if diff.lines.isEmpty { Text("Nothing changes.").font(.system(size: 12.5)).foregroundStyle(HubPalette.muted) }
                ForEach(diff.lines, id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(String(line.prefix(1))).font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(line.hasPrefix("+") ? HubPalette.greenInk : line.hasPrefix("−") ? HubPalette.amberInk : HubPalette.muted)
                            .frame(width: 12)
                        Text(String(line.dropFirst(2))).font(.system(size: 12.5))
                    }
                }
                if !diff.gone.isEmpty {
                    Text("On apply, \(diff.gone.count == 1 ? "its" : "their") open items go to \(diff.heir == "you" ? "you" : diff.heir)."
                         + (ref.host == nil ? " This Mac keeps no Registro: nothing to pass on here." : ""))
                        .font(.system(size: 11)).foregroundStyle(HubPalette.faint).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityIdentifier("hub.team.diff")
            if let result = teams.result, !teams.busy { Text(result).font(.system(size: 12)).foregroundStyle(HubPalette.muted) }
            HStack(spacing: 8) {
                Button("Apply changes") { Task { await applyChange(diff) } }.buttonStyle(HubButtonStyle(kind: .primary))
                    .disabled(diff.lines.isEmpty || teams.busy).accessibilityIdentifier("hub.team.applyChange")
                Button("Back to the team") { reviewing = false }.buttonStyle(HubButtonStyle())
            }
        }
        .onAppear { teams.lastChange = diff }
    }

    private func load() async {
        defer { loaded = true }
        if change {
            guard let read = await teams.package(ref) else { return }
            original = read.team
            base = read.files
            draft = TeamDraft(read.team, extra: read.extra)
            start = .current
            if let preset = teams.preset {
                teams.preset = nil
                for slug in preset.off { if let i = draft?.roles.firstIndex(where: { $0.slug == slug }) { draft?.roles[i].on = false } }
                for name in preset.add { draft?.addRole(name: name) }
                reviewing = preset.review
            }
        } else {
            start = .blank
            pick(.blank)
            managerFrom = conversations.first { $0.name.lowercased().contains("director") || $0.name.lowercased().contains("manager") }?.id ?? ""
        }
    }

    private func pick(_ start: HubTeamStart) {
        guard !change else { return }
        switch start {
        case .blank: draft = TeamDraft.blank(name: ref.name)
        case .template(let slug): draft = TeamCatalog.template(slug)?.draft()
        case .interview, .none, .current: draft = nil
        }
    }

    private func addTeam() async {
        guard let draft else { return }
        if await teams.apply(ref, files: draft.files(slug: TeamDraft.slug(folder: ref.name)), directorSession: managerFrom.isEmpty ? nil : managerFrom) {
            teams.close()
            done()
        }
    }

    private func applyChange(_ diff: TeamChange) async {
        guard let draft else { return }
        if await teams.apply(ref, files: draft.files(slug: TeamDraft.slug(folder: ref.name)), removing: diff.diff.leaving, base: base) {
            teams.close()
            done()
        }
    }
}

/// The centre: a team page when one is open, else what it shows.
struct HubTeamPageSwitch<Content: View>: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    @ViewBuilder let content: () -> Content

    var body: some View {
        switch teams.page {
        case .newProject?:
            HubNewProjectPage(teams: teams, hosts: model.deps.hosts()) { ref in model.revealTeam?(ref) }
        case .attach?:
            HubAttachPage(teams: teams, hosts: model.deps.hosts(),
                          recent: { host in NewSession.recentFolders(in: model.deps.store.state, host: host) },
                          conversations: { path, host in await Self.conversations(path, host) },
                          attach: { path, host, start in
                              teams.page = nil
                              guard teams.projects.add(path: path, host: host) else {
                                  return Alerts.tell(title: "This folder cannot be attached",
                                                     message: "A project is an absolute folder, on this Mac or on a machine in Settings › Other machines.")
                              }
                              let ref = HubProjectRef(root: path, host: host)
                              model.revealTeam?(ref)
                              if let start {
                                  model.startSession(folder: path, host: host, keepsRunning: start.keepsRunning,
                                                     permissions: start.permissions,
                                                     account: start.chosenAccount, agent: start.chosenAgent)
                              }
                          })
        case .addTeam(let ref)?:
            HubTeamChangePage(teams: teams, ref: ref, change: false, conversations: conversations(ref)) { model.revealTeam?(ref) }
                .id("add" + ref.root)
        case .changeTeam(let ref)?:
            HubTeamChangePage(teams: teams, ref: ref, change: true, conversations: []) { model.revealTeam?(ref) }
                .id("change" + ref.root)
        case .teamHow(let ref)?:
            HubTeamHowPage(model: model, teams: teams, ref: ref).id("how" + ref.root)
        case .usage?:
            if let spend = teams.spend { HubUsagePage(spend: spend, allowance: teams.allowance, reread: teams.readAllowance) } else { content() }
        case .role(let ref, let id)?:
            if let crew = teams.crew { rolePage(ref, id, crew) } else {
                HubRoleRunPage(model: model, teams: teams, ref: ref, slug: id).id("run" + ref.root + id)
            }
        case .roleRun(let ref, let role)?:
            HubRoleRunPage(model: model, teams: teams, ref: ref, slug: role).id("run" + ref.root + role)
        case .project(let ref)?:
            HubProjectPage(model: model, teams: teams, store: model.deps.store, inbox: model.deps.inbox ?? HubNoInbox.feed, ref: ref)
                .id("project" + ref.root + (ref.host ?? ""))
        case nil:
            content()
        }
    }

    @ViewBuilder private func rolePage(_ ref: HubProjectRef, _ id: String, _ crew: HubCrew) -> some View {
        if id.hasPrefix("proposal:") {
            HubRoleProposalPage(model: model, teams: teams, crew: crew, look: teams.look, ref: ref, item: String(id.dropFirst(9))).id(id + ref.root)
        } else if id.hasPrefix("draft:") {
            HubRoleDraftPage(model: model, teams: teams, crew: crew, look: teams.look, ref: ref, id: String(id.dropFirst(6))).id(id + ref.root)
        } else {
            HubRolePage(model: model, teams: teams, crew: crew, look: teams.look, ref: ref, slug: id).id(id + ref.root)
        }
    }

    /// The project's conversations running now: one may become its manager.
    private func conversations(_ ref: HubProjectRef) -> [(id: String, name: String)] {
        model.deps.store.state.sessions.values
            .filter { $0.workspace.path == ref.root && $0.workspace.host == ref.host }
            .sorted { $0.displayName < $1.displayName }
            .map { ($0.id, $0.displayName) }
    }

    static func conversations(_ path: String, _ host: String?) async -> Int {
        guard let host else { return await Task.detached { PastConversationReader.local(folder: path).count }.value }
        return await PastConversationReader.remote(folder: path, host: host, live: []).count
    }
}

/// The Inbox when no machine sends one: the project page says nothing waits.
@MainActor
enum HubNoInbox {
    static let feed = HubInboxFeed(fixed: nil)
}
