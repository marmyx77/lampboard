import AppKit
import LampBoardCore
import SwiftUI

/// The past conversations of a project, read off the main thread: on this Mac
/// from its transcripts folder, elsewhere through the panel's ssh.
enum PastConversationReader {

    nonisolated static func local(folder: String) -> [PastConversations.Item] {
        let directory = AppConfig.homeDirectory.appendingPathComponent(".claude/projects", isDirectory: true)
            .appendingPathComponent(TranscriptLocator.directoryName(forWorkspace: folder), isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let live = Set(LiveSessionReader().readLiveSessions().map(\.sessionId))
        let dated = files.filter { $0.pathExtension == "jsonl" }.map { url -> (URL, Date) in
            (url, (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }
        let items = dated.map { PastConversations.Item(id: $0.0.deletingPathExtension().lastPathComponent, modified: $0.1, title: nil) }
        // Titles only for the ones shown: half a megabyte read from each.
        return PastConversations.pick(items, live: live).map { item in
            let url = directory.appendingPathComponent(item.id + ".jsonl")
            let head = (try? FileHandle(forReadingFrom: url)).flatMap { handle -> Data? in
                defer { try? handle.close() }
                return try? handle.read(upToCount: TranscriptTitleScanner.headLimit)
            }
            return PastConversations.Item(id: item.id, modified: item.modified, title: head.flatMap(TranscriptTitleScanner.title(in:)),
                                          isLive: item.isLive)
        }
    }

    nonisolated static func remote(folder: String, host: String, live: Set<String>) async -> [PastConversations.Item] {
        // Under sh: the other machine's login shell may not be POSIX.
        guard let listing = await ProjectSource.ssh(host, NewSession.posix(RemoteTranscripts.list(folder: folder))) else { return [] }
        return PastConversations.pick(PastConversations.remote(RemoteTranscripts.parse(listing), folder: folder), live: live)
    }
}

/// The projects' part of the Hub's first column (hub-terminale R3): the ones
/// attached, then the folders the sessions are in, each with what can be started
/// there.
struct HubProjectsSection: View {
    @ObservedObject var model: HubModel
    @ObservedObject var projects: ProjectStore
    @ObservedObject var store: StateStore
    @State private var resuming: ProjectList.Entry?
    @AppStorage("hub.projectsShown") private var shown = true

    var body: some View {
        // LampMaster's own folder is its row, not a project.
        let entries = ProjectList.entries(attached: projects.attached, state: store.state)
            .filter { $0.host != nil || $0.path != LampMasterConductor.folder.path }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Button { shown.toggle() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: shown ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                        Text("Projects").font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(HubPalette.muted)
                }
                .buttonStyle(.plain)
                Spacer()
                Menu {
                    Button("New project…") { model.deps.teams?.page = .newProject }
                        .keyboardShortcut("n", modifiers: [.command, .shift])
                    Button("Attach a project…") { model.deps.teams?.page = .attach }
                } label: { Image(systemName: "plus").font(.system(size: 11, weight: .semibold)) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .foregroundStyle(HubPalette.muted)
                    .help("New project, or attach one that exists, on this Mac or another machine")
                    .accessibilityIdentifier("hub.projects.add")
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            if shown {
                let list = VStack(alignment: .leading, spacing: 1) { ForEach(entries) { entry in row(entry) } }
                // Six fit; more scroll, in the same height, so the sessions keep their room.
                if entries.count > 6 {
                    ScrollView(.vertical) { list }.frame(height: 6 * 24)
                } else {
                    list.padding(.bottom, 4)
                }
            }
        }
        .sheet(item: $resuming) { entry in
            let settings = Preferences().sessionPermissions
            HubResumeSheet(entry: entry, load: { await model.pastConversations(entry) },
                           name: { id in store.state.sessions[id]?.displayName },
                           pick: { item, choices in
                resuming = nil
                // A conversation a process holds is opened where it runs: taking
                // it up again would make a second writer.
                if item.isLive { return model.openRunning(item.id) }
                model.resumeSession(item.id, folder: entry.path, host: entry.host, keepsRunning: choices.keepsRunning,
                                    permissions: choices.permissions(settings: settings), account: choices.chosenAccount)
            }, cancel: { resuming = nil }, choices: StartChoices(settings: settings))
        }
        .onChange(of: model.resumeAsked) { _, path in
            guard let path else { return }
            model.resumeAsked = nil
            resuming = ProjectList.entries(attached: projects.attached, state: store.state).first { $0.path == path && $0.host == nil }
        }
    }

    private func row(_ entry: ProjectList.Entry) -> some View {
        Menu {
            // What starts here, in the shape every start menu has (D188): the two
            // ways, each saying what becomes of it (D168); the same skipping
            // permissions (D185); the same in each other account (D187); the form.
            MenuEntriesView(entries: Menus.starts([.keepsRunning, .endsWhenClosed],
                                                  accounts: NewSession.Account.found(in: AppConfig.homeDirectory.path),
                                                  on: entry.host)) { command in
                switch command {
                case .start(let plan):
                    model.startSession(folder: entry.path, host: entry.host, keepsRunning: plan.keepsRunning,
                                       permissions: plan.permissions, account: plan.account)
                case .newSessionHere: model.openNewSession?(entry.host, entry.path)
                default: break
                }
            }
            // What runs here now, a click away in the Hub.
            ForEach(entry.sessionIds, id: \.self) { id in
                if let session = store.state.sessions[id] {
                    Button("Open “\(session.displayName)”") { model.selected = id }
                }
            }
            Button("Resume a past conversation…") { resuming = entry }
            Divider()
            // Its team (§4.3, §4.7): the column, and the pages that make or change it.
            let ref = HubProjectRef(root: entry.path, host: entry.host)
            Button("Team") { model.revealTeam?(ref) }
            if model.deps.teams?.team(ref) != nil {
                Button("Change team…") { model.deps.teams?.page = .changeTeam(ref) }
            } else {
                Button("Add a team…") { model.deps.teams?.page = .addTeam(ref) }
            }
            Divider()
            if entry.attached {
                Button("Remove from Projects") { projects.remove(entry.id) }
            } else {
                Button("Keep in Projects") { projects.add(path: entry.path, host: entry.host) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: entry.attached ? "folder.fill" : "folder").font(.system(size: 11))
                    .foregroundStyle(entry.attached ? HubPalette.accent : HubPalette.muted)
                Text(entry.name).font(.system(size: 12)).foregroundStyle(HubPalette.ink).lineLimit(1)
                if let host = entry.host {
                    Text(host).font(.system(size: 10)).foregroundStyle(HubPalette.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                if !entry.sessionIds.isEmpty {
                    Text("\(entry.sessionIds.count)").font(.system(size: 10, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(HubPalette.muted)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .accessibilityIdentifier("hub.project.\(entry.name)")
    }
}

/// «Resume a conversation…»: the project's past conversations, none that a
/// process holds now.
struct HubResumeSheet: View {
    let entry: ProjectList.Entry
    let load: () async -> [PastConversations.Item]
    /// The row's name of a conversation running now, when there is a row.
    let name: (String) -> String?
    /// The conversation picked, and the choices it is taken up with (D188).
    let pick: (PastConversations.Item, StartChoices) -> Void
    let cancel: () -> Void
    /// Kept running, the account, skipping permissions; Settings' to begin with.
    @State var choices: StartChoices
    @State private var items: [PastConversations.Item]?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Resume in \(entry.name)\(entry.host.map { " on \($0)" } ?? "")").font(.system(size: 15, weight: .bold))
            Text("A past conversation goes on in its own terminal in the Hub, in any account: the history is one. One running now opens where it runs: taking it up a second time would fork it.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Group {
                if let items, items.isEmpty {
                    Text("No conversation to take up here.").foregroundStyle(.secondary)
                } else if let items {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(items) { item in
                                Button { pick(item, choices) } label: {
                                    HStack {
                                        Text(item.title ?? name(item.id) ?? String(item.id.prefix(8))).lineLimit(1)
                                        Spacer()
                                        if item.isLive {
                                            Text("Running now · Open").foregroundStyle(Color.accentColor)
                                        } else {
                                            Text(RelativeTime.label(for: item.modified, now: Date())).foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.vertical, 4).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("hub.resume.\(item.id)")
                            }
                        }
                    }
                    .scrollIndicators(.visible)
                    .frame(height: HubListHeight.of(items.count, row: 26, most: 360))
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            StartChoicesForm(choices: $choices, host: entry.host, resumes: true, id: "hub.resume")
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .frame(width: 460)
        .task { items = await load() }
    }
}
