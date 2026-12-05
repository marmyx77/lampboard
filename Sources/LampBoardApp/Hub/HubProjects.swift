import AppKit
import LampBoardCore
import LampBoardMacSource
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

/// The projects' part of the Hub's first column (hub-terminale R3), drawn as
/// the approved mock's `.prj` rows: the label and «+ Add», then each project
/// with its chevron, the lamp of its most urgent conversation, its name, its
/// machine and time, and that conversation's line. A click opens the project
/// page at the centre; the chevron opens its conversations under it, the
/// team's director first; «…» holds what starts there and the team.
struct HubProjectsSection: View {
    @ObservedObject var model: HubModel
    @ObservedObject var projects: ProjectStore
    @ObservedObject var store: StateStore
    @ObservedObject var teams: HubTeams
    /// The projects with conversations: the panel's own rows, drawn as the mock's.
    let rows: AnyView
    @State private var resuming: ProjectList.Entry?
    /// Its own key: the section's old one folded a list the conversations were not in.
    @AppStorage("hub.columnShown", store: Preferences.sharedDefaults) private var shown = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text("PROJECTS").css(11, .semibold).tracking(0.66).foregroundStyle(HubPalette.faint)
                    .contentShape(Rectangle()).onTapGesture { shown.toggle() }
                    .tooltip(shown ? "Click to fold the projects" : "Click to list the projects")
                    .accessibilityAddTraits(.isButton).accessibilityValue(shown ? "expanded" : "collapsed")
                    .accessibilityIdentifier("hub.projects.fold")
                if !shown {
                    MockMark(text: "folded", words: "Click «Projects» to list them")
                    // Folded, it lights up if one asks, as the hidden ones do.
                    if let urgent = store.state.sessions.values.map(\.status).filter({ $0.clearsOnFocus }).min(by: { $0.urgencyRank < $1.urgencyRank }) {
                        MockLamp(status: urgent, blinks: true).scaleEffect(0.75).padding(.leading, 4).drawn("folded:\(urgent.rawValue)")
                    }
                }
                Spacer(minLength: 4)
                Menu { HubPlusMenu(model: model) } label: { Text("+ Add") }
                    .menuStyle(.button).buttonStyle(MockLinkStyle(size: 11.5)).menuIndicator(.hidden).fixedSize()
                    .tooltip(Menus.plusTooltip)
                    .accessibilityIdentifier("hub.projects.add")
            }
            .frame(height: MockLine.box(11.5))
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 4)
            if shown { rows }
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
                                    permissions: choices.permissions, account: choices.chosenAccount)
            }, cancel: { resuming = nil }, choices: StartChoices(settings: settings))
        }
        .onChange(of: model.resumeAsked) { _, asked in
            guard let asked else { return }
            model.resumeAsked = nil
            // A folder of this Mac, or a project's key (its machine and folder).
            resuming = ProjectList.entries(attached: projects.attached, state: store.state)
                .first { $0.id == asked || ($0.path == asked && $0.host == nil) }
        }
    }

    /// The projects listed: LampMaster's own folder is its row, not a project.
    static func entries(model: HubModel) -> [ProjectList.Entry] {
        ProjectList.entries(attached: model.deps.projects.attached, state: model.deps.store.state)
            .filter { $0.host != nil || $0.path != LampMasterConductor.folder.path }
    }

    /// The column as drawn, for the tests' report: every heading with what it says, the
    /// lines under it, and then the ones of «No session».
    static func report(model: HubModel) -> [[String: Any]] {
        guard let list = HubColumnData.list(model: model) else { return [] }
        let page = model.deps.teams?.page?.project
        let directors = model.deps.teams?.directors ?? []
        func heading(_ ref: HubProjectRef, _ name: String, _ group: ProjectColumn.Group?) -> [String: Any] {
            let facts = ProjectColumn.facts(HubColumnData.project(ref, model: model), group: group)
            return ["key": Workspace(path: ref.root, host: ref.host).key, "name": name, "machine": HubProjectRow.machine(ref.host), "selected": page == ref,
                    "stopped": facts.contains(.stopped), "silent": group?.silent ?? 0,
                    "facts": facts.map { "\($0)" }, "card": ProjectColumn.card(name: name, HubColumnData.project(ref, model: model), group: group, now: Date()),
                    "menu": ProjectMenuContext(ref, model: model).map { MenuEntriesView.report($0.entries) } ?? []]
        }
        let groups: [[String: Any]] = list.groups.map { group in
            func line(_ member: RowSession) -> [String: Any] {
                ["id": member.id, "name": member.name, "lamp": member.session.status.rawValue, "line": HubProjectRow.line(member.session),
                 "time": HubProjectRow.timeText(member.session), "ctx": HubProjectRow.context(member.session) ?? NSNull(),
                 "tm": HubProjectRow.clock(member.session), "director": directors.contains(member.id)]
            }
            var out = heading(group.row.hubRef, HubRows.name(group.row), group)
            out["open"] = group.isOpen
            out["canFold"] = group.canFold
            out["lamp"] = group.row.status.rawValue
            out["children"] = group.lines.map(line)
            out["folded"] = group.folded.map(line)
            out["conversations"] = (group.lines + group.folded).map(line)
            out["team"] = HubColumnData.project(group.row.hubRef, model: model).leader ?? NSNull()
            out["conversationMenu"] = model.conversationMenu(group.row.primary).map { MenuEntriesView.report($0.entries) } ?? []
            return out
        }
        func empty(_ entry: ProjectList.Entry, none: Bool) -> [String: Any] {
            heading(entry.ref, HubColumnData.name(entry, model: model), nil).merging(["none": none, "unchecked": !none]) { $1 }
        }
        return groups + list.standing.map { empty($0, none: false).merging(["standing": true]) { $1 } }
            + list.unchecked.map { empty($0, none: false) } + list.noSession.map { empty($0, none: true) }
            + list.checking.map { empty($0, none: false).merging(["unchecked": false, "checking": true]) { $1 } }
    }

    /// The zone «Hidden», drawn or folded: its projects, with their lamp and their menu («Show»).
    static func hiddenReport(model: HubModel) -> [[String: Any]] {
        guard let list = HubColumnData.list(model: model) else { return [] }
        func one(_ ref: HubProjectRef, _ name: String, _ lamp: String?) -> [String: Any] {
            ["key": Workspace(path: ref.root, host: ref.host).key, "name": name, "hidden": true, "lamp": lamp ?? NSNull(),
             "menu": ProjectMenuContext(ref, model: model).map { MenuEntriesView.report($0.entries) } ?? []]
        }
        return list.hiddenGroups.map { one($0.row.hubRef, HubRows.name($0.row), $0.row.status.rawValue) }
            + list.hiddenEmpty.map { one($0.ref, HubColumnData.name($0, model: model), nil) }
    }
}

