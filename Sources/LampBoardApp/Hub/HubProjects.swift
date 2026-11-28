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
    @AppStorage("hub.columnShown") private var shown = true

    var body: some View {
        // Attached projects with no conversation now: the panel has no row for them.
        let entries = Self.entries(model: model).filter { $0.sessionIds.isEmpty }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text("PROJECTS").css(11, .semibold).tracking(0.66).foregroundStyle(HubPalette.faint)
                    .contentShape(Rectangle()).onTapGesture { shown.toggle() }
                    .tooltip(shown ? "Click to fold the projects" : "Click to list the projects")
                    .accessibilityAddTraits(.isButton).accessibilityValue(shown ? "expanded" : "collapsed")
                    .accessibilityIdentifier("hub.projects.fold")
                if !shown { MockMark(text: "folded", words: "Click «Projects» to list them") }
                Spacer(minLength: 4)
                Menu {
                    Button("New project…") { model.deps.teams?.page = .newProject }
                        .keyboardShortcut("n", modifiers: [.command, .shift])
                    Button("Attach a project…") { model.deps.teams?.page = .attach }
                } label: { Text("+ Add") }
                    .menuStyle(.button).buttonStyle(MockLinkStyle(size: 11.5)).menuIndicator(.hidden).fixedSize()
                    .tooltip("New project, or attach one that exists, on this Mac or another machine")
                    .accessibilityIdentifier("hub.projects.add")
            }
            .frame(height: MockLine.box(11.5))
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 4)
            if shown { rows }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown ? entries : []) { entry in
                    HubProjectRow(model: model, teams: teams, store: store, entry: entry,
                                  menu: { AnyView(menu(entry)) })
                }
            }
            .padding(.horizontal, 6).padding(.bottom, 6)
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

    /// The rows as drawn, for the tests' report: the panel's projects (name,
    /// line, lamp, time, the conversations of an open one, the director first),
    /// then the attached ones with no conversation.
    static func report(model: HubModel) -> [[String: Any]] {
        let (rendering, expanded) = model.deps.column()
        let open = model.deps.teams?.page?.project
        let directors = model.deps.teams?.directors ?? []
        func one(_ row: ColumnRow) -> [String: Any] {
            var out: [String: Any] = ["name": row.displayName, "line": HubProjectRow.line(row.primary), "lamp": row.status.rawValue,
                                      "machine": HubProjectRow.machine(row.workspace.host), "time": HubProjectRow.timeText(row.primary),
                                      "ctx": HubProjectRow.context(row.primary) ?? NSNull(), "tm": HubProjectRow.clock(row.primary),
                                      "selected": open?.root == row.workspace.path && open?.host == row.workspace.host]
            if expanded.contains(row.id) {
                let shown = row.members
                let ids = ProjectPage.conversations(shown.map(\.id), director: shown.first { directors.contains($0.id) }?.id)
                let children = ids.compactMap { id in shown.first { $0.id == id } }
                out["conversations"] = children.map(\.name)
                out["children"] = children.map { ["id": $0.id, "name": $0.name, "lamp": $0.session.status.rawValue,
                                                  "line": HubProjectRow.line($0.session), "time": HubProjectRow.timeText($0.session),
                                                  "ctx": HubProjectRow.context($0.session) ?? NSNull(), "tm": HubProjectRow.clock($0.session)] as [String: Any] }
            }
            return out
        }
        let empty: [[String: Any]] = entries(model: model).filter { $0.sessionIds.isEmpty }.map { entry in
            ["name": entry.name, "line": HubProjectRow.line(nil), "lamp": SessionStatus.idle.rawValue, "machine": HubProjectRow.machine(entry.host),
             "time": "", "ctx": NSNull(), "tm": "", "selected": open?.root == entry.path && open?.host == entry.host]
        }
        var resting: [[String: Any]] = []
        if let summary = rendering.resting {
            resting = [["name": "Resting", "line": "\(summary.rows.count) projects", "open": summary.isOpen]] + (summary.isOpen ? summary.rows.map(one) : [])
        }
        return rendering.rows.map(one) + resting + empty
    }

    @ViewBuilder private func menu(_ entry: ProjectList.Entry) -> some View {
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
        // Its page and its team (§4.3, §4.7): the page, the column, the sheets that make or change it.
        let ref = HubProjectRef(root: entry.path, host: entry.host)
        Button("Project page") { model.openProject(ref) }
        Button("Team") { model.revealTeam?(ref) }
        if teams.team(ref) != nil {
            Button("Change team…") { teams.open(.changeTeam(ref), from: teams.page) }
            Button("How the team works") { model.revealTeam?(ref) }
        } else {
            Button("Add a team…") { teams.open(.addTeam(ref), from: teams.page) }
        }
        Divider()
        if entry.attached {
            Button("Remove from Projects") { projects.remove(entry.id) }
        } else {
            Button("Keep in Projects") { projects.add(path: entry.path, host: entry.host) }
        }
    }
}

