import AppKit
import LampBoardCore

/// LampBoard as a regular app (D194): what opens at a launch and at a second
/// one, the Dock's menu, quitting, and the menu bar's entries carried out.
extension AppDelegate {

    // MARK: - Launching

    /// `lampboard://inbox/…`: the Hub on that view of the Inbox (A-U08).
    func application(_ application: NSApplication, open urls: [URL]) {
        HubInboxLinks.take(urls)
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppMenu.install()
        // «Open at login» is LampBoard's way back after a restart; macOS opening
        // again what was open would be a second one, with nothing to say it was
        // not the person (D194).
        NSApp.disableRelaunchOnLogin()
    }

    /// Worked out once, at the end of the launch, when macOS has said whether
    /// the app is in front.
    func planLaunch(welcomes: Bool) -> LaunchPlan {
        let preferences = Preferences()
        let event = NSAppleEventManager.shared().currentAppleEvent
        let property = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
        let kind = LaunchKind.of(isLoginItem: property == OSType(keyAELaunchedAsLogInItem), updateAt: preferences.updateAt, now: Date(),
                                 startedByLaunchServices: getppid() == 1, isActive: NSApp.isActive)
        if preferences.updateAt != nil { preferences.updateAt = nil }
        let plan = LaunchPlan.of(presence: Presence.current, kind: kind, was: preferences.hubPlace, isFirst: welcomes)
        Diagnostics.log("launch: \(Presence.current.rawValue), \(kind.rawValue), hub was \(preferences.hubPlace.rawValue) → \(plan)")
        launch = (kind, plan)
        return plan
    }

    /// The Hub as the plan says, once everything it shows is there.
    func openAsPlanned(_ plan: LaunchPlan) {
        guard let hub else { return }
        switch plan.hub {
        case .open: hub.show(quietly: true)
        case .minimized: hub.restoreMinimized()
        case .no: break
        }
        panelController?.lights?.expectsHub = false
        panelController?.lights?.follow()
        if plan.hubAfterWelcome {
            WelcomeWindowController.shared.onClose = { [weak hub] in hub?.show() }
        }
    }