/// The column's data, asked by the views and by the tests' report alike.
@MainActor
enum HubColumnData {
    static func list(model: HubModel, state: TrafficLightState? = nil, options: ColumnOptions? = nil, expanded: Set<String>? = nil) -> ProjectColumn.List? {
        guard let panel = model.deps.panel() else { return nil }
        let teams = model.deps.teams
        let entries = HubProjectsSection.entries(model: model)
        // Which kept folders are gone is asked of their machines out of the drawing (row 44).
        Task { @MainActor [weak model] in model?.checkFolders(entries) }
        let gone = model.goneFolders
        return ProjectColumn.list(state ?? model.deps.store.state, options: options ?? panel.columnOptions,
                                  entries: entries, expanded: expanded ?? panel.preferences.expandedRows,
                                  directors: shared(model).directors,
                                  sight: { host in model.deps.store.remoteSight[host].map { $0.reachable ? .answers : .silent } ?? .unknown },
                                  // Made here, or with a team on its machine: a project, session or not.
                                  stands: { ProjectColumn.stands(made: $0.made, team: teams?.team($0.ref)?.live) },
                                  // LampMaster's folder has its own row: it is no hidden project.
                                  apart: [Workspace(path: LampMasterConductor.folder.path).key],
                                  gone: { gone.contains($0.workspaceKey) })
            .with(loose: ProjectColumn.loose(teams?.nodes ?? [:], entries: entries, anyHost: AppConfig.isUsingHomeOverride ? ["test"] : []))
    }

    /// What is the same for every project of one drawing, read once: the preferences and the
    /// Inbox are not asked twenty-eight times a redraw.
    struct Shared {
        let directors: Set<String>
        let muted: Set<String>
        let needsYou: [String: Int]
        let broken: [String: Int]

        @MainActor init(_ model: HubModel) {
            directors = model.deps.teams?.directors ?? []
            muted = model.deps.panel()?.preferences.mutedWorkspaces ?? []
            let rows = model.deps.inbox?.inbox?.rows ?? []
            needsYou = rows.filter { $0.section == "needsYou" }.reduce(into: [:]) { $0[$1.project, default: 0] += 1 }
            broken = rows.filter { $0.section == "broken" }.reduce(into: [:]) { $0[$1.project, default: 0] += 1 }
        }
    }

    private static var current: Shared?

