import AppKit
import Combine
import LampBoardCore
import UserNotifications

/// App startup and shutdown.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let port: UInt16
    private let skipSetupPrompt: Bool

    /// No panel: server and periodic realignment only.
    ///
    /// It exists for the end-to-end tests, which have to run *this* binary — same
    /// server, same reducer, same parser — without depending on a graphical
    /// session. A test that rebuilds the app in miniature verifies the miniature.
    private let headless: Bool

    private let snapshots = SnapshotBox()
    lazy var store = StateStore(snapshots: snapshots)
    private let installer = HookInstaller()
    let preferences = Preferences()

    private var server: SignalServer?
    /// The Hub's signed commands to the sessions' mods (D152).
    private(set) var hubDesk: HubCommandDesk?
    var hub: HubWindowController?
    var panelController: PanelController?
    /// How this run was started, and what that opened (D194).
    var launch: (kind: LaunchKind, plan: LaunchPlan)?
    /// The Dock menu's targets: an item holds its own weakly.
    var dockTargets: [MenuAction] = []
    /// The tests asked for the menus in the report.
    var reportsMenus = false
    /// The live view's windows (D130): here and not in the panel, because the
    /// end-to-end suite runs headless and still opens them.
    lazy var live = LiveWindowController(preferences: preferences) { [store] target in
        LiveHeading.of(store.placed(target), in: store.state)
    }
    /// Where this Mac's sessions sit in tmux, for Open here (D132).
    private let localTmux = LocalTmuxPlaces()
    /// The remote machines: their tunnels and their hooks. Started in every mode,
    /// because a hook from another machine is as welcome headless as with the panel.
    lazy var fleet = RemoteFleet(preferences: preferences, localPort: port)
    lazy var settingsWindow = SettingsWindowController(fleet: fleet, lampMaster: lampMaster, mobile: mobile,
                                                               panel: { [weak self] in self?.panelController })
    /// This Mac as a source for iPhone and iPad (W5): listens only once a
    /// device is paired or a pairing code is shown.
    lazy var mobile = MobileServer(store: store, snapshots: snapshots, preferences: preferences, fleet: fleet,
                                   tmuxPlaces: { [localTmux] in localTmux.places })
    /// The person's choices about the nodes' rows, kept in step with their `lampd` (W5).
    lazy var nodeChoices = NodeChoicesSync(store: store, preferences: preferences, fleet: fleet)
    var sleepWatch: [NSObjectProtocol] = []
    /// Built with the panel, because it counts what the panel is showing.
    private var legendWindow: LegendWindowController?
    /// The nonces of the handoffs taken (D91): a proof heard twice counts once.
    private var handoffNonces = Set<String>()
    var notifier: SessionNotifier?
    private var presence: PresenceFile?
    /// LampMaster's round. Started in every mode: the end-to-end suite drives
    /// it headless, and its timer does nothing while it is switched off.
    private lazy var mod = ModReceiver(store: store)
    /// What each session has been doing, for the Plancia (UX §5).
    private let activity = ActivityRecorder()
    /// The permissions the panel answers, when switched on (D80).
    private let permissions = PermissionDesk()
    private let decisions = DecisionBoardService()
    var away: AwayMonitor?
    let awayFlag = AwayFlag()
    private let governor = GovernorService()
    /// Questions to live sessions without disturbing them (D82).
    private let askDesk = PeerAskDesk()
    /// Every conversation of this Mac, searchable (0.7); kept up off the main thread.
    let searchIndex = SearchIndex()
    var remoteIndexTask: Task<Void, Never>?
    private var indexClock: DispatchSourceTimer?
    private lazy var lampMaster = LampMasterService(preferences: preferences, rows: { [store] in store.sessions })

    init(port: UInt16, skipSetupPrompt: Bool = false, headless: Bool = false) {
        self.port = port
        self.skipSetupPrompt = skipSetupPrompt
        self.headless = headless
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Diagnostics.startSession()
        preferences.clearLiveOpensBackgroundFromBeforeTheHub()
        // Off for measuring CPU (P1): its tenth-of-a-second ping wakes the main thread.
        if AppConfig.isUsingHomeOverride || Diagnostics.isEnabled,
           ProcessInfo.processInfo.environment["LAMPBOARD_MAIN_WATCH"] != "0" { MainThreadWatch.shared.start() }
        // The live view's terminals hold ptys; and what a crash left attached
        // ends here, before any window opens (D130).
        LiveProcesses.raiseFileLimit()
        LiveProcesses.endLeftovers()

        // What LampBoard is to macOS was settled before it ran (`Presence`), and
        // its menu installed (D194). Now macOS has said whether it is in front.
        let plan = planLaunch(welcomes: !headless && TrialStage.mode == nil && shouldWelcome)
        wireMenu()

        // The token is settled once, here, and both of the next two lines are
        // handed the same value. The repair ran before the server once, each
        // reading the store for itself — and on the launch that regenerates a
        // burned token, the repair read the old one, wrote it into every hook,
        // and the server then minted a new one nothing matched.
        let token = TokenStore().loadOrCreate()

        // Before the server answers anything: hooks written by an earlier version
        // carry no token, and this is where they stop being somebody's problem to
        // remember. Writes nothing when there is nothing to change.
        HookSetup.repairTokens(port: port, token: token)

        // A trial sets its stage before anything reads the home (D64).
        let trial = TrialStage.mode
        if trial != nil {
            TrialStage.prepare(.standard, preferences: preferences, files: LampMasterFiles())
        }

        startServer(token: token)

        // An installed mod of another version than the one carried here is
        // replaced, off the main thread: it runs `claude` up to four times.
        if trial == nil {
            DispatchQueue.global(qos: .utility).async { ModSetup.refreshIfStale() }
        }

        // What each session's tools did, with or without a panel on screen: the
        // radar (§4.4) answers from it either way.
        mod.onReport = { [activity, askDesk] report, at in
            activity.record(report, at: at)
            askDesk.heard(report)
        }

        // Away and asleep, in every mode (W5): the phone rings for this Mac's
        // rows and the nodes' only when the person is not at the Mac (Q8).
        startAway()
        if !headless {
            startInterface(plan)
        }
        localTmux.start()
        // Another agent's sessions in this Mac's tmux are rows too (r5.3 §21).
        store.localAgents = { [localTmux] in localTmux.agents }
        live.attaches = mobile.attaches
        live.shares = mobile.hubShares
        mobile.start()

        // `--live <job>` opens a background session in the live view (D130): for
        // the pictures, and for the end-to-end suite, which cannot click. Against
        // a fake home, `--live-paste <text>` then pastes into it as a citation
        // would, and `--live-start <folder>` starts one there first.
        if let index = CommandLine.arguments.firstIndex(of: "--live"), CommandLine.arguments.indices.contains(index + 1) {
            let job = CommandLine.arguments[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.live.open(job: job) }
            if AppConfig.isUsingHomeOverride, let paste = CommandLine.arguments.firstIndex(of: "--live-paste"),
               CommandLine.arguments.indices.contains(paste + 1) {
                let text = CommandLine.arguments[paste + 1]
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.live.pasteWhenReady(text, into: job) }
            }
            // `--live-key-paste <text>`: the same text, put on the pasteboard and
            // pasted with ⌘V through the menu, as a person would (D138).
            if AppConfig.isUsingHomeOverride, let paste = CommandLine.arguments.firstIndex(of: "--live-key-paste"),
               CommandLine.arguments.indices.contains(paste + 1) {
                let text = CommandLine.arguments[paste + 1]
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.live.pressPaste(text, into: job) }
            }
        }
        if AppConfig.isUsingHomeOverride, let index = CommandLine.arguments.firstIndex(of: "--live-snapshot"),
           CommandLine.arguments.indices.contains(index + 1) {
            let path = CommandLine.arguments[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.live.snapshot(to: path) }
        }
        // `--live-session <id>`, against a fake home: a session of this Mac's tmux,
        // opened as soon as its pane is known (the end-to-end suite's way in).
        if AppConfig.isUsingHomeOverride, let index = CommandLine.arguments.firstIndex(of: "--live-session"),
           CommandLine.arguments.indices.contains(index + 1) {
            openWhenPlaced(CommandLine.arguments[index + 1], tries: 40)
        }
        if AppConfig.isUsingHomeOverride, let index = CommandLine.arguments.firstIndex(of: "--live-start"),
           CommandLine.arguments.indices.contains(index + 1) {
            let folder = CommandLine.arguments[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.live.start(directory: folder, name: nil) { Diagnostics.log("live: start refused: \($0)") }
            }
        }
        NotificationCenter.default.addObserver(forName: .liveAppearanceChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.live.applyAppearance() }
        }

        store.startPolling()
        fleet.start()
        nodeChoices.start()
        lampMaster.port = port
        // A session asks another the person dragged into its terminal (D172), through
        // that session's mod (D82), here or on its machine; the answer framed as data.
        lampMaster.askSession = { [store, askDesk] target, question in
            guard let session = store.state.sessions[target] else { return ("That session is no longer in LampBoard.", true) }
            let reply = await askDesk.reply(sessionId: target, question: question, host: session.workspace.host)
            guard reply.answered else { return ("\(session.displayName) could not answer: \(reply.text)", true) }
            return (SessionMention.framed(answer: reply.text, name: session.displayName, sessionId: target), false)
        }
        // Earlier conversations for `who_knows` (D89), with or without a panel on screen.
        lampMaster.remember = { [searchIndex] words in
            searchIndex.search(words, limit: 6).map {
                LampMasterLookup.Remembered(sessionId: $0.sessionId, title: $0.title ?? "untitled",
                                            project: $0.cwd.map { ($0 as NSString).lastPathComponent }, lastAt: $0.lastAt)
            }
        }
        lampMaster.rememberMany = { [searchIndex] word in
            searchIndex.search(word, limit: 40).map {
                LampMasterLookup.Remembered(sessionId: $0.sessionId, title: $0.title ?? "untitled",
                                            project: $0.cwd.map { ($0 as NSString).lastPathComponent }, lastAt: $0.lastAt)
            }
        }
        lampMaster.precedentsSearch = { [searchIndex] words in
            searchIndex.search(words, limit: 8).map {
                LampMasterPrecedents.Hit(sessionId: $0.sessionId, project: $0.cwd.map { ($0 as NSString).lastPathComponent },
                                         lastAt: $0.lastAt, snippet: $0.snippet)
            }
        }
        lampMaster.start()
        if let trial { TrialStage.play(.standard, port: port, pace: trial.pace) }

        // The first launch opens the welcome, always (U4): connected or not,
        // from the README's terminal or from a click.
        if plan.welcome {
            preferences.wasSetupPromptShown = true
            WelcomeWindowController.shared.show()
        }
        // What opens is as it was left, or the Hub (D194).
        if !headless { openAsPlanned(plan) }
    }

    /// Everything that only makes sense with a user in front of it.
    private func startInterface(_ plan: LaunchPlan) {
        let controller = PanelController(store: store, installer: installer)
        controller.onOpenSettings = { [weak self] in self?.settingsWindow.show() }
        controller.lampMaster = lampMaster
        // LampMaster's rounds are counted by one lampd of the person's, the system's own cost (T-K16).
        lampMaster.receipts = { [weak self] receipt in
            guard let fleet = self?.fleet, let host = fleet.lampdHealthy.sorted().first else { return }
            fleet.send(MacToNode(spend: SpendAsk(.lampmaster, receipt: receipt), at: Date()), to: host)
        }
        controller.activity = activity
        controller.permissionDesk = permissions
        controller.askDesk = askDesk
        controller.searchIndex = searchIndex
        controller.decisionBoard = decisions
        controller.governor = governor
        WelcomeWindowController.shared.configure(port: port, panel: { [weak controller] in controller },
                                                 machines: { [weak self] in self?.fleet.hosts ?? [] },
                                                 openSettings: { [weak self] id in self?.settingsWindow.show(section: SettingsCatalog.section(of: id).title) })
        CapabilitiesWindowController.shared.configure(
            panel: { [weak controller] in controller },
            openSettings: { [weak self] id in self?.settingsWindow.show(section: SettingsCatalog.section(of: id).title) }
        )
        if TrialStage.mode != nil {
            // What a mod or a model would answer, from the script (D120).
            lampMaster.scripted = { _ in DemoScript.standard.lampMasterAnswer }
            stageTrialPermission()
        }
        let legend = LegendWindowController(
            store: store,
            rendering: { [weak controller] in controller?.currentRendering ?? .empty }
        )
        legendWindow = legend
        controller.onOpenLegend = { legend.show() }
        lampMaster.allowance = { [weak controller] in controller?.allowance.reports ?? [] }
        controller.lights = LightsBeside(
            panel: controller,
            hub: { [weak self] in
                self?.hub?.asLightsSee ?? LightsRule.Hub(isVisible: false, isMinimized: false, appIsHidden: false, isOnThisSpace: false)
            },
            keeps: { [preferences] in preferences.keepsFloatingLights })
        controller.lights?.expectsHub = plan.hub == .open
        controller.show()
        if TrialStage.mode != nil {
            controller.allowance.showTrial([DemoScript.standard.allowanceReport(now: Date())])
        } else {
            mod.onWindows = { [weak controller] windows in controller?.allowance.showFromMod(windows) }
        }
        // Opens the window at launch: for the screenshots, and for a check on a
        // Mac where nobody is there to click the menu.
        // `--getting-started [step]` opens the welcome, on a step by number.
        if let index = CommandLine.arguments.firstIndex(of: "--getting-started") {
            let number = CommandLine.arguments.indices.contains(index + 1) ? Int(CommandLine.arguments[index + 1]) : nil
            WelcomeWindowController.shared.show(step: number.flatMap { Welcome.Step(rawValue: $0 - 1) } ?? .welcome)
        }
        // `--settings [section]` opens Settings, on a section when one is named.
        if let index = CommandLine.arguments.firstIndex(of: "--settings") {
            let next = CommandLine.arguments.indices.contains(index + 1) ? CommandLine.arguments[index + 1] : nil
            settingsWindow.show(section: next.flatMap { $0.hasPrefix("--") ? nil : $0 })
        }
        if CommandLine.arguments.contains("--legend") { legendWindow?.show() }
        // The three sample rows at launch: for pictures, and for a check on a Mac
        // nobody can click (U4).
        if CommandLine.arguments.contains("--samples") { controller.startSamples() }
        // LampMaster in the Hub, its session and its cards (D164): `--lampmaster`.
        if CommandLine.arguments.contains("--lampmaster") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak controller] in controller?.openLampMasterInHub() }
        }
        // What the bar does when typed in: only against a fake home, the test
        // Mac's way to try `@name message` (D81) without hands.
        if AppConfig.isUsingHomeOverride, let index = CommandLine.arguments.firstIndex(of: "--bar-type"),
           CommandLine.arguments.indices.contains(index + 1) {
            let text = CommandLine.arguments[index + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak controller] in controller?.typeIntoBar(text) }
        }
        controller.live = live
        controller.liveTarget = { [store, localTmux, live] session in
            // A temporary session's own terminal first (D168): no tmux finds it.
            live.directTarget(for: session.id)
                ?? LiveTarget.of(session, place: session.workspace.host.map { store.remoteTmuxPlace(sessionId: session.id, host: $0) }
                                 ?? localTmux.places[session.id])
        }
        panelController = controller
        // The Hub (D149), where the Plancia was.
        hub = HubSetup.make(store: store, panel: controller, live: live, server: server, port: port,
                            inbox: Self.inboxLink(fleet),
                            teams: fleet.$teams.eraseToAnyPublisher(),
                            todays: HubTodayFeed.withLocal(fleet.$todays.eraseToAnyPublisher()),
                            recurring: HubRecurring.make(wires: fleet.$routines.eraseToAnyPublisher(), answers: fleet.routineAnswers.eraseToAnyPublisher(),
                                                         healthy: fleet.$lampdHealthy.eraseToAnyPublisher(),
                                                         stops: fleet.stopAnswers.eraseToAnyPublisher()) { [weak self] message, host in
                                guard let fleet = self?.fleet, HubTestNode.reachable(host, healthy: fleet.lampdHealthy) else { return false }
                                fleet.send(message, to: host)
                                return true
                            },
                            skills: HubSkills.make(wires: fleet.$skills.eraseToAnyPublisher(), answers: fleet.skillAnswers.eraseToAnyPublisher(),
                                                   healthy: fleet.$lampdHealthy.eraseToAnyPublisher()) { [weak self] message, host in
                                guard let fleet = self?.fleet, HubTestNode.reachable(host, healthy: fleet.lampdHealthy) else { return false }
                                fleet.send(message, to: host)
                                return true
                            },
                            interview: HubInterview.make(answers: fleet.interviewAnswers.eraseToAnyPublisher()) { [weak self] message, host in
                                guard let fleet = self?.fleet, HubTestNode.reachable(host, healthy: fleet.lampdHealthy) else { return false }
                                fleet.send(message, to: host)
                                return true
                            },
                            isConnected: { [weak self] host in HubTestNode.reachable(host, healthy: self?.fleet.lampdHealthy) },
                            sendToNode: { [weak self] message, host in
                                guard let fleet = self?.fleet, HubTestNode.reachable(host, healthy: fleet.lampdHealthy) else { return false }
                                fleet.send(message, to: host)
                                return true
                            },
                            crewAnswers: fleet.crewAnswers.eraseToAnyPublisher(),
                            spendAnswers: fleet.spendAnswers.eraseToAnyPublisher(),
                            lampdHosts: { [weak self] in (self?.fleet.lampdHealthy).map { $0.sorted() } ?? [] })
        hub?.model.conductor?.search = { [searchIndex] words in
            searchIndex.search(words, limit: 10).map {
                LampMasterHands.Found(sessionId: $0.sessionId, title: $0.title, folder: $0.cwd, host: $0.host,
                                      lastAt: $0.lastAt, snippet: $0.snippet)
            }
        }

        wireAppTests()
        startNotifier(for: controller)
        startPresence()
        startIndexing()
    }

    /// One pass of the search index every 30 seconds, at utility priority, a
    /// budget each, while it is switched on; the first build of a long history
    /// spreads over passes instead of one heavy minute.
    private func startIndexing() {
        let index = searchIndex
        let clock = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        clock.schedule(deadline: .now() + 10, repeating: 30, leeway: .seconds(5))
        clock.setEventHandler {
            guard Preferences().searchIndexed else { return }
            let done = index.update()
            if done.files > 0 { Diagnostics.log("index: \(done.files) transcripts, \(done.messages) messages") }
        }
        clock.resume()
        indexClock = clock
        startRemoteIndexing()
    }

    private func startNotifier(for controller: PanelController) {
        let notifier = SessionNotifier(
            store: store,
            preferences: preferences,
            // In the Hub, at that conversation (D194); out of the Dock, where it runs.
            onOpen: { [weak self, weak controller] session in
                if Presence.current == .regular, let self, self.hub != nil { return self.openConversation(session.id) }
                controller?.activate(session: session)
            }
        )
        notifier.start(isPanelVisible: { [weak controller] in
            controller?.isPanelVisible ?? false
        })
        self.notifier = notifier
        controller.onFocusChanged = { [weak notifier] focused in notifier?.focusChanged(to: focused) }

        // The bundle guard is **not** redundant with the ones inside
        // `SessionNotifier`: `UNUserNotificationCenter.current()` does not return
        // nil outside a bundle, it raises `NSInternalInconsistencyException`
        // ("bundleProxyForCurrentProcess is nil") and terminates the process.
        // Without this line, `swift run LampBoardApp` during development crashes
        // at startup before it even draws the panel. Verified, not deduced.
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().delegate = self
        }

        // Flipping the switch is the moment the user asked for the feature, so it
        // is the right moment for the system prompt.
        controller.onNotificationToggle = { [weak self] enabled in
            guard enabled else { return }
            self?.notifier?.requestAuthorization { granted in
                guard !granted else { return }
                Alerts.warn(
                    title: "Notifications not authorized",
                    message: """
                    macOS did not grant permission to send notifications.

                    System Settings › Notifications › LampBoard.
                    """
                )
            }
        }
    }

    /// The demo's permission (D120): put on the desk while api waits, and again
    /// whenever it went back unanswered, so a picture or a test can find it there.
    private func stageTrialPermission() {
        let timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, let held = DemoScript.standard.heldPermission(now: Date()) else {
                    return timer.invalidate()
                }
                let waiting = self.store.state.sessions[held.sessionId]?.status == .awaiting
                let shown = self.permissions.pending.contains { $0.sessionId == held.sessionId }
                if waiting && !shown { self.permissions.stage(held) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private func startPresence() {
        let presence = PresenceFile(preferences: preferences)
        presence.start()
        self.presence = presence

        guard let away else { return }
        notifier?.isAway = { [weak away] in away?.isAway ?? false }
        away.onBack = { [weak self] line in
            if let line, self?.preferences.notificationsEnabled == true { self?.notifier?.deliverSummary(line) }
            self?.panelController?.rebuildContent()
            if let store = self?.store { self?.panelController?.resizeToFit(store.state) }
        }
        panelController?.away = away
    }


    /// The welcome opens once, at the first launch, whatever is installed: anyone
    /// launching the app at login does not want a window waiting on every sign-in,
    /// and Settings › About & help opens it again.
    private var shouldWelcome: Bool {
        !skipSetupPrompt && !preferences.wasSetupPromptShown
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.stopPolling()
        fleet.stop()
        lampMaster.stop()
        server?.stop()
        // The phone's terminals end with the app; its server stops listening.
        mobile.stop()
        // The presence file has to go: leaving it would say "I'm at the Mac"
        // forever, and the phone push notifications would never arrive again.
        presence?.stop()
        presence?.remove()
        // Every attach ends; every background session goes on (D130).
        live.endAll()
        localTmux.stop()
        panelController?.close()
        if TrialStage.mode != nil { TrialStage.tearDown() }
    }

    private func openWhenPlaced(_ sessionId: String, tries: Int) {
        if let place = localTmux.places[sessionId] {
            live.open(.tmux(host: nil, place: place, sessionId: sessionId))
            return
        }
        guard tries > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.openWhenPlaced(sessionId, tries: tries - 1) }
    }

    // MARK: - Server

    private func startServer(token: String?) {
        if token == nil {
            Diagnostics.log("token unavailable: GET /sessions will stay closed")
        }

        let server = SignalServer(
            port: port,
            token: token,
            checkKey: TokenStore(url: AppConfig.checkKeyURL).loadOrCreate(),
            onSignal: { [store, lampMaster, activity] signal in
                Task { @MainActor in
                    store.handle(signal)
                    if signal.event == .stop || signal.event == .stopFailure {
                        activity.turnEnded(sessionId: signal.sessionId, at: Date())
                    }
                    if LampMasterService.nudgedBy.contains(signal.event) { lampMaster.nudge() }
                }
            },
            onError: { [store] message in
                Task { @MainActor in store.reportError(message) }
            },
            onQuery: { [snapshots] in snapshots.current() },
            onNext: { [weak self] in
                // The route raises windows, so it has to run where the windows
                // live, while the server invokes it from its own queue.
                //
                // The crossing is **time-bounded**, not a `main.sync`. Today
                // nobody on the main queue waits for the server's queue, so a
                // `sync` wouldn't deadlock — but one future line would be enough
                // to make it, and the symptom would be a frozen panel with no
                // explanation. With a bounded wait, the worst case is a request
                // that answers "not now".
                Self.onMain(timeout: 2) { self?.panelController?.activateNextWaiting() }
            },
            onOpenSlot: { [weak self] slot in
                Self.onMain(timeout: 2) { self?.panelController?.activateSlot(slot) }
            },
            onNewInSlot: { [weak self] slot in
                Self.onMain(timeout: 2) { self?.panelController?.newConversationInSlot(slot) }
            },
            onChatInSlot: { [weak self] slot in
                Self.onMain(timeout: 2) { self?.panelController?.openChatInSlot(slot) }
            },
            onLampMaster: { [lampMaster] in lampMaster.encodedState },
            onLampMasterRound: { [weak self] in
                Self.onMain(timeout: 2) { self?.lampMaster.request(.asked) } ?? false
            },
            onLampMasterTool: { [lampMaster] body in lampMaster.answer(body) },
            onMod: { [mod, lampMaster] report in
                Task { @MainActor in
                    mod.receive(report)
                    if case .tool(_, let run) = report, run.finished { lampMaster.nudge() }
                }
            },
            onWatch: { [store] report in
                Task { @MainActor in store.apply(.watched(report), now: Date()) }
            },
            onCheck: { [permissions, awayFlag] body, nonce, proof, key in
                permissions.check(body, nonce: nonce, proof: proof, key: key, away: awayFlag.isAway)
            },
            onChecks: { [permissions] in permissions.listing },
            onCheckAnswer: { [permissions] body in permissions.answer(body: body) },
            onQuestion: { [permissions, awayFlag] body, nonce, proof, key in
                permissions.question(body, nonce: nonce, proof: proof, key: key, away: awayFlag.isAway)
            },
            onBand: { [weak self] asking in
                Self.onMain(timeout: 1) { self?.bandItems(excluding: asking) } ?? Band.json([])
            },
            onBandOpen: { [weak self] session in
                Self.onMain(timeout: 2) { self?.panelController?.openFromBand(session) } ?? false
            },
            onHandoff: { [weak self] body, nonce, proof, key in
                guard let request = Handoff.request(body, nonce: nonce, proof: proof, key: key), let nonce else {
                    return "LampBoard could not read the handoff, or it was not proven."
                }
                return Self.onMain(timeout: 2) { () -> String? in
                    // Each proof once: one heard again is not a second handoff.
                    guard let self, self.handoffNonces.insert(nonce).inserted else { return "That handoff was already taken." }
                    return self.panelController?.receive(handoff: request)
                } ?? "LampBoard's panel is not ready."
            },
            onDecisions: { [decisions] body in decisions.handle(body) },
            onModDecisions: { [weak self, decisions] body, nonce, proof, key in
                guard let session = DecisionBoardExchange.provenSession(body, nonce: nonce, proof: proof, key: key),
                      let nonce else { return "" }
                // "" is a row with no repository; nil is no row, or no answer from
                // the main actor in time — not knowing, which must not read as
                // "nothing pinned" and withdraw what the session was told.
                guard let repository = Self.onMain(timeout: 1, { self?.store.state.sessions[session].map { $0.git?.repo ?? "" } })
                else { return "" }
                return DecisionBoardExchange.answer(board: decisions.current, repository: repository.isEmpty ? nil : repository,
                                                    nonce: nonce, key: key)
            },
            onModGovernor: { [governor, preferences] body, nonce, proof, key in
                guard let session = GovernorExchange.provenSession(body, nonce: nonce, proof: proof, key: key),
                      let nonce else { return "" }
                // The session in focus is never lowered, whenever it was put there.
                let focused = preferences.focusedSession == session
                return GovernorExchange.answer(model: focused ? nil : governor.model(for: session), nonce: nonce, key: key)
            },
            onModRadar: { [weak self] body, nonce, proof, key in
                guard let request = RadarExchange.provenRequest(body, nonce: nonce, proof: proof, key: key),
                      let nonce else { return "" }
                // Read where the logs and the rows live; no answer in time is "clear".
                let reason = Self.onMain(timeout: 1) { () -> String? in
                    guard let self else { return nil }
                    let now = Date()
                    guard let writer = FileConflicts.lastWriter(of: request.file, besides: request.session,
                                                                logs: self.activity.logs,
                                                                live: Set(self.store.state.sessions.keys), now: now),
                          let other = self.store.state.sessions[writer.session] else { return nil }
                    let name = RowNames.name(of: other.workspace.key, in: self.preferences.rowNames) ?? other.displayName
                    return RadarExchange.reason(file: request.file, by: name,
                                                minutesAgo: Int(now.timeIntervalSince(writer.at) / 60))
                } ?? nil
                return RadarExchange.answer(reason: reason, nonce: nonce, key: key)
            },
            onModHold: { [awayFlag] body, nonce, proof, key in
                guard let request = HoldExchange.provenRequest(body, nonce: nonce, proof: proof, key: key),
                      let nonce else { return "" }
                // The switch in Settings, read where the answer is made (U3).
                let reason = HoldExchange.reason(command: request.command, cut: request.cut,
                                                 away: awayFlag.isAway && Preferences().safetyCatch)
                return HoldExchange.answer(reason: reason, nonce: nonce, key: key)
            },
            onLive: { [weak self] in
                Self.onMain(timeout: 2) { self?.live.report(includingText: AppConfig.isUsingHomeOverride) }
                    ?? Data("{\"views\":[]}".utf8)
            },
            onModLook: { [weak self] session in
                Self.onMain(timeout: 1) {
                    guard let self else { return false }
                    let reach = ModLook.Reach.named(self.preferences.liveLook)
                    let open = reach == .live ? self.sessionsInLiveView() : []
                    return ModLook.isOn(session: session, reach: reach, inLiveView: open)
                }
            }
        )

        // The Hub's commands are signed with the panel's key (D152): without a key
        // the Hub sends nothing rather than something unsigned.
        let panelKey = PanelKey.loadOrCreate()
        server.hubDesk = panelKey.map { key in
            // A session here is woken through its box; one on another machine through ssh (D83).
            HubCommandDesk(key: key) { [store] id in
                DispatchQueue.main.async {
                    guard let host = store.state.sessions[id]?.workspace.host else { return HubCommandDesk.wakeLocally(id) }
                    DispatchQueue.global(qos: .userInitiated).async {
                        _ = RemotePeerSender.send(content: HubCommandDesk.wakeLine, to: id, on: host)
                    }
                }
            }
        }
        wireHub(server)
        self.hubDesk = server.hubDesk
        do {
            try server.start()
            // A session in Auto has its asks decided without a person (D139).
            permissions.modeOf = { [store] id in store.permissionModes[id] }
            permissions.start()
            self.server = server
            ModReceiver.publishPort(port)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            Diagnostics.log("server did not start: \(message)")
            guard !headless else { return }
            store.reportError("LampBoard cannot receive signals: \(message)")
            Alerts.tellWhenActive(title: "LampBoard cannot receive signals", message: message)
        }
    }

}

