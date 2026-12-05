import ClarcChatKit
import Combine
import Foundation
import LampBoardCore
import SwiftUI

/// What the Hub needs from the rest of the app, handed in once (D149).
struct HubDependencies {
    let store: StateStore
    let queue: WaitingQueueModel
    let lampMaster: LampMasterService?
    let lampMasterActions: LampMasterActions?
    /// The panel's own view, rows and all, with a click that selects here (D150).
    let sidebar: (_ select: @escaping (String) -> Void) -> AnyView
    /// Where a session's transcript is read from, here or on its machine.
    let chatSource: (String) -> LiveChatModel.Source?
    /// The same engine as a click in the panel: the session's own window.
    let openRealWindow: (String) -> Void
    /// The session's project: its folder, and its machine when not this Mac (D156).
    let project: (String) -> (root: String, host: String?)?
    /// The tools the session ran lately, oldest first, for the files' marks.
    let tools: (String) -> [(name: String, detail: String?)]
    /// The terminal that reaches the session, when LampBoard can open one:
    /// its tmux here or on its machine, or its background job (hub-terminale R1).
    let target: (String) -> LiveTarget?
    /// The terminals, shared with the live view's windows: one attach a session.
    let live: LiveWindowController
    /// «Move to LampBoard» for a session in VS Code (D135); `nil` when it cannot move.
    let move: (String) -> (() -> Void)?
    /// The projects attached to the Hub (hub-terminale R3).
    let projects: ProjectStore
    /// The machines in Settings › Other machines.
    let hosts: () -> [String]
    /// The sessions another machine's probe says are running there.
    let liveOn: (String) -> Set<String>
    /// Where the processes holding a conversation run, when the probe knows
    /// them: more than one is two writers.
    let holders: (String) -> [String]
    /// «End session…» for a session (D168); the tests' wish ends it unasked.
    let end: (String) -> Void
    /// The Registro's Inbox from the machines' `lampd` (ADR-69, D191).
    var inbox: HubInboxFeed? = nil
    /// The teams: the machines' as they run, this Mac's from the disk, and
    /// the pages that make and change them (§4.3, §4.7).
    var teams: HubTeams? = nil
    /// What comes back by itself, on every machine (parity mock 6).
    var recurring: HubRecurring? = nil
    /// The skills each machine keeps (parity mock 7).
    var skills: HubSkills? = nil
    /// A project's first conversation (mock 7).
    var interview: HubInterview? = nil
    /// The Today page: the day's readings, what happened, where the person left off (D4).
    var today: HubTodayFeed? = nil
    /// «Search or ask…»: the panel's own command bar, the same search and the same LampMaster.
    var bar: CommandBarModel? = nil
    /// The panel's rows as it renders them, and which projects are open: the Hub's column draws them.
    var column: () -> (rendering: ColumnRendering, expanded: Set<String>) = { (.empty, []) }
    /// Every project's row, the hidden and the filtered ones too.
    var everything: () -> [ColumnRow] = { [] }
    /// The column's foot: the panel's actions, and what its ⋯ needs to know.
    var footActions: () -> PanelActions? = { nil }
    var footState: () -> PanelMenuState? = { nil }
    /// The panel, whose choices by folder the projects' menus change.
    var panel: () -> PanelController? = { nil }
    /// Opens a project onto its conversations, by `Workspace.key`, as its chevron does.
    var expandProject: (String) -> Void = { _ in }
    let endConfirmed: (String) -> Void
}

/// The Hub's state: which session is open, and what its centre shows.
///
/// The centre is the session's own terminal whenever LampBoard can open one
/// (hub-terminale, 11 October 2026): Claude Code's whole interface, its
/// commands, models, modes, questions and Esc, with nothing imitated. A session
/// LampBoard cannot reach (one in VS Code's panel, in the Claude app) is read
/// from its transcript, and offers to move here.
@MainActor
final class HubModel: ObservableObject {

