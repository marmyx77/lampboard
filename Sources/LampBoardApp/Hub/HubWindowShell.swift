import AppKit
import Combine
import LampBoardCore

/// What the Hub's window remembers of itself between two moments (D194).
@MainActor
final class HubWindowShell {
    /// The toolbar's «Show lights only».
    static let lightsItem = NSToolbarItem.Identifier("hub.lightsOnly")
    /// Hidden into the lights by «Show lights only»: its terminals stay, as a
    /// minimised window's do.
    var isLightsOnly = false
    /// Full screen, to take again when the person next comes to the Hub: at a
    /// launch behind their work it would move them to another Space.
    var fullScreenIsDue = false
    /// Just opened, and not yet with the keys: a window gives its first field the
    /// keys as it takes them, and «Search or ask…» would open its list over the
    /// column, and take Return, before anyone asked.
    var fieldsWait = false
    /// Leaving full screen, or the Dock, on the way to the lights: where the Hub
    /// was is not where it ends up.
    var isLeaving = false
    /// Closed from full screen: macOS leaves it, and the person did not.
    var closedFullScreen = false
    /// The close's explanation is on screen.
    var isSaying = false
}

/// The Hub as the app's main window (D194): opened as it was left, minimised
/// into the lights, closed while everything else goes on.
extension HubWindowController {

    static let windowId = "hub.window"
    private var preferences: Preferences { Preferences() }

    func dress(_ window: NSWindow) {
        // macOS would restore it on its own too, empty, before anything here is ready.
        window.isRestorable = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        // Window › Open the Hub is its entry, on screen or not.
        window.isExcludedFromWindowsMenu = true
    }

    // MARK: - As it was left

    /// What the Hub is on, kept as it changes: a crash comes back as a quit does.
    func rememberSelection() {
        let page = model.deps.teams?.$page.eraseToAnyPublisher() ?? Just(nil).eraseToAnyPublisher()
        model.$selected.combineLatest(page).dropFirst().receive(on: RunLoop.main).sink { selected, page in
            if case .project(let ref)? = page {
                Preferences().hubSelection = .project(root: ref.root, host: ref.host)
            } else if page == nil, let selected {
                Preferences().hubSelection = .row(selected)
            }
        }.store(in: &cancellables)
    }

    /// Opened with nothing named: what is chosen now, else what it was left on,
    /// else the first row.
    func restoreSelection() {
        guard model.selected == nil, model.deps.teams?.page == nil else { return }
        switch preferences.hubSelection {
        case .project(let root, let host)?:
            model.openProject(HubProjectRef(root: root, host: host))
        case .row(let id)?:
            model.selected = id
            // One whose row never comes ended meanwhile: the first one, then.
            chooseFirst(insteadOf: id, tries: 1, every: 12)
        case nil:
            model.selected = model.deps.store.sessions.first?.id
            // At a launch the rows come seconds later.
            if model.selected == nil { chooseFirst(insteadOf: nil, tries: 12, every: 1) }
        }
    }

