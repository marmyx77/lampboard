import AppKit
import ClarcChatKit
import Combine
import LampBoardCore
import SwiftUI

/// The Hub (D149): a window of columns, the last depth of ⌘⇧L where the Plancia
/// was. The sessions on the left are the panel's own rows; the chosen session's
/// own terminal is beside them (hub-terminale); the files, the preview and the
/// project's shell come and go with the toolbar's icons. Columns are an
/// `NSSplitView`: the widths and what is shown are kept by macOS between launches.
@MainActor
final class HubWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate {

    let model: HubModel
    private let sidebarContent: (_ select: @escaping (String) -> Void) -> AnyView
    var onVisibilityChange: () -> Void = {}

    // Not private: `HubWindowShell.swift`, the window as the app's own, works on both.
    var window: NSWindow?
    var split: NSSplitViewController?
    /// The tests' way to the app around the Hub (fake home only).
    var appTest: (([String: Any]) -> Bool)?
    var appReport: (() -> [String: Any])?
    let shell = HubWindowShell()
    private var sidebarHost: NSHostingController<HubSidebarView>?
    /// The system's own panel, while it is open.
    private var choosing: NSOpenPanel? { NSApp.windows.lazy.compactMap { $0 as? NSOpenPanel }.first(where: \.isVisible) }
    private var toolButtons: [NSToolbarItem.Identifier: NSButton] = [:]
    private var toolSymbols: [NSToolbarItem.Identifier: String] = [:]
    var cancellables = Set<AnyCancellable>()

    private static let sidebarItem = NSToolbarItem.Identifier("hub.sidebar")
    private static let filesItem = NSToolbarItem.Identifier("hub.files")
    private static let previewItem = NSToolbarItem.Identifier("hub.preview")
    private static let terminalItem = NSToolbarItem.Identifier("hub.terminal")
    /// The open project's team, in the last column (§4.3).
    private static let teamItem = NSToolbarItem.Identifier("hub.teamColumn")
    /// «New project…» ⇧⌘N (§4.7).
    private static let newProjectItem = NSToolbarItem.Identifier("hub.newProject")
    /// «New session…», the panel's form, from the Hub too (D188).
    private static let newSessionItem = NSToolbarItem.Identifier("hub.newSession")
    private static let sidebarCollapsedKey = "hubSidebarCollapsed"
    private static let filesShownKey = "hubFilesShown"