    /// Starting LampBoard while it runs: the Dock's icon, Finder, Spotlight,
    /// `open -a`. A regular app opens the Hub; whether it comes in front is the
    /// gesture's own (an `open -g` brings nothing). Out of the Dock it is what it
    /// was: the Hub or the live windows when one is open, else the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Diagnostics.log("reopen: visible \(flag), active \(NSApp.isActive)")
        if Presence.current == .regular, let hub {
            // On screen already: macOS brings LampBoard's windows forward in the
            // order they have, and a window the person left on top stays there.
            if hub.asLightsSee.isOnScreen { return true }
            hub.show(quietly: true)
            return false
        }
        if let hub, hub.isOpen {
            _ = live.bringAllForward()
            hub.show()
            return false
        }
        if live.bringAllForward() { return false }
        panelController?.summon()
        return true
    }

    // MARK: - The Dock's menu

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard Presence.current != .quiet, let panel = panelController else { return nil }
        let menu = NSMenu()
        dockTargets = []
        func add(_ title: String, _ run: @escaping () -> Void) {
            let target = MenuAction(run)
            dockTargets.append(target)
            let item = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: "")
            item.target = target
            menu.addItem(item)
        }
        for waiting in DockTile.waiting(panel.currentRendering.rows) {
            add(waiting.title) { [weak self] in self?.openConversation(waiting.sessionId) }
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        add("Inbox") { [weak self] in self?.perform(.inbox) }
        add("New session…") { [weak self] in self?.perform(.newSession) }
        add("Show lights only") { [weak self] in self?.perform(.lightsOnly) }
        if hub?.isOpen != true { menu.items.last?.isEnabled = false; menu.autoenablesItems = false }
        return menu
    }

    /// What closed and why: the Inbox's own page of it.
    func openHistory() {
        hub?.show(session: HubModel.inboxId)
        hub?.model.deps.inbox?.show(.done)
    }

    /// A conversation in the Hub, read as a click on its row reads it.
    func openConversation(_ id: String) {
        store.markSeen(sessionId: id)
        hub?.show(session: id)
    }

    // MARK: - Quitting

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let cause = AppQuit.cause()
        if let words = QuitQuestion.of(quitEndings(), cause: cause) {
            Diagnostics.log("quit: asks — \(words.title)")
            guard AppQuit.confirm(words) else { return .terminateCancel }
        }
        AppQuit.isQuitting = true
        return .terminateNow
    }

    /// What ends with LampBoard: the sessions its own terminals are (D168), and
    /// the shells of the last column with something running in them.
    func quitEndings() -> [QuitQuestion.Ending] {
        live.endings() + (hub?.model.shells.endings() ?? [])
    }

    // MARK: - The menu bar

    func wireMenu() {
        let menu = AppMenu.shared
        menu.state = { [weak self] in self?.menuState() ?? AppMenus.State() }
        menu.perform = { [weak self] command in self?.perform(command) }
        menu.fillSession = { [weak self] menu in self?.fillSession(menu) ?? [] }
        menu.fillProject = { [weak self] menu in self?.fillProject(menu) ?? [] }
        AppQuit.endings = { [weak self] in self?.quitEndings() ?? [] }
    }

    func menuState() -> AppMenus.State {
        var state = AppMenus.State()
        state.presence = Presence.current
        state.appIsActive = Presence.isFront
        state.home = panelController?.home ?? .floating
        state.onlyWaiting = preferences.showsOnlyWaiting
        hub?.columnState(&state)
        return state
    }

    func perform(_ command: AppCommand) {
        guard let panel = panelController, let hub else {
            if command == .quit { NSApp.terminate(nil) }
            return
        }
        switch command {
        case .about: settingsWindow.show(section: SettingsCatalog.section(of: .version).title)
        case .checkForUpdates: panel.checkForUpdates()
        case .settings: settingsWindow.show()
        case .quit: NSApp.terminate(nil)
        case .newSession: hub.newSession()
        case .newProject:
            hub.show()
            hub.newProject()
        case .attachProject:
            hub.show()
            hub.model.deps.teams?.page = .attach
        case .resumePast:
            guard let ref = hub.projectChosen else { return NSSound.beep() }
            hub.show()
            hub.revealColumn()
            hub.model.resumeAsked = ProjectList.key(path: ref.root, host: ref.host)
        case .searchOrAsk:
            if panel.panel.isKeyWindow, !panel.isCompact { panel.bar.focus() } else { hub.searchOrAsk() }
        case .inbox: hub.show(session: HubModel.inboxId)
        case .today: hub.show(session: HubModel.todayId)
        case .column: hub.toggleSessions()
        case .files: hub.toggleFiles()
        case .openFile: hub.togglePreview()
        case .shell: hub.toggleTerminal()
        case .team: hub.toggleTeam()
        case .lightsOnly: hub.showLightsOnly()
        case .floatingLights: panel.toggleHome()
        case .onlyWaiting: panel.makeActions().toggleOnlyWaiting()
        case .hub: hub.show()
        case .gettingStarted: WelcomeWindowController.shared.show()
        case .guide: NSWorkspace.shared.open(AppLinks.guide)
        case .capabilities: CapabilitiesWindowController.shared.show()
        case .shortcuts: ShortcutsWindowController.shared.show()
        case .legend: panel.onOpenLegend?()
        case .reportProblem: NSWorkspace.shared.open(AppLinks.report)
        default: break
        }
    }
}

/// How this run ends (D194).
@MainActor
enum AppQuit {
    /// Set by whoever quits without a person in front of it, just before.
    static var next: QuitQuestion.Cause?
    /// The app is going: macOS closes its windows, and the Hub was open all the
    /// same (measured with a bundle opened by LaunchServices).
    static var isQuitting = false
    static var endings: () -> [QuitQuestion.Ending] = { [] }

    static func cause() -> QuitQuestion.Cause {
        if let next { self.next = nil; return next }
        // A log out, a restart or a shut down says so in its quit event: macOS
        // ends everything then, and a question on an unattended Mac holds it up.
        let event = NSAppleEventManager.shared().currentAppleEvent
        if event?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil { return .shutdown }
        return .person
    }

    static func confirm(_ words: QuitQuestion.Words) -> Bool {
        // A fake home's answer, where a modal dialog would hold the test.
        if AppConfig.isUsingHomeOverride, let answer = ProcessInfo.processInfo.environment["LAMPBOARD_QUIT_ANSWER"] {
            return answer == "quit"
        }
        return Alerts.confirm(title: words.title, message: words.message, confirmTitle: words.confirm)
    }
}