// MARK: - Crossing over to the main actor

extension AppDelegate {

    /// What the band shows a session (D84): the queue's cards, as the panel
    /// would draw them now, or nothing while the band is switched off. A
    /// session on a node is told who waits and how, not the command lines:
    /// they are this Mac's sessions' business (a review finding).
    @MainActor
    private func bandItems(excluding asking: String?) -> Data {
        guard Preferences().bandEnabled else { return Band.json([]) }
        let cards = WaitingQueue.cards(sessions: Array(store.state.sessions.values), suggestions: [],
                                       asks: permissions.pending, now: Date())
        let away = asking.flatMap { store.state.sessions[$0]?.workspace.isRemote } ?? false
        return Band.json(Band.items(cards: cards, excluding: asking, lines: !away))
    }

    /// The sessions open in a live window: what Claude Code's look covers by
    /// default (D134).
    @MainActor
    private func sessionsInLiveView() -> Set<String> {
        Set(live.openTargets.compactMap { target -> String? in
            switch store.placed(target) {
            case .job(let job): return store.state.sessions.values.first { $0.backgroundJob?.id == job }?.id
            case .tmux(_, _, let sessionId): return sessionId
            case .direct(_, _, let start): return start.sessionId
            case .newTmux: return nil
            }
        })
    }