    init(model: HubModel) {
        self.model = model
        self.sidebarContent = model.deps.sidebar
        super.init()
        model.revealTeam = { [weak self] ref in
            self?.model.showProject(ref)
            self?.setLast(.team, shown: true)
        }
        model.revealSidebar = { [weak self] in
            guard let self, self.split?.splitViewItems.first?.isCollapsed == true else { return }
            self.toggleSessions()
        }
        // Return on a project page opens its most urgent conversation, as a double
        // click on its row does; never while something is typed.
        returnKey = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 36 || event.keyCode == 76, event.window === self.window, self.window?.attachedSheet == nil,
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  !(self.window?.firstResponder is NSText), case .project(let ref)? = self.model.deps.teams?.page,
                  self.model.deps.teams?.stopAsk == nil, self.model.openMostUrgent(ref) else { return event }
            return nil
        }
        // Escape closes the field's list wherever the keys are in the window: the column, the
        // centre, a terminal. Real use, 4 December 2026 (item 63): it stayed until another click.
        escapeKey = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53, event.window === self.window, self.window?.attachedSheet == nil,
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  !self.model.ask.entries.isEmpty else { return event }
            self.model.ask.bar.clear()
            return nil
        }
        // A click anywhere but the field and its list closes the list too (item 63, 05/12: the
        // results stayed over the column until another field took the keys). The click goes on.
        outsideClick = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, event.window === self.window, self.window?.attachedSheet == nil,
                  !self.model.ask.entries.isEmpty, let host = self.sidebarHost?.view else { return event }
            let p = host.convert(event.locationInWindow, from: nil)
            let top = host.isFlipped ? p : CGPoint(x: p.x, y: host.bounds.height - p.y)
            guard !(host.bounds.contains(p) && self.model.ask.frame.contains(top)) else { return event }
            self.model.ask.bar.clear()
            // The field gives the keys back, as Escape in it does.
            if let editor = self.window?.firstResponder as? NSText, editor.isDescendant(of: host) { self.window?.makeFirstResponder(nil) }
            return event
        }
        // The project page's «Edit» and «Add a goal»: its CLAUDE.md beside it.
        model.revealFile = { [weak model] path in model?.files.openFile(path) }
        // The Inbox is a page of its own: the files and the last column, which
        // belong to a session, step aside while it is shown, and come back as
        // the person left them (D191).
        model.$centre.removeDuplicates().receive(on: RunLoop.main)
            .sink { [weak self] centre in self?.followCentre(centre) }
            .store(in: &cancellables)
        rememberSelection()
    }

    private var returnKey: Any?
    private var escapeKey: Any?
    private var outsideClick: Any?
    /// The files' and the last column's state before the Inbox took the window,
    /// put back exactly when it leaves.
    private var beforeInbox: (files: Bool, last: Bool)?

    private func followCentre(_ centre: HubModel.Centre) {
        guard let items = split?.splitViewItems, items.count > 3 else { return }
        if centre == .inbox || centre == .today {
            guard beforeInbox == nil else { return }
            beforeInbox = (items[2].isCollapsed, items[3].isCollapsed)
            items[2].isCollapsed = true
            items[3].isCollapsed = true
        } else if let before = beforeInbox {
            beforeInbox = nil
            items[2].isCollapsed = before.files
            items[3].isCollapsed = before.last
        } else {
            return
        }
        refreshToolbar()
    }

    /// Open, on screen or minimised to the Dock: either way it is there to come back to.
    var isOpen: Bool { window.map { $0.isVisible || $0.isMiniaturized } ?? false }
    var isKey: Bool { window?.isKeyWindow ?? false }

    /// The centre's session marked read when the Hub is the window in front of
    /// the person and the session waits to be read.
    private func readCentre() {
        guard let window, window.isKeyWindow, NSApp.isActive, window.occlusionState.contains(.visible),
              let id = model.centreSessionId, model.deps.store.state.sessions[id]?.status == .ready else { return }
        model.deps.store.markSeen(sessionId: id)
    }

    /// Opens the Hub, on `session` when one is named.
    ///
    /// `quietly`: at a launch, or when macOS itself brings LampBoard in front —
    /// the Hub is there, and whether it has the keyboard is macOS's to say (D194).
    func show(session: String? = nil, quietly: Bool = false) {
        let window = self.window ?? makeWindow()
        // Opened with nothing named and nothing chosen yet: what it was left on, else the first row.
        if let session { model.choose(session) } else { restoreSelection() }
        model.resume()
        HubChatTheme.apply()
        refreshToolbar()
        // Visible first: told before, the Hub would read as closed and empty itself.
        bringForward(window, quietly: quietly)
        onVisibilityChange()
        shown(quietly: quietly)
    }

    /// In front of every other application's windows. A click in the panel, which
    /// never activates LampBoard, is not always enough for macOS 14's cooperative
    /// activation to bring the app forward: the window is ordered front whatever
    /// the answer, and taken out of the Dock when it was minimised (13 October
    /// 2026: «the Hub gets lost among the Mac's windows»).
    private func bringForward(_ window: NSWindow, quietly: Bool) {
        // Whichever way it opens, and whenever it takes the keys (`becameKey`).
        if !window.isVisible { shell.fieldsWait = true }
        if window.isMiniaturized { window.deminiaturize(nil) }
        // Hidden into the lights, the app is hidden with it.
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        guard !quietly else {
            if Presence.isFront { window.makeKeyAndOrderFront(nil) } else { window.orderFront(nil) }
            return
        }
        Presence.activate()
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
    }

    /// Opens the Hub on a session LampBoard just started.
    func show(_ started: SessionLauncher.Pending) {
        guard started.reveal else { return model.show(started) }
        show()
        model.show(started)
    }

    /// Closed by what is not the person's hand on the window: nothing is said.
    func close() { window?.close() }

    /// The panel changed (an order, a name, a mute): the sidebar redraws as it does.
    func refreshSidebar() {
        guard let host = sidebarHost else { return }
        host.rootView = HubSidebarView(model: model, panel: sidebarContent { [weak self] id in self?.model.choose(id) })
    }

    /// What the Hub shows, for the tests (fake home only).
    func report() -> Data? {
        let session = model.session
        var centre = "none", target: Any = NSNull(), left = false
        switch model.centre {
        case .none: break
        case .lampMaster(let shown): centre = "lampMaster"; target = shown?.key ?? NSNull()
        case .terminal(let shown): centre = "terminal"; target = shown.key; left = model.hasLeft(shown)
        case .inWindow(let shown): centre = "inWindow"; target = shown.key
        case .reading: centre = "reading"
        case .inbox: centre = "inbox"
        case .today: centre = "today"
        }
        var body: [String: Any] = [
            "open": isOpen,
            "selected": model.selected ?? NSNull(),
            "sessionsShown": !(split?.splitViewItems.first?.isCollapsed ?? true),
            "lampMasterRow": model.deps.lampMaster?.snapshot.enabled ?? false,
            "centre": centre,
            "target": target,
            "terminalLeft": left,
            "readerMessages": model.reader?.messages.count ?? 0,
            "status": session?.status.rawValue ?? NSNull(),
            "windowNumber": window?.windowNumber ?? 0,
            "guide": model.guideShown,
            "fromItem": model.fromItem?.id ?? NSNull(),
            "choosing": choosing.map { ["several": $0.allowsMultipleSelection, "folders": $0.canChooseDirectories] } ?? NSNull(),
            "inboxRows": model.deps.inbox?.inbox.map { InboxList.rows($0).count } ?? -1,
            "inboxPage": model.deps.inbox?.report ?? [:],
            "inboxHeadline": model.deps.inbox?.inbox?.headline ?? NSNull(),
            "todayHeadline": model.deps.today?.today.headline ?? NSNull(),
            "todayToRead": model.deps.today?.today.toRead.count ?? -1,
            "todayColumn": model.deps.today?.today.columnLine ?? NSNull(),
            "todayLeftOff": model.deps.today?.today.leftOff.map(\.name) ?? [],
            "heading": model.heading?.name ?? NSNull(),
            "twoWriters": model.twoWriters ?? NSNull(),
            "pending": Array(model.pending.keys).sorted(),
            "failure": model.failure ?? NSNull(),
            "lampMasterSession": model.conductor?.sessionId ?? NSNull(),
            "targets": Dictionary(uniqueKeysWithValues: model.deps.store.sessions.map { ($0.id, model.deps.target($0.id)?.key ?? "-") }),
            "projects": ProjectList.entries(attached: model.deps.projects.attached, state: model.deps.store.state)
                .map { ($0.attached ? "+" : "") + $0.name + ($0.host.map { "@" + $0 } ?? "") },
            "filesShown": !(split.map { $0.splitViewItems.count > 2 ? $0.splitViewItems[2].isCollapsed : true } ?? true),
            "lastShown": !(split.map { $0.splitViewItems.count > 3 ? $0.splitViewItems[3].isCollapsed : true } ?? true),
            "lastColumn": model.files.lastColumn.rawValue,
            "projectRoot": model.files.source?.root ?? NSNull(),
            "treeEntries": model.files.entries(in: nil).map { $0.isFolder ? $0.name + "/" : $0.name },
            "git": model.files.git,
            "marks": model.files.marks.mapValues(\.rawValue),
            "openFile": model.files.active ?? NSNull(),
            "openFileText": model.files.activeFile?.text.map { String($0.prefix(2000)) } ?? NSNull(),
            "openFilePreview": model.files.active.map { model.files.previews.contains($0) } ?? false,
            "searchHits": model.files.hits.map { "\($0.path):\($0.line)" },
            "viewer": HubCodeTextView.shown?.drawn ?? NSNull(),
            "mainLongestMs": Int(MainThreadWatch.shared.snapshot.longestMs),
            "mainStalls": MainThreadWatch.shared.snapshot.stalls,
            "shellRunning": model.files.source.map { model.shells.isRunning(root: $0.root, host: $0.host) } ?? false,
            "teams": teamReport(),
            "recurring": model.deps.recurring?.report ?? [:],
            "skills": model.deps.skills?.report ?? [:],
            "interview": model.deps.interview?.report ?? [:],
            "projectRows": HubProjectsSection.report(model: model),
            "looseTeams": (HubColumnData.list(model: model)?.loose ?? []).map(HubLooseTeamRow.text),
            "menus": ["plus": MenuEntriesView.report(HubPlusMenu.entries), "foot": MenuEntriesView.report(HubColumnFoot.entries(model.deps.footState())),
                      "header": model.session.flatMap { model.conversationMenu($0) }.map { MenuEntriesView.report($0.entries) } ?? []],
            "answer": model.deps.bar?.answer ?? NSNull(),
            "askEntries": model.ask.entries.map { model.ask.words($0).title },
            "tooltips": sidebarHost.map { Tooltip.words(under: $0.view) } ?? [],
            "menuOn": HubTestDrop.menu,
            "columnClick": HubHeading.lastClick ?? NSNull(),
            "alerts": Alerts.said,
            "boxes": sidebarHost.map { Tooltip.boxes(under: $0.view) } ?? [],
            "panel": model.deps.panel()?.report() ?? [:],
            "pageTooltips": window?.contentView.map { Tooltip.words(under: $0) } ?? [],
            "lampMasterBand": model.deps.lampMaster.map { $0.snapshot.enabled && ($0.snapshot.lastRound?.failure != nil || !$0.snapshot.open.isEmpty) } ?? false,
            "sidebarWidth": split?.splitViewItems.first.map { $0.viewController.view.frame.width } ?? 0,
        ]
        if let app = appReport?() { body["app"] = app }
        return try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    /// The teams' part of the report: the page at the centre, the column's
    /// team in the lines it draws, the last diff and what the last write said.
    private func teamReport() -> [String: Any] {
        guard let teams = model.deps.teams else { return [:] }
        var out: [String: Any] = ["result": teams.result ?? NSNull(), "busy": teams.busy,
                                  "lastAnswer": teams.lastAnswer.map { "\($0.item) \($0.option ?? "")" } ?? NSNull(),
                                  "addedPaused": teams.addedPaused.map(\.root).sorted(),
                                  "lastAction": teams.lastAction.map { "\($0.verb.rawValue) \($0.project)" + ($0.role.map { "/" + $0 } ?? "") } ?? NSNull()]
        switch teams.page {
        case .newProject?: out["page"] = "newProject"
        case .attach?: out["page"] = "attach"
        case .addTeam(let ref)?: out["page"] = "addTeam:" + ref.root
        case .changeTeam(let ref)?: out["page"] = "changeTeam:" + ref.root
        case .teamHow(let ref)?:
            out["page"] = "teamHow:" + ref.root
            out["how"] = TeamStanding.how(teams.place(ref))
            if let live = teams.team(ref)?.live {
                let m = ProjectPage.measured(live)
                out["measured"] = m.lead + m.figures + (m.close.isEmpty ? "" : " " + m.close) + m.rest
            }
        case .roleRun(let ref, let role)?: out["page"] = "roleRun:" + ref.root + "#" + role
        case .role(let ref, let id)?: out["page"] = "role:" + ref.root + "#" + id
        case .usage?: out["page"] = "usage"
        case .made?: out["page"] = "made"
        case .project(let ref)?:
            out["page"] = "project:" + ref.root
            out["project"] = HubProjectPage.report(teams: teams, store: model.deps.store, inbox: model.deps.inbox, ref: ref)
        case .recurring?: out["page"] = "recurring"
        case .routine(let ref)?: out["page"] = "routine:" + ref.id
        case .newRoutine?: out["page"] = "newRoutine"
        case .craft(let page)?: out["page"] = page.word
        case .interview(_, let task)?: out["page"] = "interview:" + task
        case nil: out["page"] = NSNull()
        }
        out["crew"] = HubCrewTestMachine.report(teams)
        if let change = teams.lastChange {
            out["diff"] = change.lines
            out["heir"] = change.heir
            out["gone"] = change.gone
        }
        if let found = teams.lastFound { out["found"] = found }
        if let source = model.files.source {
            let ref = HubProjectRef(root: source.root, host: source.host)
            if let found = teams.team(ref) {
                let host = found.host, live = found.live
                out["column"] = [
                    "from": host ?? "this Mac", "project": live.project, "header": HubTeamText.header(live, place: teams.place(ref)),
                    "roles": HubTeamText.lines(live, place: teams.place(ref)), "proposals": live.proposals.map(\.role),
                    "brake": live.brake, "absences": live.absences, "problems": live.problems,
                ] as [String: Any]
            } else {
                out["column"] = ["project": ref.name, "header": HubTeamText.header(nil, place: teams.place(ref)), "roles": [String]()] as [String: Any]
            }
        }
        return out
    }

    /// The fake home's own name, for what a test instance keeps.
    private static var testHome: String { AppConfig.homeDirectory.lastPathComponent }

    // MARK: - Building

    /// A column's SwiftUI, with no size constraints of its own: the split item
    /// holds the widths, and a hosting view that measured its whole tree for
    /// Auto Layout on every change was most of what a live reply cost (P1).
    private static func column<Content: View>(_ view: Content) -> NSHostingController<Content> {
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        return host
    }

    private func makeWindow() -> NSWindow {
        let sidebar = NSHostingController(rootView: HubSidebarView(model: model, panel: sidebarContent { [weak self] id in
            self?.model.choose(id)
        }))
        sidebar.sizingOptions = []
        sidebarHost = sidebar
        // Dark whatever the Mac is, like the panel (StatusPalette.appearance).
        sidebar.view.appearance = StatusPalette.appearance
        let conversation = Self.column(HubConversationView(model: model, store: model.deps.store))

        let split = NSSplitViewController()
        // The mock's hairline between the columns (`--line`), one point wide.
        let splitView = HubSplitView()
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        split.splitView = splitView
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 269
        sidebarItem.maximumThickness = 520
        sidebarItem.canCollapse = true
        sidebarItem.isCollapsed = Preferences.sharedDefaults.bool(forKey: Self.sidebarCollapsedKey)
        let chatItem = NSSplitViewItem(viewController: conversation)
        chatItem.minimumThickness = 440
        chatItem.holdingPriority = .defaultLow
        let filesItem = NSSplitViewItem(viewController: Self.column(HubFilesView(files: model.files)))
        filesItem.minimumThickness = 200
        filesItem.canCollapse = true
        filesItem.isCollapsed = !Preferences.sharedDefaults.bool(forKey: Self.filesShownKey)
        let inbox = model.deps.inbox
        let lastItem = NSSplitViewItem(viewController: Self.column(HubLastColumnView(
            files: model.files, shells: model.shells, teams: model.deps.teams,
            needsYou: { project in inbox?.inbox?.rows.filter { $0.view == .todo && $0.project == project }.count ?? 0 },
            addRole: { [weak self] ref in self?.model.addRole(ref) })))
        lastItem.minimumThickness = 260
        lastItem.canCollapse = true
        lastItem.isCollapsed = !restoredLastColumn()
        split.addSplitViewItem(sidebarItem)
        split.addSplitViewItem(chatItem)
        split.addSplitViewItem(filesItem)
        split.addSplitViewItem(lastItem)
        // A session at the centre that finishes while the Hub is in front of the
        // person is read: its answer arrived under their eyes (14 October 2026: the
        // lights stayed green on conversations read in the Hub).
        model.deps.store.$state.receive(on: RunLoop.main).sink { [weak self] _ in self?.readCentre() }.store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
            .sink { [weak self] note in
                guard let self, (note.object as? NSWindow) === self.window else { return }
                self.readCentre()
            }.store(in: &cancellables)
        // Opening a file shows the last column, as the Claude app does.
        model.files.$active.dropFirst().sink { [weak self] active in
            guard active != nil else { return }
            self?.setLast(.file, shown: true)
        }.store(in: &cancellables)
        // A fake home keeps its widths apart from the person's (Preferences.sharedDefaults' rule).
        // Each fake home its own: a test or a screenshot that left the last
        // column open must not hand its widths to the next instance.
        split.splitView.autosaveName = AppConfig.isUsingHomeOverride ? "LampBoardHub2.columns.test." + Self.testHome : "LampBoardHub2.columns"
        split.splitView.identifier = NSUserInterfaceItemIdentifier("hub.split")
        self.split = split

        let window = NSWindow(contentViewController: split)
        window.title = "LampBoard Hub"
        // The proposal's window: one dark surface, a slim bar of icons, no title.
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = HubPalette.appearance
        window.backgroundColor = HubPalette.nsWindow
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.setContentSize(NSSize(width: 1480, height: 880))
        window.minSize = NSSize(width: 640, height: 420)
        window.setFrameAutosaveName(AppConfig.isUsingHomeOverride ? "LampBoardHub2.test." + Self.testHome : "LampBoardHub2")
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier(Self.windowId)
        window.delegate = self
        dress(window)
        let toolbar = NSToolbar(identifier: "LampBoardHub")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unifiedCompact
        self.window = window
        return window
    }

    // MARK: - Toolbar

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.sidebarItem, Self.newSessionItem, Self.newProjectItem, .sidebarTrackingSeparator, .flexibleSpace, Self.filesItem, Self.previewItem, Self.terminalItem, Self.teamItem, HubWindowShell.lightsItem]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.sidebarItem, Self.newSessionItem, Self.newProjectItem, .sidebarTrackingSeparator, .flexibleSpace, Self.filesItem, Self.previewItem, Self.terminalItem, Self.teamItem, HubWindowShell.lightsItem]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if id == HubWindowShell.lightsItem { return lightsToolbarItem() }
        if id == Self.newSessionItem {
            // A click, not a switch: it opens the form and stays unlit.
            let button = NSButton(image: NSImage(systemSymbolName: "plus.bubble", accessibilityDescription: "New session") ?? NSImage(),
                                  target: self, action: #selector(newSession))
            button.bezelStyle = .texturedRounded
            button.toolTip = "New session… (⌘N): a machine, a folder, the agent, the account, skipping permissions"
            button.keyEquivalent = "n"
            button.keyEquivalentModifierMask = .command
            button.setAccessibilityIdentifier(id.rawValue)
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "New session"
            item.view = button
            return item
        }
        if id == Self.newProjectItem {
            let button = NSButton(image: NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: "New project") ?? NSImage(),
                                  target: self, action: #selector(newProject))
            button.bezelStyle = .texturedRounded
            button.toolTip = "New project… (⇧⌘N): a folder, its CLAUDE.md and a team"
            button.keyEquivalent = "N"
            button.keyEquivalentModifierMask = [.command, .shift]
            button.setAccessibilityIdentifier(id.rawValue)
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "New project"
            item.view = button
            return item
        }
        let spec: (String, String, String, Selector)
        switch id {
        case Self.sidebarItem: spec = ("Column", "Show or hide the column", "sidebar.left", #selector(toggleSessions))
        case Self.filesItem: spec = ("Files", "Show or hide the project's files", "folder", #selector(toggleFiles))
        case Self.previewItem: spec = ("Preview", "Show or hide the open file", "doc.text", #selector(togglePreview))
        case Self.terminalItem: spec = ("Shell", "Show or hide a shell in the project's folder", "apple.terminal", #selector(toggleTerminal))
        case Self.teamItem: spec = ("Team", "Show or hide the project's team", "person.3", #selector(toggleTeam))
        default: return nil
        }
        // A button that stays lit while its column is shown (the proposal's `.ico`).
        let button = NSButton(image: NSImage(systemSymbolName: spec.2, accessibilityDescription: spec.0) ?? NSImage(),
                              target: self, action: spec.3)
        button.setButtonType(.pushOnPushOff)
        button.bezelStyle = .texturedRounded
        button.isBordered = true
        button.toolTip = spec.1
        button.setAccessibilityIdentifier(id.rawValue)
        toolButtons[id] = button
        toolSymbols[id] = spec.2
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = spec.0
        item.view = button
        DispatchQueue.main.async { [weak self] in self?.refreshToolbar() }
        return item
    }

    @objc func toggleFiles() {
        guard let items = split?.splitViewItems, items.count > 2 else { return }
        items[2].animator().isCollapsed.toggle()
        Preferences.sharedDefaults.set(!items[2].isCollapsed, forKey: Self.filesShownKey)
        refreshToolbar()
    }

    @objc func togglePreview() { toggleLast(.file) }
    @objc func toggleTerminal() { toggleLast(.terminal) }
    @objc func toggleTeam() { toggleLast(.team) }
    @objc func newProject() { model.deps.teams?.page = .newProject }

    /// The form, with the open session's machine and folder when there is one.
    @objc func newSession() {
        model.newSessionHere()
    }

    /// The last column shows a file or the shell: its icon shows it, the same
    /// icon again hides it, the other icon switches it.
    private func toggleLast(_ what: HubFilesModel.LastColumn) {
        guard let items = split?.splitViewItems, items.count > 3 else { return }
        let showing = !items[3].isCollapsed && model.files.lastColumn == what
        setLast(what, shown: !showing)
    }

    func setLast(_ what: HubFilesModel.LastColumn, shown: Bool) {
        guard let items = split?.splitViewItems, items.count > 3 else { return }
        model.files.lastColumn = what
        rememberLastColumn(what, shown: shown)
        if items[3].isCollapsed == shown { items[3].animator().isCollapsed = !shown }
        refreshToolbar()
    }

    /// `POST /hub/files` (fake home only): `{"files", "last", "open", "query", "preview",
    /// "popOut", "bringBack", "close", "guide", "hideLast", "resetWatch",
    /// "addProject": {path, host}, "start": {folder, host}, "resume": {id, folder, host}}`.
    func applyTest(_ body: Data) -> Bool {
        guard let wish = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return false }
        if let app = wish["app"] as? [String: Any] { return appTest?(app) ?? false }
        setColumns(files: wish["files"] as? Bool, last: (wish["last"] as? String).flatMap(HubFilesModel.LastColumn.init(rawValue:)))
        if let folder = wish["expand"] as? String { model.files.toggle(folder) }
        if let path = wish["open"] as? String { model.files.openFile(path) }
        if let query = wish["query"] as? String { model.files.query = query }
        if wish["resetWatch"] as? Bool == true { MainThreadWatch.shared.reset() }
        if wish["close"] as? Bool == true { close() }
        if wish["guide"] as? Bool == false { model.dismissGuide() }
        if wish["hideLast"] as? Bool == true { setLast(model.files.lastColumn, shown: false) }
        if wish["popOut"] as? Bool == true { model.popOut() }
        // A click of real events on what carries a tooltip or a drawn mark with these first words.
        if let o = wish["click"] as? [String: Any], let words = o["on"] as? String, let window,
           let view = Tooltip.anchor(under: window.contentView, startingWith: words) {
            HubTestDrop.click(view, in: window, keys: o["keys"] as? [String] ?? [], clicks: o["clicks"] as? Int ?? 1)
        }
        // «End session…» on a conversation's line, and the answer to its question.
        if let o = wish["endLine"] as? [String: Any], let id = o["id"] as? String, let row = model.row(of: id),
           let member = row.members.first(where: { $0.id == id }) {
            Alerts.testAnswer = o["answer"] as? Bool ?? false
            model.rowActions?()?.terminateSession(member)
            Alerts.testAnswer = nil
        }
        // The panel, by what it draws.
        if let o = wish["panelClick"] as? [String: Any], let on = o["on"] as? String {
            model.deps.panel()?.testClick(on, keys: o["keys"] as? [String] ?? [], clicks: o["clicks"] as? Int ?? 1)
        }
        if let o = wish["panelDrag"] as? [String: Any], let on = o["on"] as? String, let onto = o["onto"] as? String { model.deps.panel()?.testDrag(on, onto: onto) }
        if let o = wish["menuOn"] as? [String: String], let words = o["on"], let window {
            if o["where"] == "panel" {
                model.deps.panel()?.testMenu(words)
            } else if let view = Tooltip.anchor(under: sidebarHost?.view, startingWith: words) {
                HubTestDrop.readMenu(of: view, in: window)
            }
        }
        if wish["panelSummon"] as? Bool == true { model.deps.panel()?.summon() }
        // A project dragged onto another, by what each heading's card says first.
        if let o = wish["dragProject"] as? [String: Any], let name = o["project"] as? String, let onto = o["onto"] as? String, let host = sidebarHost?.view,
           let row = model.deps.everything().first(where: { $0.workspace.name == name }), let view = Tooltip.anchor(under: host, startingWith: onto) {
            // A hand takes its time: what is dragged measures the column as it starts.
            HubDragBoard.shared.dragged = .project(row.id)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                Diagnostics.log("test drag: \(name) \(HubTestDrop.move(project: row.id, onto: view, in: host))")
            }
        }
        if let words = wish["columnScroll"] as? String, let view = Tooltip.anchor(under: sidebarHost?.view, startingWith: words) {
            view.scrollToVisible(view.bounds)
        }
        if wish["return"] as? Bool == true, let window { HubTestDrop.key(36, "\r", in: window) }
        // A real click on the field «Search or ask…» itself (item 63: it keeps its list).
        if wish["clickAsk"] as? Bool == true, let window, let host = sidebarHost?.view {
            func field(_ view: NSView) -> NSTextField? { view as? NSTextField ?? view.subviews.lazy.compactMap(field).first }
            guard let field = field(host) else { return false }
            HubTestDrop.click(field, in: window, keys: [], clicks: 1)
        }
        if wish["show"] as? Bool == true { show() }
        if wish["projectsFold"] != nil { Preferences.sharedDefaults.set(wish["projectsFold"] as? Bool == false, forKey: "hub.columnShown") }
        // The field, as hands use it: opened, words typed, a line of its list chosen.
        if let o = wish["ask"] as? [String: Any] {
            model.ask.bar.focus()
            if let text = o["text"] as? String { model.ask.bar.text = text }
            if let id = o["choose"] as? String, let entry = model.ask.entries.first(where: { $0.id == id }) { model.ask.choose(entry) }
            if o["submit"] as? Bool == true { model.ask.submit() }
        }
        if wish["startLampMaster"] as? Bool == true { model.startLampMaster() }
        if wish["restartLampMaster"] as? Bool == true { model.restartLampMaster(confirmed: true) }
        // A drop on the centre's terminal: `{"drop": {"files": [...]}}` or `{"drop": {"text": "..."}}`.
        if let drop = wish["drop"] as? [String: Any] {
            guard case .terminal(let target) = model.centre, let terminal = model.terminal(for: target) else { return false }
            return HubTestDrop.drop(on: terminal, files: drop["files"] as? [String] ?? [], text: drop["text"] as? String)
        }
        // Projects (hub-terminale R3–R5), as the projects' menu calls them.
        if let add = wish["addProject"] as? [String: String], let path = add["path"] { model.deps.projects.add(path: path, host: add["host"]) }
        if let start = wish["start"] as? [String: String], let folder = start["folder"] {
            model.startSession(folder: folder, host: start["host"], keepsRunning: start["keepsRunning"] != "false",
                               permissions: start["permissions"].map { NewSession.Permissions.named($0) },
                               account: start["account"].flatMap { NewSession.Account(name: $0) },
                               agent: start["agent"].flatMap { id in SessionAgent.known.first { $0.id == id && !$0.isClaudeCode } })
        }
        // «End session…», confirmed as a person's click would (D168).
        if let id = wish["end"] as? String { model.deps.endConfirmed(id) }
        if let resume = wish["resume"] as? [String: String], let id = resume["id"], let folder = resume["folder"] {
            model.resumeSession(id, folder: folder, host: resume["host"], keepsRunning: resume["keepsRunning"] != "false",
                                permissions: resume["permissions"].map { NewSession.Permissions.named($0) },
                                account: resume["account"].flatMap { NewSession.Account(name: $0) })
        }
        // «Fork this conversation» (D186), as the row's menu calls it.
        if let fork = wish["fork"] as? [String: String], let from = fork["from"], let folder = fork["folder"] {
            model.forkSession(from, folder: folder, host: fork["host"], name: fork["name"],
                              permissions: fork["permissions"].map { NewSession.Permissions.named($0) },
                              account: fork["account"].flatMap { NewSession.Account(name: $0) })
        }
        // The toolbar's «New session…» (D188): `{"newSession": {"host": …, "folder": …}}`.
        if let form = wish["newSession"] as? [String: String] {
            model.openNewSession?(form["host"], form["folder"])
        }
        // A project's «Resume a past conversation…», by its folder on this Mac.
        if let path = wish["resumeSheet"] as? String { model.resumeAsked = path }
        // The terminal at the centre given the keys, and a key pressed in the window.
        if wish["terminalKeys"] as? Bool == true {
            guard case .terminal(let target) = model.centre, let terminal = model.terminal(for: target), let window, terminal.window === window,
                  window.makeFirstResponder(terminal) else { return false }
        }
        if let o = wish["key"] as? [String: Any], let code = o["code"] as? Int, let characters = o["characters"] as? String, let window {
            HubTestDrop.key(UInt16(code), characters, keys: o["command"] as? Bool == true ? .command : [], in: window)
        }
        // Files let go on the Inbox's field, as AppKit hands them to it.
        if let paths = wish["inboxDrop"] as? [String] {
            func field(_ view: NSView) -> HubInboxEditor.Field? { view as? HubInboxEditor.Field ?? view.subviews.lazy.compactMap(field).first }
            guard let field = window?.contentView.flatMap(field) else { return false }
            return HubTestDrop.drop(on: field, files: paths, text: nil)
        }
        // Files let go at a point of the screen as accessibility counts it.
        if let o = wish["dropAt"] as? [String: Any], let paths = o["files"] as? [String], let root = window?.contentView {
            guard let at = HubTestDrop.point(o) else { return false }
            return HubTestDrop.drop(files: paths, at: at, in: root)
        }
        if wish["cancelChoosing"] as? Bool == true { choosing?.cancel(nil) }
        if wish["backToInbox"] as? Bool == true { model.backToInbox() }
        if wish["made"] as? Bool == true { model.openMade() }
        // The Inbox's page, as a click on its rows and buttons.
        if let press = wish["inbox"] as? [String: Any], model.deps.inbox?.applyTest(press) != true { return false }
        if let press = wish["recurring"] as? [String: Any], model.deps.recurring?.applyTest(press, open: { [model] in model.openRecurring($0) }) != true { return false }
        if let press = wish["interview"] as? [String: Any], model.deps.interview?.applyTest(press, open: { [model] in model.openRecurring($0) }) != true { return false }
        if let press = wish["skills"] as? [String: Any], model.deps.skills?.applyTest(press, open: { [model] in model.openRecurring($0) }) != true { return false }
        applyTeamWish(wish)
        if wish["bringBack"] as? Bool == true { model.bringBack() }
        if let preview = wish["preview"] as? Bool, let active = model.files.active {
            if preview { model.files.previews.insert(active) } else { model.files.previews.remove(active) }
        }
        return true
    }

    /// The teams' wishes (fake home only), as the pages and the column call them:
    /// `teamPage` ("newProject", "attach", {"add"|"change": root, "host"}),
    /// `teamColumn` {root, host}, `createProject` {name, parent, template, mode,
    /// director, account, budget, git}, `applyTeam` {root, host, template, mode,
    /// director, off, add}, `attachLook` {path}, `answerProposal` {root, item, add}.
    private func applyTeamWish(_ wish: [String: Any]) {
        guard let teams = model.deps.teams else { return }
        func ref(_ o: [String: Any]) -> HubProjectRef? { (o["root"] as? String).map { HubProjectRef(root: $0, host: o["host"] as? String) } }
        if let page = wish["teamPage"] as? String { teams.page = page == "attach" ? .attach : page == "none" ? nil : .newProject }
        if let o = wish["startPage"] as? [String: Any] { HubStartTest.shared.apply(o) }
        if let page = wish["teamPage"] as? [String: Any] {
            teams.preset = (page["attach"] as? String, page["off"] as? [String] ?? [], page["add"] as? [String] ?? [],
                            page["review"] as? Bool ?? false)
            if page["attach"] != nil { teams.page = .attach }
            if let root = page["add"] as? String { teams.page = .addTeam(HubProjectRef(root: root, host: page["host"] as? String)) }
            if let root = page["change"] as? String { teams.page = .changeTeam(HubProjectRef(root: root, host: page["host"] as? String)) }
        }
        if let column = wish["teamColumn"] as? [String: Any], let r = ref(column) { model.revealTeam?(r) }
        // The project page, as a click on the project in the column opens it;
        // a project opened onto its conversations, as its chevron does.
        if let o = wish["projectPage"] as? [String: Any], let r = ref(o) { model.openProject(r) }
        if let o = wish["openProject"] as? [String: Any], let r = ref(o) { model.deps.expandProject(r.host.map { $0 + ":" + r.root } ?? r.root) }
        if let o = wish["teamHow"] as? [String: Any], let r = ref(o) { model.openTeamHow(r) }
        HubCrewTestMachine.apply(wish, teams: teams, ref: ref, window: window)
        if let o = wish["roleRun"] as? [String: Any], let r = ref(o), let role = o["role"] as? String { teams.page = .roleRun(r, role) }
        if let o = wish["addRole"] as? [String: Any], let r = ref(o) {
            Task { await teams.addRole(r, name: o["name"] as? String ?? "") }
        }
        if let section = wish["projectScroll"] as? String { model.projectScroll = section }
        if let o = wish["teamAct"] as? [String: Any], let r = ref(o), let verb = (o["verb"] as? String).flatMap(TeamAction.Verb.init(rawValue:)) {
            teams.act(TeamAction(verb: verb, project: r.name, role: o["role"] as? String), ref: r)
        }
        // A team added paused, and the «Resume all» its page then shows.
        if let o = wish["addedPaused"] as? [String: Any], let r = ref(o) { teams.addedPaused.insert(r) }
        if let o = wish["resumeAll"] as? [String: Any], let r = ref(o) { teams.resumeAll(r) }
        if let width = wish["sidebarWidth"] as? Double { split?.splitView.setPosition(width, ofDividerAt: 0) }
        if let o = wish["createProject"] as? [String: Any] {
            var p = NewProject(name: o["name"] as? String ?? "", parent: o["parent"] as? String ?? "", host: o["host"] as? String,
                               purpose: o["purpose"] as? String ?? "", goal: o["goal"] as? String ?? "", git: o["git"] as? Bool ?? false,
                               team: Self.draft(o, name: o["name"] as? String ?? ""))
            p.remote = o["remote"] as? String ?? ""
            Task { [weak self] in
                if await teams.create(p) { self?.model.revealTeam?(HubProjectRef(root: p.folder, host: p.host)) }
            }
        }
        if let o = wish["applyTeam"] as? [String: Any], let r = ref(o) {
            Task { [weak self] in
                let current = await teams.package(r)
                guard var draft = o["template"] != nil ? Self.draft(o, name: r.name) : current.map({ TeamDraft($0.team, files: $0.files) }) else {
                    return
                }
                if o["template"] == nil { Self.adjust(&draft, o) }
                let slug = TeamDraft.slug(folder: r.name)
                var leaving: [String] = []
                if let old = current?.team {
                    let change = TeamChange(project: r.name, from: old, to: draft.package(slug: slug), items: teams.place(r) == .lampd)
                    teams.lastChange = change
                    leaving = change.diff.leaving
                }
                guard let files = teams.written(draft, r) else { return }
                if await teams.apply(r, files: files, removing: leaving, directorSession: o["directorSession"] as? String) {
                    self?.model.revealTeam?(r)
                }
            }
        }
        if let o = wish["attachLook"] as? [String: Any], let path = o["path"] as? String {
            Task {
                let out = await ProjectSource.run("/bin/sh", ["-c", AttachFindings.script(folder: path)]) ?? ""
                let n = await HubTeamPageSwitch<EmptyView>.conversations(path, nil)
                teams.lastFound = AttachFindings.parse(out, conversations: n).map { "\($0.mark.rawValue) \($0.text)" }
            }
        }
        if let o = wish["answerProposal"] as? [String: Any], let r = ref(o), let item = o["item"] as? String,
           let found = teams.team(r), let proposal = found.live.proposals.first(where: { $0.item == item }) {
            Task { await teams.answer(proposal, host: found.host, ref: r, add: o["add"] as? Bool ?? false) }
        }
    }

    /// A draft as a test asks for it: a template or blank, then its changes.
    private static func draft(_ o: [String: Any], name: String) -> TeamDraft? {
        guard let start = o["template"] as? String else { return nil }
        guard var draft = start == "blank" ? TeamDraft.blank(name: name) : TeamCatalog.template(start)?.draft() else { return nil }
        adjust(&draft, o)
        return draft
    }

    private static func adjust(_ draft: inout TeamDraft, _ o: [String: Any]) {
        if let mode = (o["mode"] as? String).flatMap(RegistroRouting.Mode.init(rawValue:)) { draft.mode = mode }
        if let director = o["director"] as? String { draft.director = director }
        for slug in o["off"] as? [String] ?? [] { if let i = draft.roles.firstIndex(where: { $0.slug == slug }) { draft.roles[i].on = false } }
        for name in o["add"] as? [String] ?? [] { draft.addRole(name: name) }
        if draft.mode == .org, draft.director == nil { draft.director = draft.on.first?.slug }
    }

    /// The tests' wish for the columns (fake home only): files, and a file or the shell.
    func setColumns(files: Bool?, last: HubFilesModel.LastColumn?) {
        if let files, let items = split?.splitViewItems, items.count > 2, items[2].isCollapsed == files { toggleFiles() }
        if let last { setLast(last, shown: true) }
    }

    @objc func toggleSessions() {
        guard let item = split?.splitViewItems.first else { return }
        item.animator().isCollapsed.toggle()
        Preferences.sharedDefaults.set(item.isCollapsed, forKey: Self.sidebarCollapsedKey)
        refreshToolbar()
    }

    /// Each icon lit while its column is shown, in the accent's colour.
    func refreshToolbar() {
        guard let items = split?.splitViewItems, items.count > 3 else { return }
        let last = !items[3].isCollapsed
        let on: [NSToolbarItem.Identifier: Bool] = [
            Self.sidebarItem: !items[0].isCollapsed,
            Self.filesItem: !items[2].isCollapsed,
            Self.previewItem: last && model.files.lastColumn == .file,
            Self.terminalItem: last && model.files.lastColumn == .terminal,
            Self.teamItem: last && model.files.lastColumn == .team,
        ]
        let accent = NSColor(srgbRed: 0x7F / 255, green: 0xB0 / 255, blue: 0xDE / 255, alpha: 1)
        for (id, button) in toolButtons {
            let lit = on[id] ?? false
            button.state = lit ? .on : .off
            guard let symbol = toolSymbols[id], let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) else { continue }
            button.image = lit
                ? image.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [accent]))
                : image
            button.setAccessibilityValue(lit ? "on" : "off")
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        HubChatTheme.apply()
        becameKey()
    }

    // MARK: - Window

    func windowWillClose(_ notification: Notification) {
        willClose()
        DispatchQueue.main.async { [weak self] in self?.onVisibilityChange() }
    }
}

/// The Hub's columns, divided by the mock's hairline colour instead of the system's black.
final class HubSplitView: NSSplitView {
    private static let hairline = NSColor(srgbRed: 0x2E / 255, green: 0x36 / 255, blue: 0x3D / 255, alpha: 1)
    override var dividerColor: NSColor { Self.hairline }
    override var dividerThickness: CGFloat { 1 }
    override func drawDivider(in rect: NSRect) {
        // A divider at the window's edge sits before a hidden column: the mock has no line there.
        (rect.maxX >= bounds.maxX - 0.5 ? HubPalette.nsCentre : Self.hairline).setFill()
        rect.fill()
    }
}