    /// The first row in the place of a choice that leads nowhere, unless the
    /// person chose something meanwhile.
    private func chooseFirst(insteadOf id: String?, tries: Int, every: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + every) { [weak self] in
            guard let self, self.model.selected == id, self.model.centre == .none, self.model.deps.teams?.page == nil else { return }
            if let first = self.model.deps.store.sessions.first?.id { self.model.selected = first }
            else if tries > 1 { self.chooseFirst(insteadOf: id, tries: tries - 1, every: every) }
        }
    }

    /// The last column as it was left: the team, or the shell. An open file is
    /// not remembered, and a column with none in it would be empty.
    func restoredLastColumn() -> Bool {
        guard preferences.hubLastShown, let last = preferences.hubLastColumn.flatMap(HubFilesModel.LastColumn.init(rawValue:)),
              last == .team || last == .terminal else { return false }
        model.files.lastColumn = last
        return true
    }

    func rememberLastColumn(_ what: HubFilesModel.LastColumn, shown: Bool) {
        preferences.hubLastShown = shown
        if shown { preferences.hubLastColumn = what.rawValue }
    }

    func shown(quietly: Bool) {
        shell.isLightsOnly = false
        shell.isLeaving = false
        shell.closedFullScreen = false
        preferences.hubPlace = window?.isMiniaturized == true ? .minimized : .open
        guard preferences.hubFullScreen, let window, !window.styleMask.contains(.fullScreen) else { return }
        guard !quietly || Presence.isFront else { return shell.fullScreenIsDue = true }
        DispatchQueue.main.async { window.toggleFullScreen(nil) }
    }

    /// Restored in the Dock, where it was minimised.
    func restoreMinimized() {
        show(quietly: true)
        window?.miniaturize(nil)
    }

    func becameKey() {
        if shell.fieldsWait {
            shell.fieldsWait = false
            // A hand on the window chose what it clicked.
            if let window, !(NSApp.currentEvent.map { $0.type == .leftMouseDown && $0.window === window } ?? false) {
                DispatchQueue.main.async { if window.firstResponder is NSText { window.makeFirstResponder(nil) } }
            }
        }
        guard shell.fullScreenIsDue, let window, !window.styleMask.contains(.fullScreen) else { return }
        shell.fullScreenIsDue = false
        DispatchQueue.main.async { window.toggleFullScreen(nil) }
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        preferences.hubFullScreen = true
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        guard !AppQuit.isQuitting else { return }
        if shell.closedFullScreen { shell.closedFullScreen = false; return }
        if shell.isLeaving { shell.isLeaving = false; putAway() } else { preferences.hubFullScreen = false }
    }

    func windowDidMiniaturize(_ notification: Notification) { preferences.hubPlace = .minimized }

    func windowDidDeminiaturize(_ notification: Notification) {
        if shell.isLeaving { shell.isLeaving = false; putAway() } else { preferences.hubPlace = .open }
    }

    // MARK: - Into the lights

    /// A click, not a switch: the Hub goes, and the button with it.
    func lightsToolbarItem() -> NSToolbarItem {
        let button = NSButton(image: NSImage(systemSymbolName: "arrow.down.right.and.arrow.up.left", accessibilityDescription: "Show lights only") ?? NSImage(),
                              target: self, action: #selector(showLightsOnly))
        button.bezelStyle = .texturedRounded
        button.toolTip = "Show lights only (⌃⌘L): the Hub goes into the lights, everything in it goes on"
        button.setAccessibilityIdentifier(HubWindowShell.lightsItem.rawValue)
        let item = NSToolbarItem(itemIdentifier: HubWindowShell.lightsItem)
        item.label = "Show lights only"
        item.view = button
        return item
    }

    /// «Show lights only»: the Hub hides into the lights, as a minimised window
    /// hides into the Dock. Nothing of it ends.
    @objc func showLightsOnly() {
        guard let window, isOpen else { return }
        shell.fullScreenIsDue = false
        if window.isMiniaturized {
            // Out of the Dock first, where it would stay as an icon.
            shell.isLeaving = true
            window.deminiaturize(nil)
        } else if window.styleMask.contains(.fullScreen) {
            // Out of its Space first: ordered out of it, the Space would stay, black.
            shell.isLeaving = true
            window.toggleFullScreen(nil)
        } else {
            putAway()
        }
    }

    private func putAway() {
        guard let window else { return }
        shell.isLightsOnly = true
        preferences.hubPlace = .closed
        window.orderOut(nil)
        model.files.pause()
        onVisibilityChange()
        // Nothing of LampBoard is left to look at but its lights: the keyboard
        // goes back to what the person had before it.
        guard Presence.current == .regular, !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel) })
        else { return }
        NSApp.hide(nil)
    }

    /// Nothing is left to go back to: what the Hub held can end.
    var isPutAwayForGood: Bool { !isOpen && !shell.isLightsOnly }

    // MARK: - Closed

    /// The first close says once what goes on.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard Presence.current == .regular, !preferences.hubCloseSaid else { return true }
        preferences.hubCloseSaid = true
        guard !AppConfig.isUsingHomeOverride || ProcessInfo.processInfo.environment["LAMPBOARD_SAY_CLOSE"] == "1" else { return true }
        let alert = NSAlert()
        alert.messageText = HubWindowWords.closeTitle
        alert.informativeText = HubWindowWords.closeMessage
        alert.addButton(withTitle: "OK")
        shell.isSaying = true
        alert.beginSheetModal(for: sender) { [weak self, weak sender] _ in
            self?.shell.isSaying = false
            sender?.close()
        }
        return false
    }

    func willClose() {
        guard !AppQuit.isQuitting else { return }
        preferences.hubPlace = .closed
        shell.isLightsOnly = false
        shell.closedFullScreen = window?.styleMask.contains(.fullScreen) ?? false
    }

    // MARK: - What the lights and the menu bar ask

    var asLightsSee: LightsRule.Hub {
        LightsRule.Hub(isVisible: window?.isVisible ?? false, isMinimized: window?.isMiniaturized ?? false,
                       appIsHidden: NSApp.isHidden, isOnThisSpace: window?.isOnActiveSpace ?? false)
    }

    func columnState(_ state: inout AppMenus.State) {
        state.hubIsOpen = isOpen
        guard let items = split?.splitViewItems, items.count > 3 else { return }
        state.column = !items[0].isCollapsed
        state.files = !items[2].isCollapsed
        let last = !items[3].isCollapsed
        state.openFile = last && model.files.lastColumn == .file
        state.shell = last && model.files.lastColumn == .terminal
        state.team = last && model.files.lastColumn == .team
        state.hasProject = projectChosen != nil
    }

    func revealColumn() {
        if split?.splitViewItems.first?.isCollapsed == true { toggleSessions() }
    }

    /// «Search or ask…»: the Hub's own ⌘K, pressed for the person, whoever draws the field.
    func searchOrAsk() {
        shell.fieldsWait = false
        show()
        revealColumn()
        DispatchQueue.main.async { [weak window] in
            guard let window, let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "k", charactersIgnoringModifiers: "k",
                isARepeat: false, keyCode: 40) else { return }
            _ = window.performKeyEquivalent(with: event)
        }
    }

    /// The project the Hub is on: its page's, or the chosen conversation's.
    var projectChosen: HubProjectRef? {
        if let ref = model.deps.teams?.page?.project { return ref }
        guard model.deps.teams?.page == nil, let session = model.session else { return nil }
        return HubProjectRef(root: session.workspace.path, host: session.workspace.host)
    }

    /// The conversation the Hub is on, when it is one LampBoard has a row for.
    var sessionChosen: SessionState? {
        model.deps.teams?.page == nil ? model.session : nil
    }
}

/// What the first close says.
enum HubWindowWords {
    static let closeTitle = "The Hub is closing. LampBoard goes on."
    static let closeMessage = "The lights stay, and every session with them. The Hub comes back from the panel’s «Open the Hub», "
        + "from the Dock, or with Window › Open the Hub (⌘1). LampBoard › Quit LampBoard (⌘Q) ends LampBoard."
}
