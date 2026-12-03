import AppKit
import LampBoardCore
import SwiftUI

/// «New project…» ⇧⌘N (§4.7, the mock's `npView`): one page in four parts —
/// what it is, who pays and who signs, the rules, the team — and what Create will
/// do, said before it does it. What nothing reads yet is drawn not active (D220).
struct HubNewProjectPage: View {
    @ObservedObject var teams: HubTeams
    let hosts: [String]
    /// Created: the project's column shows it.
    var done: (HubProjectRef) -> Void = { _ in }
    @State private var p = NewProject(parent: HubNewProjectPage.defaultParent, team: TeamDraft.blank(name: "project"))
    @State private var start: HubTeamStart = .blank
    @State private var machine = ""
    private var place: TeamStanding.Place { .of(host: machine.isEmpty ? nil : machine) }

    static var defaultParent: String {
        let development = AppConfig.homeDirectory.appendingPathComponent("Development").path
        return FileManager.default.fileExists(atPath: development) ? development : AppConfig.homeDirectory.path
    }

    /// The sheet's project with what the fields hold now.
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
        HubPage(title: "New project", meta: "One page: its folder, its CLAUDE.md and its team.", cancel: { teams.page = nil }) {
            HubPageSection(title: "1 · What it is", sub: "folder, repository and CLAUDE.md") {
                HubPageField(label: "Name") {
                    TextField("shop", text: $p.name).textFieldStyle(.roundedBorder).accessibilityIdentifier("hub.np.name")
                }
                HubPageField(label: "Machine") {
                    Picker("", selection: $machine) {
                        Text("This Mac").tag("")
                        ForEach(hosts, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    .onChange(of: machine) { _, host in p.parent = host.isEmpty ? Self.defaultParent : "" }
                }
                HubPageField(label: "In the folder", hint: machine.isEmpty ? nil : "An absolute path on \(machine).") {
                    HStack {
                        TextField(machine.isEmpty ? "/Users/you/Development" : "/home/you/Development", text: $p.parent)
                            .textFieldStyle(.roundedBorder).accessibilityIdentifier("hub.np.parent")
                        if machine.isEmpty { Button("Choose…", action: choose).buttonStyle(HubButtonStyle()) }
                    }
                }
                HubPageField(label: "What it is for") { TextField("", text: $p.purpose).textFieldStyle(.roundedBorder) }
                HubPageField(label: "Goal", hint: "A line of CLAUDE.md, which Claude Code reads, shown on the project's page.") {
                    TextField("", text: $p.goal).textFieldStyle(.roundedBorder).accessibilityIdentifier("hub.np.goal")
                }
                HubPageField(label: "Where it comes from") { TextField("", text: $p.origin).textFieldStyle(.roundedBorder) }
                HubPageField(label: "Who it is for") { TextField("", text: $p.audience).textFieldStyle(.roundedBorder) }
                HubPageField(label: "Repository", hint: "LampBoard adds the remote; it does not create the repository on GitHub.") {
                    HStack {
                        Toggle("Start a git repository", isOn: $p.git).toggleStyle(.checkbox)
                        if p.git { TextField("remote: owner/name (optional)", text: $p.remote).textFieldStyle(.roundedBorder) }
                    }
                }
                HubPageField(label: "Will be created") { HubPageValue(text: project.folderName.isEmpty ? "—" : project.folder) }
            }
            HubPageSection(title: "2 · Who pays and who signs", sub: "not active yet") {
                HubPageField(label: "Claude account", hint: TeamStanding.Inactive.account.sentence(place)) {
                    HubInactive(.account, label: "Claude account", value: p.account, place: place)
                }
                HubPageField(label: "When it runs out", hint: TeamStanding.Inactive.fallback.sentence(place)) {
                    HubInactive(.fallback, label: "When it runs out", value: "none", place: place)
                }
            }
            HubPageSection(title: "3 · Rules", sub: "lines of CLAUDE.md, instructions to the agents: nothing enforces them") {
                Toggle("Merge to main after green checks and the reviewer's pass", isOn: $p.alone.merge).toggleStyle(.checkbox)
                Toggle("Deploy previews", isOn: $p.alone.previews).toggleStyle(.checkbox)
                Toggle("Deploy to production (it can be rolled back)", isOn: $p.alone.production).toggleStyle(.checkbox)
                (Text("Always yours: ").bold() + Text(NewProject.alwaysYours) + Text(" · with a step and a reason; " + NewProject.alwaysYoursHow(place)).foregroundColor(HubPalette.faint))
                    .font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                HubPageField(label: "Weekly budget", hint: TeamStanding.Inactive.budget.sentence(place)) {
                    HubInactive(.budget, label: "Weekly budget", value: "none", place: place)
                }
            }
            HubPageSection(title: "4 · Team", sub: "start from a template, from blank, or from none") {
                HubTeamEditor(draft: $p.team, start: $start, starts: [.none, .blank] + TeamCatalog.templates.map { .template($0.slug) }, place: place)
            }
            HubPageSection(title: "What happens when you press Create") {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(project.plan.enumerated()), id: \.offset) { i, line in
                        Text("\(i + 1). \(line)").font(.system(size: 12.5)).foregroundStyle(Color(hub: 0xC9D1D7))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HubPageProblems(problems: p.name.isEmpty ? [] : project.problems)
            if let result = teams.result, !teams.busy { Text(result).font(.system(size: 12)).foregroundStyle(HubPalette.muted) }
            HStack(spacing: 8) {
                Button("Create project") {
                    let made = project
                    Task { if await teams.create(made) { done(HubProjectRef(root: made.folder, host: made.host)) } }
                }
                    .buttonStyle(HubButtonStyle(kind: .primary)).disabled(!project.problems.isEmpty || teams.busy)
                    .accessibilityIdentifier("hub.np.create")
                Button("Cancel") { teams.page = nil }.buttonStyle(HubButtonStyle())
                if teams.busy { ProgressView().controlSize(.small) }
            }
        }
        .onChange(of: start) { _, next in
            switch next {
            case .none, .current: p.team = nil
            case .blank: p.team = TeamDraft.blank(name: p.name.isEmpty ? "project" : p.name)
            case .template(let slug): p.team = TeamCatalog.template(slug)?.draft()
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { p.parent = url.path }
    }
}

/// «Attach a project…» (§4.7, the mock's `ofView`): a machine and a folder
/// that exists, what LampBoard found there, then Attach — and a session there
/// now, with the choices every start has, when asked.
struct HubAttachPage: View {
    @ObservedObject var teams: HubTeams
    let hosts: [String]
    let recent: (_ host: String?) -> [String]
    let conversations: (_ path: String, _ host: String?) async -> Int
    let attach: (_ path: String, _ host: String?, _ start: StartChoices?, _ team: HubAttachTeam?) -> Void
    @State private var host = ""
    @State private var path = ""
    @State private var browsing = false
    @State private var found: [AttachFindings.Finding]?
    @State private var looked = ""
    @State private var lookedFolder = ""
    @State private var start = true
    @State private var choices = StartChoices(settings: Preferences().sessionPermissions)
    @State private var started = false
    /// The team already in the folder, as it was read (J7).
    @State private var reading: TeamBringIn.Reading?
    @State private var teamFiles: [String: String] = [:]
    @State private var toTasks = false
    @State private var account = ""
    @State private var hasTeam = false

    var body: some View {
        HubPage(title: "Attach a project", meta: "A folder that already exists, on this Mac or another machine", cancel: { teams.page = nil }) {
            Text("Pick the folder. LampBoard reads it and shows what it found before anything happens. It never moves or renames a folder.")
                .font(.system(size: 12.5)).foregroundStyle(HubPalette.muted)
            HubPageSection(title: "1 · Where") {
                HubPageField(label: "Machine") {
                    Picker("", selection: $host) {
                        Text("This Mac").tag("")
                        ForEach(hosts, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    .onChange(of: host) { _, _ in path = ""; browsing = false; found = nil; reading = nil }
                }
                HubPageField(label: "Folder") {
                    HStack {
                        TextField(host.isEmpty ? "/Users/you/project" : "/home/you/project", text: $path)
                            .textFieldStyle(.roundedBorder).accessibilityIdentifier("hub.attach.path")
                            // Return looks; looked already, it attaches.
                            .onSubmit { if canAttach { attachNow() } else { Task { await look() } } }
                        if host.isEmpty {
                            Button("Choose…", action: choose).buttonStyle(HubButtonStyle())
                        } else {
                            Button("Browse…") { browsing = true }.buttonStyle(HubButtonStyle())
                        }
                        Button("Look in this folder") { Task { await look() } }.buttonStyle(HubButtonStyle())
                            .disabled(!path.hasPrefix("/")).accessibilityIdentifier("hub.attach.look")
                    }
                    if !path.hasPrefix("/") { Text(DisabledReason.folder).font(.system(size: 11)).foregroundStyle(HubPalette.faint) }
                }
                if !host.isEmpty, browsing { RemoteFolderBrowser(host: host, path: $path, id: "hub.attach") }
                let folders = recent(host.isEmpty ? nil : host)
                if !folders.isEmpty, !browsing {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Folders its sessions worked in").font(.system(size: 11, weight: .semibold)).foregroundStyle(HubPalette.faint)
                        ForEach(folders.prefix(5), id: \.self) { folder in
                            Button(folder) { path = folder; Task { await look() } }.buttonStyle(.link).font(.system(size: 12))
                        }
                    }
                }
            }
            if let found {
                HubPageSection(title: "2 · What LampBoard found", sub: looked) {
                    ForEach(Array(found.enumerated()), id: \.offset) { _, f in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(f.mark == .ok ? "✓" : f.mark == .warn ? "!" : "·").font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(f.mark == .ok ? HubPalette.greenInk : f.mark == .warn ? HubPalette.amberInk : HubPalette.muted)
                                .frame(width: 14)
                            Text(f.text).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .accessibilityIdentifier("hub.attach.found")
                if let reading {
                    HubAttachTeamSection(teams: teams, reading: reading, host: host.isEmpty ? nil : host, toTasks: $toTasks, account: $account,
                                         edit: edit, kept: TeamBringIn.keptName(Date())) { Task { await readTeam(lookedFolder) } }
                }
                HubPageSection(title: "3 · Start a session there now", sub: "the same choices as every start") {
                    Toggle("Start a session there now", isOn: $start).toggleStyle(.checkbox)
                    if start { StartChoicesForm(choices: $choices, host: host.isEmpty ? nil : host, id: "hub.attach") }
                }
                HStack(spacing: 8) {
                    Button("Attach", action: attachNow)
                        .buttonStyle(HubButtonStyle(kind: .primary)).disabled(found.first?.text.hasPrefix("No folder") == true)
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("hub.attach.attach")
                    Button("Cancel") { teams.page = nil }.buttonStyle(HubButtonStyle())
                }
            }
        }
        .task {
            guard !started else { return }
            started = true
            if let folder = teams.preset?.folder { teams.preset = nil; path = folder; await look() }
        }
    }

    private var canAttach: Bool {
        found.map { $0.first?.text.hasPrefix("No folder") != true } == true && path.trimmingCharacters(in: .whitespaces) == lookedFolder
    }

    /// The sidecar as the person chose; nil while nothing is chosen.
    private var edit: TeamBringIn.Edit? {
        TeamBringIn.edit(sidecar: teamFiles[TeamFormat.sidecar] ?? "", tasks: toTasks, account: account.isEmpty ? nil : account)
    }

    private func attachNow() {
        attach(lookedFolder, host.isEmpty ? nil : host, start ? choices : nil, hasTeam ? HubAttachTeam(edit: edit, base: teamFiles) : nil)
    }

    /// The folder's team, read whole (J7): what Attach will register.
    private func readTeam(_ folder: String) async {
        let read = await teams.bringInReading(HubProjectRef(root: folder, host: host.isEmpty ? nil : host))
        reading = read?.reading
        teamFiles = read?.files ?? [:]
    }

    private func look() async {
        let folder = path.trimmingCharacters(in: .whitespaces)
        guard folder.hasPrefix("/") else { return }
        let machine = host.isEmpty ? nil : host
        let script = AttachFindings.script(folder: folder)
        let out: String?
        if let machine {
            out = await ProjectSource.ssh(machine, NewSession.posix(script))
        } else {
            out = await ProjectSource.run("/bin/sh", ["-c", script])
        }
        let n = await conversations(folder, machine)
        found = out.map { AttachFindings.parse($0, conversations: n) } ?? [AttachFindings.Finding(.warn, "Could not look at \(folder)\(machine.map { " on \($0)" } ?? ""): no answer.")]
        looked = folder + (machine.map { " · \($0)" } ?? "")
        lookedFolder = folder
        reading = nil
        teamFiles = [:]
        toTasks = false
        account = ""
        hasTeam = out?.contains("\nteam=1") == true
        if hasTeam { await readTeam(folder) }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { path = url.path; Task { await look() } }
    }
}
