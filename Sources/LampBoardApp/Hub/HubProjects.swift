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
            var out: [String: Any] = ["name": HubRows.name(row), "line": HubRows.line(row, HubProjectRow.line(row.primary)), "lamp": row.status.rawValue,
                                      "machine": HubProjectRow.machine(row.workspace.host), "time": HubProjectRow.timeText(row.primary),
                                      "ctx": HubProjectRow.context(row.primary) ?? NSNull(), "tm": HubProjectRow.clock(row.primary),
                                      "selected": open?.root == row.workspace.path && open?.host == row.workspace.host]
            let ref = HubProjectRef(root: row.workspace.path, host: row.workspace.host)
            out["menu"] = ProjectMenuContext(ref, model: model).map { MenuEntriesView.report($0.entries) } ?? []
            out["conversationMenu"] = model.conversationMenu(row.primary).map { MenuEntriesView.report($0.entries) } ?? []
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
             "time": "", "ctx": NSNull(), "tm": "", "selected": open?.root == entry.path && open?.host == entry.host,
             "menu": ProjectMenuContext(HubProjectRef(root: entry.path, host: entry.host), model: model).map { MenuEntriesView.report($0.entries) } ?? []]
        }
        var resting: [[String: Any]] = []
        if let summary = rendering.resting {
            resting = [["name": "Resting", "line": "\(summary.rows.count) projects", "open": summary.isOpen]] + (summary.isOpen ? summary.rows.map(one) : [])
        }
        return rendering.rows.map(one) + resting + empty
    }
}

/// The attached projects with no conversation now: the panel has no row for them.
struct HubEmptyProjects: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    @ObservedObject var projects: ProjectStore
    @ObservedObject var store: StateStore

    var body: some View {
        let all = HubProjectsSection.entries(model: model).filter { $0.sessionIds.isEmpty }
        let hidden = model.deps.panel()?.preferences.hiddenWorkspaces ?? []
        let out = all.filter { hidden.contains(Workspace(path: $0.path, host: $0.host).key) }
        ForEach(all.filter { entry in !out.contains(entry) }) { entry in
            HubProjectRow(model: model, teams: teams, entry: entry)
        }
        if !out.isEmpty { HubHiddenEmptyRow(model: model, teams: teams, entries: out) }
    }
}

/// The hidden projects that have no conversation: the hidden ones' own line counts
/// the rows the panel has, and has none of these.
struct HubHiddenEmptyRow: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    let entries: [ProjectList.Entry]

    var body: some View {
        Text("\(entries.count) hidden project\(entries.count == 1 ? "" : "s") with no conversation").css(12).foregroundStyle(HubPalette.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .contentShape(Rectangle())
            .onTapGesture { for entry in entries { model.deps.panel()?.toggleHidden(Workspace(path: entry.path, host: entry.host).key) } }
            .contextMenu {
                ForEach(entries) { entry in
                    Menu(entry.name) { HubProjectMenu(model: model, teams: teams, ref: HubProjectRef(root: entry.path, host: entry.host), moves: (false, false)) }
                }
            }
            .tooltip("Hidden projects: \(entries.map(\.name).joined(separator: ", "))\nClick to bring them back into the column.")
            .accessibilityAddTraits(.isButton).accessibilityIdentifier("hub.hiddenEmpty")
    }
}

/// A project of the column (`.prj`) with no conversation: its page on a click, its
/// menu to start one.
struct HubProjectRow: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    let entry: ProjectList.Entry
    @State private var hovering = false

    private var ref: HubProjectRef { HubProjectRef(root: entry.path, host: entry.host) }
    /// The name the person gave its folder, as a row with conversations shows it.
    private var name: String {
        RowNames.name(of: Workspace(path: entry.path, host: entry.host).key, in: model.deps.panel()?.preferences.rowNames ?? [:]) ?? entry.name
    }

    var body: some View {
        let selected = teams.page == .project(ref)
        // `.prj`: 16 · 18 · name · time, 6 apart; the line under the last two.
        HStack(alignment: .top, spacing: 6) {
            MockChevron(open: false).foregroundStyle(HubPalette.faint).frame(width: 16, height: 14).padding(.top, 1)
            MockLamp(status: .idle).padding(.top, 3).frame(width: 18, alignment: .topLeading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top, spacing: 6) {
                    HStack(alignment: .center, spacing: 0) {
                        Text(name).css(13, .semibold).truncationMode(.tail)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(name), no conversation running" + (entry.host.map { ", on \($0)" } ?? ""))
                            .accessibilityAddTraits(.isButton).accessibilityAction { model.openProject(ref) }
                        if hovering, entry.attached {
                            Image(systemName: "folder.fill").font(.system(size: 10, weight: .medium)).foregroundStyle(HubPalette.faint)
                                .padding(.leading, 4).tooltip("Kept in Projects").accessibilityLabel("Kept in Projects")
                        }
                        Menu { menu } label: { MockDots() }
                            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                            .foregroundStyle(HubPalette.faint).padding(.leading, 4).padding(.horizontal, 2)
                            .opacity(hovering ? 1 : 0)
                            .accessibilityLabel("Menu")
                            .accessibilityIdentifier("hub.project.menu.\(entry.name)")
                    }
                    .frame(height: Self.nameBox, alignment: .top)
                    Spacer(minLength: 0)
                    Self.time(nil, host: entry.host)
                }
                Text(Self.line(nil)).css(12).foregroundStyle(HubPalette.muted).truncationMode(.tail)
            }
        }
        .padding(.leading, 5).padding(.trailing, 9).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 9).fill(selected ? HubPalette.soft : hovering ? Color.white.opacity(0.035) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? HubPalette.line2 : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture { model.openProject(ref) }
        .onHover { hovering = $0 }
        .contextMenu { menu }
        .tooltip([name, entry.path + (entry.host.map { " on \($0)" } ?? ""), "No conversation running. Click for its page; the right click starts one."]
            .joined(separator: "\n"))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.project.\(entry.name)")
    }

    /// The same menu a project with conversations has (D193).
    private var menu: some View { HubProjectMenu(model: model, teams: teams, ref: ref, moves: (false, false)) }

    /// The name's line: a 13-point line made taller by the hidden «…» beside it, as the mock's is.
    static let nameBox: CGFloat = 19.63
    static let childNameBox: CGFloat = 18.94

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

    /// `.tm`: the machine's letter, the context, the time. The context is the panel's
    /// own ring with the model's letter, small, in the mock's place for the figure; the
    /// figures are in the row's card, with «≥» for a floor and why when there are none.
    static func time(_ session: SessionState?, host: String?) -> some View {
        HStack(alignment: .top, spacing: 0) {
            MockMachine(letter: machine(host)).padding(.top, 1)
                .tooltip((host.map { "On \($0)" } ?? "This Mac") + (session.map { " · " + HubConversationView.surface($0) } ?? ""))
                .accessibilityLabel(host.map { "On \($0)" } ?? "This Mac")
            if let session {
                if HubRows.showsRing(session) {
                    ContextRing(reading: session.context)
                        .scaleEffect(ringSize / Layout.contextRingSize).frame(width: ringSize, height: ringSize)
                        .padding(.leading, 4)
                        .drawn("ring:\(session.id.prefix(8)):" + (session.context?.label ?? "unread"))
                        .accessibilityLabel("context " + (session.context?.label ?? "not read yet"))
                }
                Text(" · " + clock(session)).css(11).monospacedDigit().offset(y: -0.5)
            }
        }
        .foregroundStyle(HubPalette.faint).fixedSize()
    }

    private static let ringSize: CGFloat = 14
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