    /// Runs `body` on the main actor and returns its result, giving up after
    /// `timeout` seconds.
    ///
    /// Needed by the HTTP routes that have to touch the interface: the server
    /// lives on its own queue and the result has to go into the response, so
    /// `async` isn't enough. A `sync` would be enough, but it would tie the
    /// server's queue to the main queue's availability forever.
    ///
    /// On expiry the work is **cancelled**, not abandoned. A plain
    /// `DispatchQueue.main.async` cannot be called back: if the main queue is
    /// busy, when it frees up it runs the block anyway and raises a window
    /// possibly minutes after the client was told "not now". A `DispatchWorkItem`
    /// cancelled before it starts, by contrast, never starts.
    ///
    /// What this function **cannot** do is unblock the main actor. If `body` gets
    /// stuck — `focus` goes through AppleScript, which can hang on an
    /// unresponsive app — the interface stays frozen regardless: the timeout
    /// protects the server's queue, not the main one. It is the same risk a click
    /// on a row already runs, so it adds no new one; it does add a way to trigger
    /// it from outside.
    static func onMain<T>(timeout: TimeInterval, _ body: @escaping @MainActor () -> T?) -> T? {
        let semaphore = DispatchSemaphore(value: 0)
        // `nonisolated(unsafe)` is correct here: writes happen only on the main
        // queue, reads only after the semaphore has been signalled, and the two
        // never overlap.
        nonisolated(unsafe) var result: T?

        let work = DispatchWorkItem {
            MainActor.assumeIsolated { result = body() }
            semaphore.signal()
        }
        DispatchQueue.main.async(execute: work)

        guard semaphore.wait(timeout: .now() + timeout) == .success else {
            work.cancel()
            return nil
        }
        return result
    }
}

// MARK: - Clicking a notification

extension AppDelegate: UNUserNotificationCenterDelegate {

    /// Clicking the notification takes you **to that session**, not generically to
    /// the app: an alert that says "something is waiting" and then leaves you to
    /// find out which has saved nobody anything.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        let sessionId = info["sessionId"] as? String
        let inboxItem = info["inboxItem"] as? String

        Task { @MainActor in
            if let sessionId { self.notifier?.handleActivation(sessionId: sessionId) }
            if let inboxItem { HubInboxToasts.open?(inboxItem) }
            completionHandler()
        }
    }
}
