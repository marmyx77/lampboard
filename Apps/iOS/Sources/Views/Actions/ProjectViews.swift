import LampBoardCore
import SwiftUI

/// Projects (H1.1-4, H1.4-1): each machine's, the ones kept by its service
/// (`lampd projects`) and then the folders its sessions work in — the Core's
/// own list (`ProjectList`). A project opens on its sessions, a new session, a
/// past conversation, its files and a shell.
struct ProjectsView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let open: (Destination) -> Void

    @State private var kept: [String: [AttachedProject]] = [:]
    @State private var problems: [String: String] = [:]
    @State private var adding: String?

    var body: some View {
        NavigationStack {
            List {
                if store.actionSources.isEmpty {
                    Text("Projects are a machine's: add one in Settings › Machines.")
                        .foregroundStyle(Theme.muted)
                }
                ForEach(store.actionSources, id: \.id) { machine in
                    Section {
                        ForEach(entries(of: machine.id), id: \.id) { entry in
                            Button {
                                dismiss()
                                afterDismissal { open(.project(ProjectPlace(sourceId: machine.id, path: entry.path))) }
                            } label: {
                                ProjectLine(entry: entry)
                            }
                            .accessibilityIdentifier("projects.\(entry.name)")
                        }
                        if let problem = problems[machine.id] {
                            Text(problem).font(.footnote).foregroundStyle(Theme.muted)
                        }
                        NavigationLink {
                            BrowseView(sourceId: machine.id, start: nil) { folder in attach(folder, on: machine.id) }
                        } label: {
                            Label(ActionName.attachProject.label, systemImage: "plus")
                        }
                        .accessibilityIdentifier("projects.add")
                    } header: {
                        Text(machine.name)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.window)
            .navigationTitle("Projects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .overlay { BusyNote() }
            .actionNoteAlert()
        }
        .task { await load() }
    }

    private func entries(of sourceId: String) -> [ProjectList.Entry] {
        ProjectViews.entries(kept: kept[sourceId] ?? [], sessions: store.sessions(ofSource: sourceId))
    }

    private func load() async {
        for machine in store.actionSources {
            guard let actions = store.actions(forSource: machine.id) else { continue }
            do {
                kept[machine.id] = try await actions.projects()
                problems[machine.id] = nil
            } catch {
                problems[machine.id] = error.localizedDescription
            }
        }
    }

    private func attach(_ folder: String, on sourceId: String) {
        guard let actions = store.actions(forSource: sourceId) else { return }
        Task {
            if let list = await store.perform("Keeping it…", title: "Projects", { try await actions.projects(.attach(folder)) }) {
                kept[sourceId] = list
            }
        }
    }
}

enum ProjectViews {
    /// The Core's list from what the phone has: the kept projects, and the rows.
    static func entries(kept: [AttachedProject], sessions: [LightSession]) -> [ProjectList.Entry] {
        ProjectList.entries(attached: kept, sessions: sessions.map {
            ProjectList.Seen(id: $0.id, path: $0.project, host: nil, updatedAt: $0.updatedAt)
        })
    }
}

/// One project in a list: its name, its folder, how many sessions are there.
struct ProjectLine: View {
    let entry: ProjectList.Entry

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: entry.attached ? "folder.fill" : "folder")
                .foregroundStyle(entry.attached ? Theme.accent : Theme.muted)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).foregroundStyle(Theme.ink)
                Text(entry.path).font(.system(.caption, design: .monospaced)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer()
            if !entry.sessionIds.isEmpty {
                Text("\(entry.sessionIds.count)").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
        }
    }
}

/// One project of a machine: its sessions, and what can be done there.
struct ProjectScreen: View {
    @Environment(LightsStore.self) private var store
    let place: ProjectPlace
    let open: (Destination) -> Void

    @State private var kept: [AttachedProject]?
    @State private var newSession = false
    @State private var resuming = false
    @State private var removing = false

