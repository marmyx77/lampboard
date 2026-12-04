import AppKit
import LampBoardCore
import SwiftUI

/// «New project…» ⇧⌘N (parity mock 7, choice c6): what it is, who runs it, and
/// how to start. Everything the sheet had stays under «More».
struct HubStartPage: View {
    enum Door: Int, CaseIterable {
        case talk, task, team, none
        var title: String { ["Talk it through", "Give it one task", "Take a ready-made team", "Start empty"][rawValue] }
        var about: String {
            ["3 or 4 questions, then a proposal. Nothing is created before your yes.", "Say what you need first. The team comes later, if it is worth it.",
             "Five of them, and yours.", "A folder and a conversation."][rawValue]
        }
        var create: String { ["Create and talk", "Create and give the task", "Choose a team", "Create"][rawValue] }
        var icon: RecIcon { [.send, .tick, .team, .folder][rawValue] }
        /// Why it is not here, and the machine one click switches to: a first conversation is kept by a
        /// machine's lampd, with a team's chief.
        func place(machine: String, hosts: [String]) -> (text: String, switchTo: String?)? {
            guard self == .talk || self == .task else { return nil }
            return FirstTaskPlace.why(machine: machine, hosts: hosts)
        }
        func why(machine: String, hosts: [String]) -> String? { place(machine: machine, hosts: hosts)?.text }
    }

    @ObservedObject var teams: HubTeams
    let hosts: [String]
    let gallery: (NewProject) -> Void
    var done: (HubProjectRef) -> Void = { _ in }
    @State private var p: NewProject
    @State private var machine: String
    @State private var door = Door.none
    @State private var start: HubTeamStart = .none
    @State private var more = false
    @State private var task = ""
    @State private var tried = false
    /// «Choose…» open, and the folder the sheet itself put in (else the person's own).
    @State private var browsing = false
    @State private var proposed: String?
    @StateObject private var folders = HubFolders()
    /// What the machine's lampd said of its agent, before anybody is hired (T-O15).
    @State private var tested: String?
    @State private var testing = false
    /// The first agent (T-O15): its role, and its name, which the role fills unless the person wrote one.
    @State private var agentRole = "chief"
    @State private var agentName = FirstTaskBrief.defaultName
    @ObservedObject var interview: HubInterview
    let talk: (String, String) -> Void

    init(teams: HubTeams, hosts: [String], kept: NewProject?, interview: HubInterview, gallery: @escaping (NewProject) -> Void, talk: @escaping (String, String) -> Void,
         done: @escaping (HubProjectRef) -> Void) {
        self.teams = teams
        self.interview = interview
        self.talk = talk
        self.hosts = hosts
        self.gallery = gallery
        self.done = done
        let p = kept ?? NewProject(parent: HubNewProjectPage.defaultParent)
        _p = State(initialValue: p)
        _machine = State(initialValue: p.host ?? "")
    }

    /// Fallback and budget are kept, not set: nothing reads them for a team (D220). The account is chosen (J3).
    private var place: TeamStanding.Place { .of(host: machine.isEmpty ? nil : machine) }

    private var project: NewProject {
        var out = p
        out.host = machine.isEmpty ? nil : machine
        if var team = out.team {
            team.name = p.name.isEmpty ? team.name : p.name
            out.team = team
        }
        return out
    }