/// A project of the column (`.prj`) and, open, its conversations (`.row.child`).
struct HubProjectRow: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    @ObservedObject var store: StateStore
    let entry: ProjectList.Entry
    let menu: () -> AnyView
    @State private var hovering = false

    private var ref: HubProjectRef { HubProjectRef(root: entry.path, host: entry.host) }

    var body: some View {
        let open = model.openProjects.contains(entry.id)
        let top = Self.top(entry, store: store)
        let selected = teams.page == .project(ref)
        VStack(alignment: .leading, spacing: 0) {
            // `.prj`: 16 · 18 · name · time, 6 apart; the line under the last two.
            HStack(alignment: .top, spacing: 6) {
                Button { toggle() } label: {
                    MockChevron(open: open).foregroundStyle(HubPalette.faint).frame(width: 16, height: 14).contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.top, 1)
                .accessibilityLabel(open ? "Hide conversations" : "Show conversations")
                .accessibilityIdentifier("hub.project.twisty.\(entry.name)")
                MockLamp(status: top?.status ?? .idle).padding(.top, 3).frame(width: 18, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .top, spacing: 6) {
                        HStack(alignment: .center, spacing: 0) {
                            Text(entry.name).css(13, .semibold).truncationMode(.tail)
                            Menu { menu() } label: { MockDots() }
                                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                                .foregroundStyle(HubPalette.faint).padding(.leading, 4).padding(.horizontal, 2)
                                .opacity(hovering ? 1 : 0)
                                .accessibilityLabel("Menu")
                                .accessibilityIdentifier("hub.project.menu.\(entry.name)")
                        }
                        .frame(height: Self.nameBox, alignment: .top)
                        Spacer(minLength: 0)
                        Self.time(top, host: entry.host)
                    }
                    Text(Self.line(top)).css(12).foregroundStyle(HubPalette.muted).truncationMode(.tail)
                }
            }
            .padding(.leading, 5).padding(.trailing, 9).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 9).fill(selected ? HubPalette.soft : hovering ? Color.white.opacity(0.035) : .clear))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? HubPalette.line2 : .clear, lineWidth: 1))
            .contentShape(Rectangle())
            .onTapGesture { model.openProject(ref) }
            .onHover { hovering = $0 }
            .contextMenu { menu() }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("hub.project.\(entry.name)")
            if open {
                ForEach(Self.conversations(entry, teams: teams, store: store), id: \.id) { session in child(session) }
            }
        }
    }

    /// The name's line: a 13-point line made taller by the hidden «…» beside it, as the mock's is.
    static let nameBox: CGFloat = 19.63
    static let childNameBox: CGFloat = 18.94

    private func toggle() {
        if model.openProjects.contains(entry.id) { model.openProjects.remove(entry.id) } else { model.openProjects.insert(entry.id) }
    }

    private func child(_ session: SessionState) -> some View {
        let selected = model.selected == session.id
        // `.row.child`: 18 · name · time, 9 apart; the line under the last two.
        return HStack(alignment: .top, spacing: 9) {
            MockLamp(status: session.status).padding(.top, 3).frame(width: 18, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top, spacing: 9) {
                    Text(session.displayName).css(12.5, .medium).truncationMode(.tail)
                        .frame(height: Self.childNameBox, alignment: .top)
                    Spacer(minLength: 0)
                    Self.time(session, host: entry.host)
                }
                Text(Self.line(session)).css(12).foregroundStyle(HubPalette.muted).truncationMode(.tail)
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9).fill(selected ? HubPalette.soft : .clear))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? HubPalette.line2 : .clear, lineWidth: 1))
        .padding(.leading, 18)
        .contentShape(Rectangle())
        .onTapGesture { model.selected = session.id }
        .accessibilityIdentifier("hub.project.child.\(session.id.prefix(8))")
    }

    /// The conversation whose lamp and line the project shows: the most urgent.
    static func top(_ entry: ProjectList.Entry, store: StateStore) -> SessionState? {
        let sessions = entry.sessionIds.compactMap { store.state.sessions[$0] }
        // The mock's order: needs you, failed, to read, working, waiting, at rest; the most recent first among equals.
        return sessions.enumerated().min { a, b in
            (rank(a.element.status), a.offset) < (rank(b.element.status), b.offset)
        }?.element
    }

    private static func rank(_ status: SessionStatus) -> Int {
        [SessionStatus.awaiting, .failed, .ready, .working, .waiting, .idle].firstIndex(of: status) ?? 6
    }

    /// The project's conversations, the team's director first.
    static func conversations(_ entry: ProjectList.Entry, teams: HubTeams?, store: StateStore) -> [SessionState] {
        let director = teams?.team(HubProjectRef(root: entry.path, host: entry.host))?.live.directorSession
        return ProjectPage.conversations(entry.sessionIds, director: director).compactMap { store.state.sessions[$0] }
    }

    /// The conversation's line, as the panel's row says it.
    static func line(_ session: SessionState?) -> String {
        guard let session else { return "No conversation running" }
        return RowActivity.line(for: ColumnRow(id: session.id, workspace: session.workspace, sessions: [session]), now: Date())
    }

    /// `.tm` after the machine's letter, as the mock writes it: « 34% · 25m», or « · 2d».
    static func timeText(_ session: SessionState?) -> String {
        guard let session else { return "" }
        return (contextLabel(session).map { " " + $0 } ?? "") + " · " + clock(session)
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

    /// `.tm`: the machine's letter, the context, the time. The context in the
    /// mock's own place for it, always there when known: amber from 80%, red from
    /// 95%, «—» when the conversation was compacted since it was read.
    static func time(_ session: SessionState?, host: String?) -> some View {
        HStack(alignment: .top, spacing: 0) {
            MockMachine(letter: machine(host)).padding(.top, 1)
                .tooltip(host.map { "On \($0)" } ?? "This Mac" + (session.map { " · " + HubConversationView.surface($0) } ?? ""))
                .accessibilityLabel(host.map { "On \($0)" } ?? "This Mac")
            if let session {
                if let reading = session.context, let label = contextLabel(session) {
                    Text(" " + label).css(11).monospacedDigit().offset(y: -0.5).foregroundStyle(contextColor(reading))
                }
                Text(" · " + clock(session)).css(11).monospacedDigit().offset(y: -0.5)
            }
        }
        .foregroundStyle(HubPalette.faint).fixedSize()
    }

    /// «34%», «≥34%» for a floor, «—» when compacted; nil when nothing was read.
    static func contextLabel(_ session: SessionState) -> String? {
        guard let reading = session.context else { return nil }
        return reading.percent != nil || reading.confidence == .unknown ? reading.label : nil
    }

    static func contextColor(_ reading: ContextReading) -> Color {
        switch reading.percent ?? 0 {
        case 95...: return Color(hub: 0xF7C2BB)
        case 80...: return HubPalette.amberInk
        default: return HubPalette.faint
        }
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