    /// LampMaster's row, above the sessions (D151).
    static let lampMasterId = "lampmaster"
    /// The Inbox's row, at the top of the column (ADR-69).
    static let inboxId = "inbox"
    /// The Today page's row, under the Inbox (D4).
    static let todayId = "today"

    enum Centre: Equatable {
        case none
        /// LampMaster's row: its own terminal when its session runs (R10).
        case lampMaster(LiveTarget?)
        /// The session's terminal.
        case terminal(LiveTarget)
        /// Its terminal is in a window of its own, until brought back.
        case inWindow(LiveTarget)
        /// Read from its transcript: LampBoard has no terminal into it.
        case reading(String)
        /// The Registro's Inbox (ADR-69).
        case inbox
        /// The Today page (D4).
        case today
    }

    @Published var selected: String?
    /// The item the conversation at the centre was opened from, while it is.
    @Published var fromItem: HubFromItem?
    /// A project whose Resume sheet a probe asked for, by its folder: the
    /// projects' section opens it as the project's menu would.
    @Published var resumeAsked: String?
    @Published private(set) var centre: Centre = .none
    /// The kept projects whose folder their machine says is not there (row 44), by workspace key:
    /// drawn nowhere in the column, kept in the list for when the folder comes back.
    @Published private(set) var goneFolders: Set<String> = []
    /// Folders of found conversations their machine said are not there (101), by `ProjectList.key`, with when.
    private(set) var foundGone: Set<String> = []
    private var foundAsked: [String: Date] = [:]
    private var foldersAsked: [String: (paths: [String], at: Date)] = [:]
    /// How often a machine is asked again which kept folders it has.
    static let foldersEvery: TimeInterval = 300
    /// Said over the centre when two processes hold the chosen conversation.
    @Published private(set) var twoWriters: String?
    /// Sessions LampBoard just started, shown before their row exists.
    @Published private(set) var pending: [String: SessionLauncher.Pending] = [:]
    /// The transcript of a session read in the centre.
    @Published private(set) var reader: LiveChatModel?
    /// The first-run guide, until the person has read it (the person's choice).
    @Published var guideShown = !Preferences.sharedDefaults.bool(forKey: HubModel.guideKey)
    static let guideKey = "hub.terminalGuideSeen"

    func dismissGuide() {
        guideShown = false
        Preferences.sharedDefaults.set(true, forKey: Self.guideKey)
    }

    let deps: HubDependencies
    /// The open session's project, and its shells (D156).
    let files = HubFilesModel()
    let shells = HubShells()
    private var readerFor: String?
    private var shown = false
    private var cancellables = Set<AnyCancellable>()