    var body: some View {
        CraftPage(toast: nil, closeToast: {}) {
            Text("New project").css(13, .bold)
        } content: {
            CraftCard(title: "What it is") {
                CraftField(label: "Name") { RecInput(placeholder: "shop", text: $p.name, wide: true, id: "hub.np.name") }
                CraftField(label: "What it is for") { RecInput(placeholder: "", text: $p.purpose, wide: true) }
                CraftField(label: "Goal") { RecInput(placeholder: "", text: $p.goal, wide: true, id: "hub.np.goal") }
                CraftField(label: "Folder") { folderLine }
                if browsing || p.folderProblem != nil { folderChooser }
            }
            CraftCard(title: "Who runs it") {
                CraftField(label: "Machine") {
                    RecSelect(options: [(value: "", title: "This Mac")] + hosts.map { (value: $0, title: $0) }, value: $machine, wide: true, id: "hub.np.machine")
                        .onChange(of: machine) { _, host in placeFor(host) }
                }
                if door == .talk || door == .task {
                    CraftField(label: "First agent") {
                        HStack(spacing: 8) {
                            RecSelect(options: Self.roles, value: $agentRole, least: 150, id: "hub.np.agentRole")
                                .onChange(of: agentRole) { _, role in agentName = Self.named(agentName, role: role) }
                            RecInput(placeholder: FirstTaskBrief.defaultName, text: $agentName, wide: true, id: "hub.np.agentName")
                        }
                    }
                }
                CraftField(label: "Account") {
                    HStack(spacing: 8) {
                        HubAccountChoice(host: machine.isEmpty ? nil : machine, account: $p.account, id: "hub.np.account").frame(maxWidth: 420, alignment: .leading)
                        if machine.isEmpty {
                            CrewOffControl(title: "Test it", why: "This Mac keeps no lampd to test an account with: a machine's lampd does")
                        } else {
                            Button(testing ? "Testing…" : "Test it") { Task { await testAccount() } }.buttonStyle(RecButtonStyle(kind: .ghost, size: .small))
                                .disabled(testing).accessibilityIdentifier("hub.np.test")
                        }
                    }
                }
                if let tested, !machine.isEmpty {
                    Text(tested).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(HubPalette.muted).fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 13 + 130 + 12).padding(.trailing, 13).padding(.bottom, 6).accessibilityIdentifier("hub.np.tested")
                }
            }
            Text("How to start").css(13, .semibold).padding(.top, 4).padding(.bottom, 8)
            VStack(spacing: 8) { ForEach(Door.allCases, id: \.self) { doorRow($0) } }.frame(maxWidth: 640)
            if door == .task {
                RecArea(text: $task, lines: 2, id: "hub.np.task").frame(maxWidth: 640).padding(.top, 10)
                if tried, task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { RecWrong(text: "Write the task.") }
            }
            if let why = interview.why { RecWrong(text: why).padding(.top, 8) }
            if door == .none, start != .none || more { teamSection }
            moreSection
            HubPageProblems(problems: p.name.isEmpty ? [] : project.problems.filter { $0 != p.folderProblem }).padding(.top, 10)
            if let result = teams.result, !teams.busy { Text(result).wraps(12).foregroundStyle(HubPalette.muted).padding(.top, 10) }
            HStack(spacing: 6) {
                Button(door.create) { create() }.buttonStyle(RecButtonStyle(kind: .primary))
                    .why(door.why(machine: machine, hosts: hosts) ?? (project.problems.first.map { p.name.isEmpty ? "It needs a name" : $0 })).disabled(teams.busy || interview.asking)
                    .accessibilityIdentifier("hub.np.create")
                Button("Cancel") { teams.close() }.buttonStyle(RecButtonStyle(kind: .ghost)).keyboardShortcut(.cancelAction).accessibilityIdentifier("hub.page.cancel")
                if teams.busy { ProgressView().controlSize(.small) }
            }
            .padding(.top, 14)
        }
        .background(RecKeys { key in
            guard let n = Int(key), let next = Door(rawValue: n - 1) else { return false }
            let place = next.place(machine: machine, hosts: hosts)
            guard place == nil || place?.switchTo != nil else { return false }
            if let host = place?.switchTo { machine = host }
            door = next
            return true
        })
        .accessibilityIdentifier("hub.newProject")
        .onReceive(HubStartTest.shared.$wish) { test($0) }
        .task { if machine.isEmpty, p.parent == HubNewProjectPage.defaultParent { placeFor("") } else if !machine.isEmpty, p.parent.isEmpty { placeFor(machine) } }
    }

    // MARK: where it goes (the fault of 1 December: a machine's folder started at /)

    private var local: [String] { teams.projects.attached.filter { $0.host == nil }.map(\.path) }

    private var folderLine: some View {
        HStack(spacing: 8) {
            Text(project.folderName.isEmpty ? "\(p.parent.isEmpty ? "—" : p.parent + "/…"), on \(machine.isEmpty ? "this Mac" : machine)"
                 : "\(project.folder), on \(machine.isEmpty ? "this Mac" : machine)")
                .font(.system(size: 11.5, design: .monospaced)).lineLimit(1).truncationMode(.middle).accessibilityIdentifier("hub.np.folder")
            if folders.loading, !browsing { ProgressView().controlSize(.small) }
            Button(browsing ? "Close" : "Choose…") { browse(!browsing) }.buttonStyle(MockLinkStyle(size: 12, weight: .regular))
                .accessibilityIdentifier("hub.np.choose")
        }
    }

    /// The folder it goes in, typed or chosen, and why it will not do, under it.
    private var folderChooser: some View {
        VStack(alignment: .leading, spacing: 6) {
            RecInput(placeholder: machine.isEmpty ? "/Users/you/Development" : "/home/you/Development", text: $p.parent, wide: true,
                     wrong: p.folderProblem != nil, mono: true, id: "hub.np.parent")
            if let wrong = p.folderProblem { RecWrong(text: wrong + (browsing ? "" : " Choose one of \(machine.isEmpty ? "this Mac" : machine)."))
                    .accessibilityIdentifier("hub.np.folderProblem") }
            if browsing {
                HubFolderBrowser(folders: folders, host: machine.isEmpty ? nil : machine, local: local) { chosen in
                    p.parent = chosen
                    proposed = nil
                    browsing = false
                }
            } else if p.folderProblem != nil {
                Button("Choose a folder of \(machine.isEmpty ? "this Mac" : machine)…") { browse(true) }.buttonStyle(RecButtonStyle(kind: .ghost, size: .small))
            }
        }
        .padding(.leading, 13 + 130 + 12).padding(.trailing, 13).padding(.bottom, 8)
    }

    private func test(_ w: [String: String]) {
        guard !w.isEmpty else { return }
        if let name = w["name"] { p.name = name }
        if let host = w["machine"] { machine = host }
        if let parent = w["parent"] { p.parent = parent }
        if let goal = w["goal"] { p.goal = goal }
        if w["team"] != nil { p.team = TeamDraft.chief(name: p.name.isEmpty ? "project" : p.name) }
        if let n = w["door"].flatMap(Int.init), let d = Door(rawValue: n) { door = d }
        if w["choose"] != nil { browse(true) }
        let host: String? = machine.isEmpty ? nil : machine
        if let go = w["go"], let base = folders.listing { Task { await folders.open(host: host, path: base.child(go), local: local) } }
        if w["up"] != nil, let up = folders.listing?.parent { Task { await folders.open(host: host, path: up, local: local) } }
        if w["use"] != nil, let here = folders.listing?.path { p.parent = here; proposed = nil; browsing = false }
        if w["create"] != nil { create() }
        if w["test"] != nil { Task { await testAccount() } }
        if let role = w["agentRole"] { agentRole = role; agentName = Self.named(agentName, role: role) }
        if let name = w["agentName"] { agentName = name }
    }

    static let roles: [(value: String, title: String)] = FirstTaskBrief.roles.map { (value: $0.key, title: $0.name) }
    static func named(_ current: String, role: String) -> String { FirstTaskBrief.agentName(current, role: role) }

    /// `lampd agents test --no-hello` there: the agent is there and can start, and nothing is spent.
    private func testAccount() async {
        testing = true
        defer { testing = false }
        let host = machine
        let folder = p.folderProblem == nil ? p.parent : "/tmp"
        let accounts = TeamAccounts.read(await ProjectSource.ssh(host, TeamAccounts.script))
        let spec = TaskSpec(id: "new-project-test", adapter: .claude, folder: folder, instructions: "A test of the account before a team is made.",
                            configDir: accounts?.accounts.first { $0.name == p.account }?.folder)
        guard let data = try? JSONEncoder().encode(spec) else { return }
        let script = NewSession.posix("f=$(mktemp \"${TMPDIR:-/tmp}/lampboard-spec.XXXXXXXX\") || exit 1; printf %s \(data.base64EncodedString()) | base64 -d > \"$f\"; "
                                      + "\"$HOME/.local/bin/lampd\" agents test --spec \"$f\" --no-hello 2>&1; s=$?; rm -f \"$f\"; echo \"exit $s\"")
        let out = await ProjectSource.ssh(host, script) ?? "\(host) did not answer."
        guard host == machine else { return }
        let said = TeamFolder.applied(out)
        tested = (said.passed ? "✓ " : "") + said.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func browse(_ open: Bool) {
        browsing = open
        guard open else { return }
        let start = p.folderProblem == nil ? p.parent : nil
        Task { await folders.open(host: machine.isEmpty ? nil : machine, path: start, local: local) }
    }

    /// The machine changed: its projects folder, as its lampd knows it (this Mac's from
    /// its own projects); what the person typed themselves is theirs and stays.
    private func placeFor(_ host: String) {
        let typed = !p.parent.isEmpty && p.parent != proposed && p.parent != HubNewProjectPage.defaultParent
        browsing = false
        tested = nil
        folders.forget()
        if !typed { p.parent = "" }
        Task {
            let listing = await folders.open(host: host.isEmpty ? nil : host, path: nil, local: local)
            guard host == machine, let listing else { return }
            if p.parent.isEmpty || p.parent == proposed {
                p.parent = listing.projects
                proposed = listing.projects
            }
        }
    }

    private func doorRow(_ d: Door) -> some View {
        let place = d.place(machine: machine, hosts: hosts)
        return Button {
            // Grey on this Mac, it says which machine keeps it, and choosing it goes there.
            if let host = place?.switchTo { machine = host }
            door = d
        } label: {
            HStack(alignment: .top, spacing: 11) {
                RecIconView(d.icon).frame(width: 22, height: MockLine.box(13.5), alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text(d.title).css(13.5, .semibold)
                    Text(place?.text ?? d.about).wraps(12.5).foregroundStyle(place?.switchTo != nil ? RecInk.accentInk : door == d ? Color(hub: 0xB4C9DD) : HubPalette.muted)
                        .accessibilityIdentifier("hub.np.door.\(d).why")
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: 10).fill(door == d ? HubPalette.accentSoft : HubPalette.panel))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(door == d ? RecInk.accentLine : HubPalette.line2, lineWidth: 1))
            .contentShape(Rectangle())
            .opacity(place == nil || place?.switchTo != nil ? 1 : 0.45)
        }
        .buttonStyle(.plain).disabled(place != nil && place?.switchTo == nil)
        .accessibilityIdentifier("hub.np.door.\(d)").accessibilityAddTraits(door == d ? .isSelected : [])
    }

    private func create() {
        switch door {
        case .team: gallery(project)
        case .none:
            let made = project
            Task { if await teams.create(made) { done(HubProjectRef(root: made.folder, host: made.host)) } }
        case .talk, .task:
            tried = true
            let words = task.trimmingCharacters(in: .whitespacesAndNewlines)
            if door == .task, words.isEmpty { return }
            // A project with one lead role, its chief, then its first conversation.
            var made = project
            if made.team == nil { made.team = TeamDraft.chief(name: made.name, agent: agentName) }
            let host = machine
            Task {
                // A second try on the same name: the project there is taken up, never made again,
                // and lampd gives back its first conversation still open (J7).
                let there = await teams.package(HubProjectRef(root: made.folder, host: made.host)) != nil
                if !there { guard await teams.create(made) else { return } } else { teams.projects.add(path: made.folder, host: made.host, made: true) }
                interview.start(host, project: made.folderName, way: door == .task ? .task : .ask, words: door == .task ? words : nil) { task in talk(host, task) }
            }
        }
    }

    // MARK: everything the sheet had

    private var teamSection: some View {
        HubPageSection(title: "Team", sub: "start from blank, or from none") {
            HubTeamEditor(draft: $p.team, start: $start, starts: [.none, .blank] + TeamCatalog.templates.map { .template($0.slug) }, place: place)
        }
        .frame(maxWidth: 860).padding(.top, 12)
        .onChange(of: start) { _, next in
            switch next {
            case .none, .current: p.team = nil
            case .blank: p.team = TeamDraft.blank(name: p.name.isEmpty ? "project" : p.name)
            case .template(let slug): p.team = TeamCatalog.template(slug)?.draft()
            }
        }
    }

    @ViewBuilder private var moreSection: some View {
        Button(more ? "Less" : "More: where it comes from, its repository, the rules, the budget") { more.toggle() }.buttonStyle(MockLinkStyle(size: 12, weight: .regular))
            .padding(.top, 14).accessibilityIdentifier("hub.np.more")
        if more {
            VStack(alignment: .leading, spacing: 12) {
                HubPageSection(title: "About it") {
                    HubPageField(label: "Where it comes from") { TextField("", text: $p.origin).textFieldStyle(.roundedBorder) }
                    HubPageField(label: "Who it is for") { TextField("", text: $p.audience).textFieldStyle(.roundedBorder) }
                    HubPageField(label: "Repository", hint: "LampBoard adds the remote; it does not create the repository on GitHub.") {
                        HStack {
                            Toggle("Start a git repository", isOn: $p.git).toggleStyle(.checkbox)
                            if p.git { TextField("remote: owner/name (optional)", text: $p.remote).textFieldStyle(.roundedBorder) }
                        }
                    }
                }
                HubPageSection(title: "Who pays", sub: "one account per project; every role inherits it") {
                    HubPageField(label: "When it runs out", hint: TeamStanding.Inactive.fallback.sentence(place)) {
                        HubInactive(.fallback, label: "When it runs out", value: "none", place: place)
                    }
                }
                HubPageSection(title: "Rules", sub: "what agents decide alone, what stays yours") {
                    Toggle("Merge to main after green checks and the reviewer's pass", isOn: $p.alone.merge).toggleStyle(.checkbox)
                    Toggle("Deploy previews", isOn: $p.alone.previews).toggleStyle(.checkbox)
                    Toggle("Deploy to production (it can be rolled back)", isOn: $p.alone.production).toggleStyle(.checkbox)
                    (Text("Always yours: ").bold() + Text(NewProject.alwaysYours) + Text(" · with a step and a reason").foregroundColor(HubPalette.faint))
                        .font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                    HubPageField(label: "Weekly budget", hint: TeamStanding.Inactive.budget.sentence(place)) {
                        HubInactive(.budget, label: "Weekly budget", value: "none", place: place)
                    }
                }
                HubPageSection(title: "What happens when you press \(door.create)") {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(project.plan.enumerated()), id: \.offset) { i, line in
                            Text("\(i + 1). \(line)").font(.system(size: 12.5)).foregroundStyle(HubPalette.inkSoft).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .frame(maxWidth: 860, alignment: .leading).padding(.top, 10)
        }
    }

}

/// The pages of teams and skills at the centre.
struct HubCraftSwitch: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    let page: HubCraftPage

    var body: some View {
        switch page {
        case .skills(let host, let ref):
            if let skills = model.deps.skills {
                HubSkillsPage(skills: skills, host: host, project: ref, back: { back(ref) }, open: { id in
                    skills.open(host, id)
                    teams.page = .craft(.skill(host, id, ref))
                })
            }
        case .skill(let host, let id, let ref):
            if let skills = model.deps.skills {
                HubSkillPage(skills: skills, host: host, id: id, roles: roles(host), list: { go(.skills(host, ref), skills) }, gone: { go(.skills(host, ref), skills) }).id(id)
            }
        case .gallery(let ref):
            HubGalleryPage(project: ref, back: { if ref == nil { teams.page = .newProject } else { back(ref) } }, open: { teams.page = .craft(.team($0, ref)) })
        case .team(let id, let ref):
            HubReadyTeamPage(id: id, gallery: { teams.page = .craft(.gallery(ref)) }, use: { teams.page = .craft(.plan(id, ref)) }).id(id)
        case .plan(let id, let ref) where !id.hasPrefix("mine/") && (ref?.host ?? (ref == nil ? teams.fresh?.host : nil)) != nil:
            HubTeamPlanRemote(teams: teams, id: id, host: ref?.host ?? teams.fresh?.host ?? "", project: ref, fresh: ref == nil ? teams.fresh : nil,
                              gallery: { teams.page = .craft(.gallery(ref)) }, team: { teams.page = .craft(.team(id, ref)) },
                              done: { made in teams.fresh = nil; model.openProject(made); model.revealTeam?(made) }).id(id)
        case .plan(let id, let ref):
            HubTeamPlanPage(teams: teams, id: id, project: ref, fresh: ref == nil ? teams.fresh : nil, gallery: { teams.page = .craft(.gallery(ref)) },
                            team: { teams.page = .craft(.team(id, ref)) }, done: { made in teams.fresh = nil; model.openProject(made); model.revealTeam?(made) }).id(id)
        }
    }

    private func back(_ ref: HubProjectRef?) { if let ref { model.openProject(ref) } else { teams.page = nil } }
    private func go(_ page: HubCraftPage, _ skills: HubSkills) {
        skills.opened(list: true)
        teams.page = .craft(page)
    }

    private func roles(_ host: String) -> [(key: String, name: String)] {
        let all = teams.nodes[host]?.teams ?? []
        return all.flatMap { t in t.roles.map { (key: "\(t.project)/\($0.slug)", name: all.count > 1 ? "\($0.name), \(t.project)" : $0.name) } }
    }
}