    /// The same for everything drawn in one turn of the run loop, the Hub's column and the panel's.
    static func shared(_ model: HubModel) -> Shared {
        if let current { return current }
        let made = Shared(model)
        current = made
        DispatchQueue.main.async { current = nil }
        return made
    }

    static func project(_ ref: HubProjectRef, model: HubModel) -> ProjectColumn.Project {
        let shared = shared(model)
        var project = ProjectColumn.Project()
        project.path = ref.host == nil ? ProjectPage.tilde(ref.root, home: AppConfig.homeDirectory.path) : ref.root
        project.host = ref.host
        if let live = model.deps.teams?.team(ref)?.live {
            project.stopped = live.projectStopped == true
            project.account = live.account.isEmpty ? nil : live.account
            if live.mode == .org, let director = live.director {
                project.leader = live.roles.first { $0.slug == director }?.name ?? director
            } else {
                project.flatTeam = true
            }
        }
        project.muted = shared.muted.contains(Workspace(path: ref.root, host: ref.host).key)
        if let host = ref.host, let sight = model.deps.store.remoteSight[host], !sight.reachable {
            project.cannotCheck = true
            project.lastAnswer = sight.answeredAt
        }
        // The project page's own mapping (`HubProjectPageData`).
        project.needsYou = shared.needsYou[ref.name] ?? 0
        project.broken = shared.broken[ref.name] ?? 0
        return project
    }

    static func name(_ entry: ProjectList.Entry, model: HubModel) -> String {
        RowNames.name(of: entry.workspaceKey, in: model.deps.panel()?.preferences.rowNames ?? [:]) ?? entry.name
    }
}

/// What a conversation's line says, for the column and the project page.
enum HubProjectRow {
    /// The conversation's line, as the panel's row says it.
    static func line(_ session: SessionState?) -> String {
        guard let session else { return "No conversation running" }
        return RowActivity.line(for: ColumnRow(id: session.id, workspace: session.workspace, sessions: [session]), now: Date())
    }

    /// `.tm` after the machine's letter, as the mock writes it: « 34% · 25m», or « · 2d».
    static func timeText(_ session: SessionState?) -> String {
        guard let session else { return "" }
        return (session.context.map { " " + $0.label } ?? "") + " · " + clock(session)
    }

    static func context(_ session: SessionState) -> Int? { session.context?.percent }

    /// How long it has been working, why it stopped, or when it last spoke.
    static func clock(_ session: SessionState) -> String {
        let now = Date()
        switch session.status {
        case .working, .waiting:
            // A quarter of an hour on one tool: how long on that, marked (5.7).
            if let stuck = session.stuckTool(at: now) { return "⌛ " + CompactDuration.label(seconds: now.timeIntervalSince(stuck.since)) }
            return CompactDuration.label(seconds: session.statusDuration(at: now))
        case .failed: return (session.failureReason ?? .unknown).shortLabel
        case .idle, .awaiting, .ready: return RelativeTime.label(for: session.updatedAt, now: now)
        }
    }

    static func machine(_ host: String?) -> String { host.map(MachineMark.initial(host:)) ?? "M" }

    /// The machine's letter, the context and the time: the project page's nodes, on hover.
    @MainActor static func time(_ session: SessionState, host: String?) -> some View {
        HStack(alignment: .top, spacing: 0) {
            MockMachine(letter: machine(host)).padding(.top, 1).accessibilityLabel(host.map { "On \($0)" } ?? "This Mac")
            if HubRows.showsRing(session) { HubContextRing(session: session).padding(.leading, 4) }
            Text(" · " + clock(session)).css(11).monospacedDigit().offset(y: -0.5)
        }
        .foregroundStyle(HubPalette.faint).fixedSize()
    }
}

/// The panel's own ring with the model's letter, small; the figures are in the line's
/// card, with «≥» for a floor and why when there are none.
struct HubContextRing: View {
    let session: SessionState
    private static let size: CGFloat = 14

    var body: some View {
        ContextRing(reading: session.context)
            .scaleEffect(Self.size / Layout.contextRingSize).frame(width: Self.size, height: Self.size)
            .drawn("ring:\(session.id.prefix(8)):" + (session.context?.label ?? "unread"))
            .accessibilityLabel("context " + (session.context?.label ?? "not read yet"))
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
    /// Kept running, the account, the permission mode; Settings' to begin with.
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

extension ProjectColumn.List {
    /// The list with the loose teams of the machines (item 57).
    func with(loose: [ProjectColumn.LooseTeam]) -> Self {
        var out = self
        out.loose = loose
        return out
    }
}