    init(deps: HubDependencies) {
        self.deps = deps
        deps.inbox?.openInterview = { [weak self] host, task in self?.openInterview(host, task) }
        files.tools = deps.tools
        // A turn of the run loop later: `$selected` speaks before the value is
        // stored, and the centre is worked out from the stored one.
        $selected.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] id in
            // Chosen and let go in the same turn: what came after it is what is open.
            if self?.selected == id { self?.open(id) }
        }.store(in: &cancellables)
        // A session can become reachable after it is chosen (its tmux pane is
        // learnt every ten seconds, a move ends in a background job), or stop
        // being so: the centre follows, once a second.
        Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.refreshCentre() }
            .store(in: &cancellables)
    }

    var session: SessionState? {
        guard let selected, selected != Self.lampMasterId, selected != Self.inboxId,
              selected != Self.todayId else { return nil }
        return deps.store.state.session(named: selected)
    }

    /// The conversation whose terminal is at the centre: the selected session's,
    /// or LampMaster's own.
    var centreSessionId: String? {
        guard case .terminal = centre else { return nil }
        return selected == Self.lampMasterId ? conductor?.sessionId : selected
    }

    /// The warning for a conversation held by several processes, or `nil`.
    static func twoWriters(_ holders: [String]) -> String? {
        guard holders.count > 1 else { return nil }
        let places = holders.dropLast().joined(separator: ", ") + " and " + (holders.last ?? "")
        return "This conversation is open \(holders.count == 2 ? "twice" : "\(holders.count) times"): in \(places). "
            + "Two processes writing one conversation fork it: close the one you are not using."
    }

    /// A session LampBoard started, chosen and shown at once (hub-terminale R4).
    func show(_ started: SessionLauncher.Pending) {
        pending[started.sessionId] = started
        guard started.reveal else { return }
        if selected == started.sessionId { open(started.sessionId) } else { selected = started.sessionId }
    }

    /// The row's actions in the Hub (menus, drags), for the project page's lines; set once the Hub is built.
    var rowActions: (() -> RowActions?)?
    /// The first column brought back when it is collapsed; set once the Hub is built.
    var revealSidebar: (() -> Void)?

    /// A click that chooses what the centre shows: again on the one already chosen,
    /// a page over it (New project, Attach, a project's) goes.
    func choose(_ id: String) {
        if selected == id { open(id) } else { selected = id }
    }

    /// A conversation opened by hand, anywhere in the Hub: read, as a click on its row reads it.
    func openConversation(_ id: String) {
        if deps.store.state.sessions[id] != nil { deps.store.markSeen(sessionId: id) }
        choose(id)
    }

    /// A conversation opened from an item of the Inbox: read, and with the item over it.
    func openFromItem(_ from: HubFromItem) {
        if deps.store.state.sessions[from.session] != nil { deps.store.markSeen(sessionId: from.session) }
        fromItem = from
        choose(from.session)
    }

    /// The menu of a conversation, for the centre's header (P12).
    func conversationMenu(_ session: SessionState) -> SessionMenuContext? {
        guard let panel = deps.panel(), let actions = rowActions?() else { return nil }
        let row = row(of: session.id)
        return SessionMenuContext(session: session, row: row, director: row?.sessions.first { deps.teams?.directors.contains($0.id) == true }?.id,
                                  panel: panel, actions: actions)
    }

    /// The panel's rows in the Hub, whole: hidden, filtered and at rest with the others.
    func row(of id: String) -> ColumnRow? {
        deps.everything().first { row in row.sessions.contains { $0.id == id } }
    }

    /// Return on a project page: its most urgent conversation, as a double click on its row.
    func openMostUrgent(_ ref: HubProjectRef) -> Bool {
        guard let row = deps.everything().first(where: { $0.workspace.path == ref.root && $0.workspace.host == ref.host }) else { return false }
        guard let actions = rowActions?() else { return false }
        actions.open(row)
        return true
    }

    /// «New session…», with the machine and the folder at the centre: the project page's, the
    /// project's whose first conversation it shows, or the open session's (`NewSession.place`).
    func newSessionHere() {
        let session = selected.flatMap { deps.store.state.sessions[$0] }
        let page = deps.teams?.page
        var interview: (host: String, project: String)?
        if case .interview(let host, let task)? = page, let wire = deps.interview?.wire, wire.task == task { interview = (host, wire.project) }
        let place = NewSession.place(project: page?.project.map { ($0.host, $0.root) }, interview: interview,
                                     attached: deps.teams?.projects.attached ?? [], session: session.map { ($0.workspace.host, $0.workspace.path) })
        openNewSession?(place.host, place.folder)
    }

    /// What the centre's header says: the row's, or the start's until the row comes.
    var heading: (status: SessionStatus?, name: String, meta: String)? {
        if let session {
            var parts = [session.workspace.name, session.workspace.host ?? "This Mac", HubConversationView.surface(session)]
            if let letter = session.context?.modelInitial, !letter.isEmpty { parts.append(letter) }
            return (session.status, session.displayName, parts.joined(separator: " · "))
        }
        guard let id = selected, let started = pending[id] else { return nil }
        return (nil, started.name, [(started.folder as NSString).lastPathComponent, started.host ?? "This Mac", "starting"]
            .joined(separator: " · "))
    }

    /// The terminal shown, if any: the frame to seat, the attach made once.
    func terminalView(for target: LiveTarget) -> NSView? { deps.live.hosted(target) }

    func terminal(for target: LiveTarget) -> NSView? { deps.live.hostedTerminal(target) }

    func hasLeft(_ target: LiveTarget) -> Bool { deps.live.hostedEnded(target) }

    func reattach(_ target: LiveTarget) { deps.live.reattachHosted(target) }

    /// The session's terminal in a window of its own.
    func popOut() {
        guard case .terminal(let target) = centre else { return }
        deps.live.open(target)
        refreshCentre()
    }

    /// Its window's terminal back in the centre: the same attach.
    func bringBack() {
        guard case .inWindow(let target) = centre else { return }
        _ = deps.live.hosted(target)
        refreshCentre()
    }

    private func open(_ id: String?) {
        if id != nil { deps.teams?.page = nil }
        if let from = fromItem, id != from.session { fromItem = nil }
        showFiles(id)
        refreshCentre()
    }

    /// The project beside the session: its row's, or the folder it was started
    /// in while it has no row yet.
    private func showFiles(_ id: String?) {
        // The project page chose no session: the project's files stay beside it.
        if id == nil, let ref = deps.teams?.page?.project {
            return files.show(session: nil, root: ref.root, host: ref.host)
        }
        let started = id.flatMap { pending[$0] }.map { (root: $0.folder, host: $0.host) }
        let project = id.flatMap { $0 == Self.lampMasterId || $0 == Self.inboxId || $0 == Self.todayId ? nil : deps.project($0) } ?? started
        files.show(session: id, root: project?.root, host: project?.host)
    }

    private func refreshCentre() {
        guard shown else { return }
        let next: Centre
        // Started sessions nobody chose are dropped once their row has come.
        // And those that never came, after ten minutes.
        let old = Date().addingTimeInterval(-600)
        let arrived = pending.filter { id, started in
            id != selected && (started.at < old || (deps.store.state.sessions[id] != nil && deps.target(id) != nil))
        }.keys
        if !arrived.isEmpty { arrived.forEach { pending[$0] = nil } }
        if selected == Self.inboxId {
            next = .inbox
        } else if selected == Self.todayId {
            next = .today
        } else if selected == Self.lampMasterId {
            // Its terminal while its conversation runs, or while it is starting.
            let id = conductor?.sessionId
            let starting = id.map { pending[$0] != nil } ?? false
            // Running: its row has a terminal, which only a live session is given
            // (the panes are read off the main thread). Asking the processes here,
            // once a second, would be work on the main thread (D161).
            let running = id.map { deps.store.state.sessions[$0] != nil && deps.target($0) != nil } ?? false
            next = .lampMaster(running || starting ? id.flatMap { deps.target($0) ?? pending[$0]?.target } : nil)
        } else if let id = selected {
            // The row's own terminal once it has one; until then the one the
            // start made; else, a row without a terminal is read.
            let target: LiveTarget?
            if let session, let reached = deps.target(session.id) {
                // Published: set only when it changes, not once a second.
                if pending[id] != nil { pending[id] = nil }
                target = reached
            } else {
                target = pending[id]?.target
            }
            if let target {
                next = deps.live.isInWindow(target) ? .inWindow(target) : .terminal(target)
            } else if let session {
                next = .reading(session.id)
            } else {
                next = .none
            }
        } else {
            next = .none
        }
        let warning = Self.twoWriters(selected.map(deps.holders) ?? [])
        if warning != twoWriters { twoWriters = warning }
        guard next != centre else { return }
        Diagnostics.log("hub: centre \(Self.describe(centre)) → \(Self.describe(next))")
        centre = next
        if case .reading(let id) = next { read(id) } else { read(nil) }
    }

    static func describe(_ centre: Centre) -> String {
        switch centre {
        case .none: return "none"
        case .lampMaster(let target): return "lampMaster(\(target?.key ?? "-"))"
        case .terminal(let target): return "terminal(\(target.key))"
        case .inWindow(let target): return "inWindow(\(target.key))"
        case .reading(let id): return "reading(\(id.prefix(8)))"
        case .inbox: return "inbox"
        case .today: return "today"
        }
    }

    private func read(_ id: String?) {
        guard id != readerFor else { return }
        reader?.stop()
        reader = nil
        readerFor = id
        guard let id, let source = deps.chatSource(id) else { return }
        let model = LiveChatModel(source: source)
        model.start()
        reader = model
    }

    /// The Hub opened again: what closing ended (the reading, the terminals,
    /// git's questions) starts again on the session it shows.
    func resume() {
        shown = true
        centre = .none
        open(selected)
    }

    /// The project's team in the last column; set once the Hub is built.
    var revealTeam: ((HubProjectRef) -> Void)?
    /// A file of the open project in the last column; set once the Hub is built.
    var revealFile: ((String) -> Void)?
    /// A section of the project page to scroll to (the tests' and screenshots' wish).
    @Published var projectScroll: String?
    /// The project whose page opens with its add-role form open.
    @Published var addingRole: HubProjectRef?

    func addRole(_ ref: HubProjectRef) {
        openProject(ref)
        addingRole = ref
    }

    /// «How it works» for a project's team, at the centre.
    func openTeamHow(_ ref: HubProjectRef) {
        deps.teams?.page = .teamHow(ref)
        if selected != nil { selected = nil }
        deps.teams?.reload(ref)
    }

    /// The project page at the centre (the mock's `projView`): a click on a
    /// project in the column. No session is chosen; the project is beside it.
    func openProject(_ ref: HubProjectRef) {
        deps.teams?.page = .project(ref)
        if selected == nil { showFiles(nil) } else { selected = nil }
        deps.teams?.reload(ref)
    }

    /// The Usage page (the mock's link at the column's foot); on a tab, when one is meant.
    func openUsage(_ tab: SpendPage.Tab = .overview) {
        deps.teams?.spend?.wish.tab = tab
        deps.teams?.page = .usage
        if selected != nil { selected = nil }
        showFiles(nil)
    }

    /// «Made»: what the items made (A-W11).
    func openMade() {
        deps.teams?.page = .made
        if selected != nil { selected = nil }
        showFiles(nil)
    }

    /// A role's cap, where it is raised.
    func openCaps(_ ref: HubProjectRef, incident: String?) { openUsage(.caps) }

    /// A project's first conversation at the centre (J2): from «Talk to the chief», or its Inbox row.
    func openInterview(_ host: String, _ task: String) {
        deps.teams?.page = .interview(host, task)
        if selected != nil { selected = nil }
    }

    /// Recurring work at the centre: no session is chosen.
    func openRecurring(_ page: HubTeamPage = .recurring) {
        deps.teams?.page = page
        if selected != nil { selected = nil }
    }

    /// A file a run made, opened from a card of the Inbox or a first conversation, where a click once only
    /// selected its name (real use, 4 December 2026): read where it is, over ssh as the files column reads a
    /// machine's file, kept in this Mac's caches and opened in its own app. The Inbox keeps the files column
    /// aside (D191), so it is not opened there.
    @Published private(set) var madeOpened: (path: String, bytes: Int?)?
    func openMade(folder: String, path: String, host: String?) {
        let inside = path.hasPrefix(folder + "/") ? String(path.dropFirst(folder.count + 1)) : path
        let (root, relative) = inside.hasPrefix("/") ? ((inside as NSString).deletingLastPathComponent, (inside as NSString).lastPathComponent) : (folder, inside)
        Task {
            let data = await ProjectSource(root: root, host: host).read(relative)
            madeOpened = (relative, data?.count)
            guard let data else {
                Diagnostics.log("made: \(relative) could not be read on \(host ?? "this Mac")")
                return
            }
            guard !AppConfig.isUsingHomeOverride else { return }
            if host == nil { NSWorkspace.shared.open(URL(fileURLWithPath: root).appendingPathComponent(relative)); return }
            let kept = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("LampBoard/made/\(host ?? "")/\(UUID().uuidString.prefix(8))", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
                let file = kept.appendingPathComponent((relative as NSString).lastPathComponent)
                try data.write(to: file)
                NSWorkspace.shared.open(file)
            } catch {
                Diagnostics.log("made: \(relative) could not be kept: \(error.localizedDescription)")
            }
        }
    }

    /// Points the files and the team column at a project.
    func showProject(_ ref: HubProjectRef) {
        files.show(session: nil, root: ref.root, host: ref.host)
        deps.teams?.reload(ref)
    }

    /// «Search or ask…» and what is under it.
    lazy var ask = HubAskModel(model: self, bar: deps.bar ?? HubNoBar.bar)

    /// Starts sessions in projects; set once the Hub is built.
    var launcher: SessionLauncher?
    /// LampMaster as a session (R10); set once the Hub is built.
    var conductor: LampMasterConductor?
    /// LampMaster's cards shown instead of its conversation.
    @Published var lampMasterCards = false

    /// Starts LampMaster's session, or takes it up again, on its row.
    func startLampMaster() {
        failure = nil
        conductor?.start { [weak self] reason in self?.failed("LampMaster did not start", reason) }
        lampMasterCards = false
        choose(Self.lampMasterId)
    }

    /// A new conversation with LampMaster, after a Yes: the one running ends,
    /// with what it was told; its cards and rounds stay.
    func restartLampMaster(confirmed: Bool = false) {
        guard let conductor else { return }
        if conductor.sessionId != nil, !confirmed, !Alerts.confirm(
            title: "Start a new conversation with LampMaster?",
            message: "The one running now ends, and LampMaster starts again knowing nothing of it. Its cards and rounds stay.",
            confirmTitle: "New conversation"
        ) { return }
        failure = nil
        conductor.restart(end: { [weak self] id in self?.deps.endConfirmed(id) }) { [weak self] reason in
            self?.failed("LampMaster did not start", reason)
        }
        lampMasterCards = false
        choose(Self.lampMasterId)
    }

    /// Why the last start did not happen, for the tests' report.
    @Published private(set) var failure: String?
    /// The panel's «New session…» form, with a machine and a folder when given (D188).
    var openNewSession: ((_ host: String?, _ folder: String?) -> Void)?

    /// A new conversation in tmux, in `folder` here or on `host` (R4);
    /// `permissions` chosen for this start (D185), Settings' when `nil`;
    /// `account` the one it signs in with (D187), the default when `nil`.
    /// `agent`: another agent than Claude Code (r5.3 §21), in tmux.
    func startSession(folder: String, host: String?, name: String? = nil, keepsRunning: Bool = true,
                      permissions: NewSession.Permissions? = nil, account: NewSession.Account? = nil,
                      agent: SessionAgent? = nil, reveal: Bool = true, failed told: (@MainActor (String) -> Void)? = nil) {
        failure = nil
        let id = SessionLauncher.newSessionId()
        launcher?.launch(folder: folder, host: host,
                         start: agent.map { .agent($0, sessionId: id) } ?? .new(sessionId: id, account: account),
                         name: name, reveal: reveal,
                         keepsRunning: keepsRunning, permissions: permissions) { [weak self] reason in
            guard let reason else { return }
            self?.failed("The session did not start", reason)
            told?(reason)
        }
    }

    /// A conversation a process holds now, opened where it runs: its row's
    /// terminal in the Hub, or its reading when LampBoard has no terminal into it.
    func openRunning(_ id: String) {
        failure = nil
        guard deps.store.state.session(named: id) != nil else {
            return failed("The conversation runs somewhere LampBoard does not see",
                          "It is open in a process with no row in LampBoard yet: open it where it runs, or end that process first.")
        }
        openConversation(id)
    }

    /// A past conversation taken up (R5): in tmux unless it ends when closed,
    /// in `permissions` when chosen (D185), in `account` when chosen (D187, D188).
    /// The history is one for every account, so any of them can take it up.
    func resumeSession(_ id: String, folder: String, host: String?, keepsRunning: Bool = true,
                       permissions: NewSession.Permissions? = nil, account: NewSession.Account? = nil, reveal: Bool = true,
                       name: String? = nil) {
        failure = nil
        // A role's conversation (`name`) is named after the role: its row, its tmux session, its terminal (row 69).
        let name = NewSession.sessionName(name)
        launcher?.launch(folder: folder, host: host, start: .resume(sessionId: id, account: account, name: name), name: name, reveal: reveal,
                         keepsRunning: keepsRunning, permissions: permissions) { [weak self] reason in
            if let reason { self?.failed("The conversation was not taken up", reason) }
        }
    }

    /// Asks each machine, at once for a list that changed and else at most every `foldersEvery`,
    /// which of its kept projects with no session have no folder there any more; a machine that
    /// does not answer changes nothing.
    func checkFolders(_ entries: [ProjectList.Entry]) {
        let kept = Dictionary(grouping: entries.filter { $0.attached && $0.sessionIds.isEmpty }, by: { $0.host ?? "" })
        let now = Date()
        for (host, list) in kept {
            let paths = list.map(\.path).sorted()
            if let asked = foldersAsked[host], asked.paths == paths, now.timeIntervalSince(asked.at) < Self.foldersEvery { continue }
            foldersAsked[host] = (paths, now)
            guard let script = FolderCheck.script(paths) else { continue }
            Task { @MainActor [weak self] in
                let answer = host.isEmpty ? await ProjectSource.run("/bin/sh", ["-c", script])
                                          : await ProjectSource.ssh(host, NewSession.posix(script))
                guard let self, FolderCheck.answered(answer) else { return }
                let missing = FolderCheck.missing(answer ?? "", asked: paths)
                let next = self.goneFolders.subtracting(list.map(\.workspaceKey))
                    .union(list.filter { missing.contains($0.path) }.map(\.workspaceKey))
                if next != self.goneFolders { self.goneFolders = next }
            }
        }
    }

    /// Of the conversations the search found, the folders their machine says are not there (101): each
    /// machine asked once for all its folders, a folder again each time the search opens (108) and else at
    /// most every `foldersEvery`; a machine that does not answer takes nothing away.
    func goneOf(_ hits: [CommandBar.Found], opened: Date? = nil) async -> Set<String> {
        let now = Date()
        var byHost: [String: Set<String>] = [:]
        // Only a conversation read from its own machine: one read from the Mac's copy may be another machine's (row 43).
        for hit in hits {
            guard let cwd = hit.cwd, hit.host != nil else { continue }
            let key = ProjectList.key(path: cwd, host: hit.host)
            if foundGone.contains(key) || !FolderCheck.due(asked: foundAsked[key], opened: opened, now: now, every: Self.foldersEvery) { continue }
            foundAsked[key] = now
            byHost[hit.host!, default: []].insert(cwd)
        }
        for (host, folders) in byHost {
            let paths = folders.sorted()
            guard let script = FolderCheck.script(paths) else { continue }
            let answer = await ProjectSource.ssh(host, NewSession.posix(script))
            guard FolderCheck.answered(answer) else { continue }
            for path in FolderCheck.missing(answer ?? "", asked: paths) { foundGone.insert(ProjectList.key(path: path, host: host)) }
        }
        return foundGone
    }

    /// A past conversation the search found, taken up on the machine it was born on (row 43): the
    /// search reads Claude Code's copies of another machine's conversations (`ssh-<id>`) as this
    /// Mac's, so a folder that is not here is looked for on the machines LampBoard reaches.
    func resumeFound(_ id: String, folder: String, host: String?) {
        // Of another machine: taken up there only if its folder is still there (101).
        if let host, let script = FolderCheck.script([folder]) {
            Task { @MainActor [weak self] in
                let answer = await ProjectSource.ssh(host, NewSession.posix(script))
                let there: Bool? = FolderCheck.answered(answer) ? FolderCheck.missing(answer ?? "", asked: [folder]).isEmpty : nil
                guard let self else { return }
                if case .gone = CommandBar.birthplace(host: host, folderHere: false, machinesWithFolder: [], folderOnHost: there) {
                    self.foundGone.insert(ProjectList.key(path: folder, host: host))
                    return self.failed("The conversation was not taken up", "Its folder \(folder) is no longer on \(host): its project was taken away.")
                }
                self.resumeSession(id, folder: folder, host: host)
            }
            return
        }
        let here = host == nil && FileManager.default.fileExists(atPath: folder)
        guard host == nil, !here, let script = FolderCheck.script([folder]) else { return resumeSession(id, folder: folder, host: host) }
        let machines = Preferences().remoteHosts
        Task { @MainActor [weak self] in
            var has: [String] = []
            for machine in machines {
                let answer = await ProjectSource.ssh(machine, NewSession.posix(script))
                if FolderCheck.answered(answer), FolderCheck.missing(answer ?? "", asked: [folder]).isEmpty { has.append(machine) }
            }
            guard let self else { return }
            switch CommandBar.birthplace(host: nil, folderHere: false, machinesWithFolder: has) {
            case .machine(let machine): self.resumeSession(id, folder: folder, host: machine)
            case .here: self.resumeSession(id, folder: folder, host: nil)
            case .gone(let machine): self.failed("The conversation was not taken up", "Its folder \(folder) is no longer on \(machine).")
            case .unknown:
                self.failed("The conversation was not taken up", has.isEmpty
                    ? "There is no folder \(folder) on this Mac" + (machines.isEmpty ? ", and no other machine is set up." : ", nor on \(machines.joined(separator: ", "))." )
                    : "The folder \(folder) is on \(has.joined(separator: " and ")): open the project on the machine it ran on and resume it there.")
            }
        }
    }

    /// A conversation forked into a new one in tmux (D186): the original is not
    /// touched, and may go on running beside it.
    func forkSession(_ from: String, folder: String, host: String?, name: String?,
                     permissions: NewSession.Permissions? = nil, account: NewSession.Account? = nil) {
        failure = nil
        launcher?.launch(folder: folder, host: host,
                         start: .fork(from: from, sessionId: SessionLauncher.newSessionId(), account: account), name: name,
                         permissions: permissions) { [weak self] reason in
            if let reason { self?.failed("The conversation was not forked", reason) }
        }
    }

    private func failed(_ title: String, _ reason: String) {
        failure = reason
        // A fake home is a test's: a modal dialog would hold its main thread.
        guard !AppConfig.isUsingHomeOverride else { return Diagnostics.log("hub: \(title): \(reason)") }
        Alerts.tell(title: title, message: reason)
    }


    /// Text proposed to a session (a handoff, a LampMaster card, `@name …`):
    /// the Hub opens on it and the text waits in its terminal's prompt, for the
    /// person to read, change and send with Enter (D85, D165). `false` when
    /// LampBoard has no terminal into it.
    func propose(_ text: String, to id: String) -> Bool {
        guard let target = deps.target(id) else { return false }
        choose(id)
        refreshCentre()
        // The attach may still be starting: the paste waits for Claude Code's prompt.
        let key = target.key
        DispatchQueue.main.async { [weak self] in
            _ = self?.deps.live.hosted(target)
            self?.deps.live.pasteWhenReady(text, into: key)
        }
        return true
    }

    /// What `entry` offers to take up, read off the main thread.
    func pastConversations(_ entry: ProjectList.Entry) async -> [PastConversations.Item] {
        guard let host = entry.host else {
            let folder = entry.path
            return await Task.detached(priority: .userInitiated) { PastConversationReader.local(folder: folder) }.value
        }
        return await PastConversationReader.remote(folder: entry.path, host: host, live: deps.liveOn(host))
    }

    func close() {
        shown = false
        // Closed, it asked git every three seconds all the same (10 October 2026).
        files.pause()
        shells.endAll()
        read(nil)
        // The terminals leave; their sessions go on.
        deps.live.endHosted()
        centre = .none
    }
}