/// The project page's own part: the skills its roles have, saving its team.
struct HubCraftSection: View {
    @ObservedObject var skills: HubSkills
    @ObservedObject var teams: HubTeams
    let ref: HubProjectRef
    let host: String?
    let all: () -> Void
    @State private var name: String?
    @State private var said: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let host {
                let rows = (skills.machine(host)?.wire?.skills ?? []).filter { s in s.usedBy.contains { $0.hasPrefix(ref.name + "/") } }
                MockSectionHeading(title: "Skills") { Button("All skills", action: all).buttonStyle(MockLinkStyle()).accessibilityIdentifier("hub.project.skills") }
                RecBox(most: 760) {
                    if rows.isEmpty { Text("No role here has one yet.").css(12.5).foregroundStyle(HubPalette.muted).padding(.horizontal, 16).padding(.vertical, 10) }
                    ForEach(Array(rows.prefix(6).enumerated()), id: \.element.id) { index, s in
                        if index > 0 { RecRule() }
                        CraftLine(title: s.slug, small: "used by " + s.usedBy.filter { $0.hasPrefix(ref.name + "/") }.map { String($0.dropFirst(ref.name.count + 1)) }.joined(separator: ", ")) { EmptyView() }
                    }
                }
            }
            if teams.team(ref) != nil { save }
        }
        .padding(.bottom, 18)
    }

    @ViewBuilder private var save: some View {
        Button("Save as template…") { name = name == nil ? "\(ref.name) team" : nil; said = nil }.buttonStyle(MockLinkStyle(size: 12, weight: .regular))
            .padding(.top, 10).accessibilityIdentifier("hub.project.saveTemplate")
        if let current = name {
            RecBox {
                Text("Save this team as a template").css(12.5, .bold).padding(.horizontal, 12).padding(.vertical, 9)
                RecRule()
                VStack(alignment: .leading, spacing: 9) {
                    RecField(label: "Name") { RecInput(placeholder: "Name", text: Binding(get: { current }, set: { name = $0 }), wide: true, id: "hub.project.templateName") }
                    RecHint("Takes: its roles and their instructions, its own skills, its recurring work. Leaves out: values of secrets (names stay), folders, accounts, conversations, costs.")
                    HStack(spacing: 6) {
                        Button("Save") { Task { await keep(current) } }.buttonStyle(RecButtonStyle(kind: .primary, size: .small)).accessibilityIdentifier("hub.project.templateSave")
                        Button("Cancel") { name = nil }.buttonStyle(RecButtonStyle(kind: .ghost, size: .small))
                    }
                }
                .padding(.horizontal, 13).padding(.vertical, 11)
            }
            .padding(.top, 10)
        }
        if let said { Text(said).wraps(12).foregroundStyle(HubPalette.muted).padding(.top, 8) }
    }

    private func keep(_ name: String) async {
        guard let files = await teams.files(ref) else { said = "The team could not be read: nothing was saved."; return }
        let out = await Task.detached { TeamShelf.save(files, name: name) }.value
        if let problem = out.problem { said = problem } else {
            self.name = nil
            said = (["Saved in Ready-made teams, Mine."] + out.warnings).joined(separator: " ")
        }
    }
}