    var body: some View {
        List {
            Section("Sessions") {
                let here = sessions
                if here.isEmpty {
                    Text("No session works here now.").foregroundStyle(Theme.muted)
                }
                ForEach(here) { session in
                    Button { open(store.destination(for: session)) } label: {
                        HStack(spacing: 10) {
                            LampView(status: session.status, size: 11, calm: true)
                            Text(session.displayName).foregroundStyle(Theme.ink)
                            Spacer()
                            Text(session.status.label).font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                    .accessibilityIdentifier("project.session.\(session.id.prefix(8))")
                }
            }
            Section {
                Button { newSession = true } label: { Label(ActionName.newSessionHere.label, systemImage: "plus.circle") }
                    .accessibilityIdentifier("project.new")
                Button { resuming = true } label: { Label(ActionName.resumePast.label, systemImage: "clock.arrow.circlepath") }
                    .accessibilityIdentifier("project.resume")
                NavigationLink {
                    FilesView(sourceId: place.sourceId, root: place.path, relative: nil, cite: nil)
                } label: {
                    Label("Files", systemImage: "doc.text")
                }
                .accessibilityIdentifier("project.files")
                Button {
                    open(.live(LiveTerminal(sourceId: place.sourceId, kind: .shell(root: place.path),
                                            title: "Shell · \(place.name)")))
                } label: {
                    Label("Shell", systemImage: "terminal")
                }
                .accessibilityIdentifier("project.shell")
            }
            if let kept {
                Section {
                    let isKept = kept.contains { $0.path == place.path }
                    Button(isKept ? ActionName.removeFromProjects.label : ActionName.keepInProjects.label) {
                        if isKept { removing = true } else { keep(true) }
                    }
                    .confirmationDialog(RemoveProjectQuestion.title(place.name), isPresented: $removing, titleVisibility: .visible) {
                        Button(RemoveProjectQuestion.confirm, role: .destructive) { keep(false) }
                            .accessibilityIdentifier("project.detach.confirm")
                        Button(RemoveProjectQuestion.cancel, role: .cancel) {}
                    } message: {
                        Text(RemoveProjectQuestion.message(hasTeam: false))
                    }
                        .accessibilityIdentifier(isKept ? "project.detach" : "project.attach")
                } footer: {
                    Text("Kept by \(store.machineName(for: place.sourceId))'s LampBoard service, for every device.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.window)
        .navigationTitle(place.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.panel, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.project")
        .sheet(isPresented: $newSession) {
            NewSessionView(sourceId: place.sourceId, folder: place.path, open: open).preferredColorScheme(.dark)
        }
        .sheet(isPresented: $resuming) {
            ResumeView(place: place, open: open).preferredColorScheme(.dark)
        }
        .task {
            kept = try? await store.actions(forSource: place.sourceId)?.projects()
        }
    }

    private var sessions: [LightSession] {
        store.sessions(ofSource: place.sourceId).filter { $0.project == place.path }.sorted { $0.updatedAt > $1.updatedAt }
    }

    private func keep(_ on: Bool) {
        guard let actions = store.actions(forSource: place.sourceId) else { return }
        let path = place.path
        Task {
            let list = await store.perform(on ? "Keeping it…" : "Removing it…", title: "Projects") {
                try await actions.projects(on ? .attach(path) : .detach(path))
            }
            if let list { kept = list }
        }
    }
}

/// «Resume a conversation…» (H1.4-7, R6-3): the project's past conversations
/// on that machine; one a process holds now opens where it runs, never taken up
/// a second time.
struct ResumeView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let place: ProjectPlace
    let open: (Destination) -> Void

    @State private var items: [PastConversations.Item]?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                if let items {
                    if items.isEmpty { Text("No conversation here yet.").foregroundStyle(Theme.muted) }
                    ForEach(items) { item in
                        Button { pick(item) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(store.session(item.id)?.displayName ?? String(item.id.prefix(8)))
                                        .foregroundStyle(Theme.ink)
                                    Text(item.modified.formatted(date: .abbreviated, time: .shortened))
                                        .font(.footnote).foregroundStyle(Theme.muted)
                                }
                                Spacer()
                                if item.isLive { Text("running").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent) }
                            }
                        }
                        .accessibilityIdentifier("resume.\(item.id.prefix(8))")
                    }
                } else if let problem {
                    Text(problem).foregroundStyle(Theme.muted)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.window)
            .navigationTitle("Resume in \(place.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .overlay { BusyNote() }
            .actionNoteAlert()
        }
        .task { await load() }
    }

    private func load() async {
        guard let actions = store.actions(forSource: place.sourceId) else { return }
        let live = Set(store.sessions(ofSource: place.sourceId).map(\.id))
        do {
            items = try await actions.conversations(in: place.path, live: live)
        } catch {
            problem = error.localizedDescription
        }
    }

    private func pick(_ item: PastConversations.Item) {
        if item.isLive, let session = store.session(item.id) {
            dismiss()
            afterDismissal { open(store.destination(for: session)) }
            return
        }
        guard let actions = store.actions(forSource: place.sourceId) else { return }
        let source = place.sourceId, folder = place.path, title = place.name
        Task {
            let started = await store.perform("Resuming on \(actions.machineName)…", title: "Resume") {
                try await actions.start(folder: folder, name: nil, start: .resume(sessionId: item.id, permissions: actions.startMode))
            }
            guard let tmux = started else { return }
            dismiss()
            afterDismissal { open(.live(LiveTerminal(sourceId: source, kind: .tmux(tmux), title: title, sessionId: item.id))) }
        }
    }
}
