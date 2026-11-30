import Foundation
import Observation
import LampBoardCore

/// What the store holds for one source.
struct SourceState: Equatable, Sendable {
    var sessions: [LightSession] = []
    var seq: UInt64 = 0
    var stateAt: Date?
    var reachable = true
    var unreachableSince: Date?
    var error: String?
    /// A paired machine's condition, as its source last said; `nil` for the demo.
    var condition: MachineCondition?
}

/// The usage strip's line (L.M1): how much of a limit is used, and when it resets.
struct AllowanceLine: Equatable, Sendable {
    let account: String
    let percent: Int
    let resetsAt: Date
}

/// Every source's rows in one column, with the person's arrangement on top.
///
/// The phone does not reduce: sources send states already reduced, the store merges
/// them and lays them out (`LightLayout`), and keeps a silent source's rows with
/// their age rather than an empty list (D21).
@MainActor
@Observable
final class LightsStore {
    private(set) var sources: [any LightsSource] = []
    /// A project's team, goal, caps and usage (mock 8), where something serves them.
    private(set) var pocket: PocketDesk?
    private(set) var states: [String: SourceState] = [:]
    private(set) var prefs = RowPrefs()
    private(set) var now = Date()
    private(set) var demoEnabled: Bool
    private(set) var machines: [Machine]
    /// The projects whose conversations are shown under them.
    var expanded: Set<String> = []
    /// An Allow on a command that destroys, waiting for the second yes.
    var pendingAllow: PendingAllow?
    /// What the last action said, for the alert every window shows (W3).
    var actionNote: ActionNote?
    /// The action under way, said over the screen while the machine answers.
    var actionBusy: String?
    /// The Inbox as last read, with what the person is writing and has pressed: the
    /// Inbox tab draws it and its badge counts it (LightsStore+Inbox).
    private(set) var inboxDesk: InboxDesk
    /// Every machine's readings for the Today tab (D4), as one; nil until read
    /// or when no machine keeps any.
    var todayReadings: TodayJSON.Payload?
    var todayLoadedOnce = false
    /// A read of the machines' Inbox is out: a second one waits for it.
    @ObservationIgnored var inboxReading: Task<Void, Never>?
    /// Text waiting for a session's terminal to open (Mention in…), handed over once.
    var pendingPastes: [String: String] = [:]
    /// How the terminal looks (Settings › Terminal).
    private(set) var terminalLook = TerminalLook()
    /// The last four terminals opened (H1.1-5), kept with their screens; off screen
    /// each gives its tmux client back, as the background does (Q7).
    @ObservationIgnored let terminals = TerminalPool()
    /// The reading views open right now: an answer read on screen is consumed (D172).
    private var reading: [String: Int] = [:]
    /// The windows in the foreground. An answer on screen is read only while one of
    /// them is (D172): a reading left open in a backgrounded app consumes nothing.
    private var activeScenes: Set<ObjectIdentifier> = []

    let launch: LaunchOptions
    @ObservationIgnored private let preferences: PreferenceStore
    @ObservationIgnored private var world: DemoWorld?
    var demoWorld: DemoWorld? { world }
    @ObservationIgnored private let inboxStore: InboxDraftStore
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var started = false

    /// Sources besides the demo and the saved machines: the tests' fakes today, and the
    /// shape the v1 sources found by pairing (Bonjour, QR) will take in W6.
    @ObservationIgnored private let extraSources: [any LightsSource]

    init(defaults: UserDefaults = .standard, launch: LaunchOptions = .current, extraSources: [any LightsSource] = [],
         inboxStore: InboxDraftStore? = nil) {
        self.launch = launch
        self.extraSources = extraSources
        let inboxStore = inboxStore ?? InboxDraftStore()
        self.inboxStore = inboxStore
        if launch.resetState { inboxStore.reset() }
        inboxDesk = InboxDesk(store: inboxStore)
        let preferences = PreferenceStore(defaults: defaults)
        if launch.resetState { preferences.reset() }
        if launch.forceDemo { preferences.save(demoEnabled: true) }
        if launch.forceNoDemo { preferences.save(demoEnabled: false) }
        self.preferences = preferences
        self.demoEnabled = preferences.demoEnabled
        self.machines = preferences.machines
        self.terminalLook = preferences.terminalLook()
        savedAgentLanguage = preferences.agentLanguage
    }

    /// The language last chosen here, for a machine that does not say its own.
    private(set) var savedAgentLanguage: String?

    func saveAgentLanguage(_ value: String) {
        savedAgentLanguage = value
        preferences.save(agentLanguage: value)
    }

    func setTerminalLook(_ look: TerminalLook) {
        guard look != terminalLook else { return }
        terminalLook = look
        preferences.save(look)
    }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true
        rebuildSources()
    }

    /// The demo's machines when the demo is on, then one source per saved machine.
    func rebuildSources() {
        terminals.closeAll()
        tasks.forEach { $0.cancel() }
        sources.forEach { $0.stop() }
        tasks.removeAll()
        states.removeAll()
        expanded.removeAll()
        // Another set of machines: the last one's Inbox is not theirs. What was being
        // written is on disk, and comes back with its item.
        inboxDesk.retire()
        inboxDesk = InboxDesk(store: inboxStore, reach: inboxReach)
        todayReadings = nil
        todayLoadedOnce = false
        prefs = preferences.prefs(demo: demoEnabled)

        var sources: [any LightsSource] = []
        if demoEnabled {
            let world = launch.frozenAt.map { DemoWorld.frozen(at: $0) } ?? DemoWorld()
            world.lookTakes = launch.demoLookTakes
            world.inboxHow = launch.demoInbox
            self.world = world
            sources += DemoMachine.allCases.map { DemoLightsSource(machine: $0, world: world) }
            // Asked for by a test or a picture alone: no machine answers these pages yet,
            // and the demo shows nothing the app cannot do.
            pocket = launch.demoProject.isEmpty ? nil : PocketDesk(source: DemoPocket(day: world.now(), how: launch.demoProject, speed: world.isFrozen ? 4 : 1))
        } else {
            world = nil
            // The machines' own pages: a way in is drawn only over a project one of
            // them says has a team.
            pocket = machines.isEmpty ? nil : PocketDesk(source: MachinePocket(store: self))
        }
        // One source per paired machine: `v1` where it is served, the lights read
        // over ssh where it is not (D176).
        sources += machines.map { MachineSource(machine: $0) }
        sources += extraSources
        self.sources = sources
        now = clock()

        for source in sources {
            tasks.append(Task { [weak self] in await self?.follow(source) })
        }
        if world?.isFrozen != true {
            tasks.append(Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard let self else { return }
                    self.tick()
                }
            })
        }
    }

    func clock() -> Date { world?.now() ?? Date() }

    private func tick() {
        now = clock()
    }

    /// A snapshot, then the events after it; a broken stream is a source to try again.
    private func follow(_ source: any LightsSource) async {
        await load(source)
        let since = states[source.id]?.seq ?? 0
        do {
            for try await event in source.events(since: since) {
                apply(event, from: source.id)
            }
        } catch {
            states[source.id, default: SourceState()].error = error.localizedDescription
        }
    }

    /// One source read again now, after an action changed it.
    func refreshSource(_ id: String) async {
        guard let source = source(id: id) else { return }
        await source.lookNow()
        await load(source)
    }

    private func load(_ source: any LightsSource) async {
        do {
            let snapshot = try await source.snapshot()
            var state = states[source.id] ?? SourceState()
            state.sessions = Self.unique(snapshot.sessions)
            state.seq = snapshot.seq
            state.stateAt = snapshot.stateAt
            state.reachable = snapshot.reachable
            state.unreachableSince = snapshot.unreachableSince
            state.error = nil
            states[source.id] = state
            adoptNewRows()
            consumeWhatIsRead()
        } catch {
            var state = states[source.id] ?? SourceState()
            state.reachable = false
            state.unreachableSince = state.unreachableSince ?? clock()
            state.error = error.localizedDescription
            states[source.id] = state
        }
    }

    private func apply(_ event: LightsEvent, from sourceId: String) {
        var state = states[sourceId] ?? SourceState()
        switch event {
        case .ping(let seq, let at):
            state.seq = seq
            state.stateAt = at
        case .upsert(let seq, let sessions, let at):
            // A source's word is data from the network: a session id sent twice must
            // not trap the app (a dictionary built from unique keys would).
            let incoming = Self.unique(sessions)
            var byId = Dictionary(state.sessions.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            for session in incoming { byId[session.id] = session }
            let known = Self.unique(state.sessions).map(\.id)
            let knownSet = Set(known)
            state.sessions = known.compactMap { byId[$0] } + incoming.filter { !knownSet.contains($0.id) }
            state.seq = seq
            state.stateAt = at
        case .remove(let seq, let ids, let at):
            state.sessions.removeAll { ids.contains($0.id) }
            state.seq = seq
            state.stateAt = at
        case .replace(let sessions, let at):
            state.sessions = Self.unique(sessions)
            if let at { state.stateAt = at }
            states[sourceId] = state
            now = clock()
            adoptNewRows()
            consumeWhatIsRead()
            return
        case .condition(let condition, let at):
            state.condition = condition
            if let at { state.stateAt = at }
            switch condition {
            case .live, .readingFiles, .limited, .connecting:
                state.reachable = true
                state.unreachableSince = nil
            case .unreachable, .keyRefused, .hostKeyChanged:
                if state.reachable { state.unreachableSince = clock() }
                state.reachable = false
            }
            states[sourceId] = state
            now = clock()
            return
        }
        state.reachable = true
        state.unreachableSince = nil
        states[sourceId] = state
        now = clock()
        adoptNewRows()
        consumeWhatIsRead()
    }

    /// One session per id, the last word winning, in the order of first appearance.
    nonisolated static func unique(_ sessions: [LightSession]) -> [LightSession] {
        var last: [String: LightSession] = [:]
        var order: [String] = []
        for session in sessions {
            if last[session.id] == nil { order.append(session.id) }
            last[session.id] = session
        }
        return order.compactMap { last[$0] }
    }

    /// New projects go to the end of the person's order, in the order they appear (D23).
    private func adoptNewRows() {
        let keys = sources.flatMap { states[$0.id]?.sessions ?? [] }.map(\.projectKey)
        var unique: [String] = []
        for key in keys where !unique.contains(key) { unique.append(key) }
        let adopted = RowOrder.adopting(unique, into: prefs.order)
        if adopted != prefs.order { update { $0.order = adopted } }
        giveWayToRealRows()
    }

    /// The demo gives way to the first real row, as it does to the first real
    /// machine. Tried from an empty column while the machines had not answered
    /// yet, it stayed on top of them once they did, its Allow and Deny among the
    /// real ones (25 October 2026). The demo's own machines pass for a Mac and
    /// nodes, so they are told apart by their type. After the rows are taken in:
    /// the rebuild cancels the task that brought them.
    private func giveWayToRealRows() {
        guard demoEnabled,
              sources.contains(where: { !($0 is DemoLightsSource) && !(states[$0.id]?.sessions.isEmpty ?? true) })
        else { return }
        Task { @MainActor [weak self] in self?.setDemoEnabled(false) }
    }

    /// Pull to refresh: every source again.
    /// Pull-to-refresh: every machine looks now, then the column is read again.
    /// Reading the rows already held would end the gesture on what was there.
    func refresh() async {
        for source in sources {
            await source.lookNow()
            await load(source)
        }
        now = clock()
    }

    // MARK: - What the views read

    var allSessions: [LightSession] {
        let all = sources.flatMap { states[$0.id]?.sessions ?? [] }
        guard all.contains(where: { $0.relayedFrom != nil }) else { return all }
        var nodes: Set<String> = []
        var names: Set<String> = []
        for case let machine as MachineSource in sources where machine.kind == .node {
            nodes.insert(machine.id)
            names.formUnion(RelayedRows.names(machineName: machine.machine.name, sourceName: machine.helloName,
                                              host: machine.machine.host))
        }
        return RelayedRows.visible(all, directNodeSources: nodes, directNodeNames: names)
    }

    /// The machine a row is on, by name: the node's for a row a Mac relays.
    func machineName(for session: LightSession) -> String {
        session.relayedFrom ?? machineName(for: session.sourceId)
    }

    var rendering: LightsRendering {
        LightLayout.render(allSessions, options: prefs.layoutOptions, now: now)
    }

    var sourceStatuses: [SourceStatus] {
        sources.map { source in
            let state = states[source.id] ?? SourceState()
            return SourceStatus(sourceId: source.id, name: source.displayName, stateAt: state.stateAt,
                                reachable: state.reachable, unreachableSince: state.unreachableSince,
                                condition: state.condition)
        }
    }

    var issues: [SourceIssue] {
        let bonjour = SourceHealth.localNetworkIssue(denied: MacBrowser.shared.permission == .denied,
                                                     macPaired: machines.contains(where: \.isMac), nothingPaired: machines.isEmpty)
        return SourceHealth.issues(sourceStatuses, now: now) + pushIssues + (bonjour.map { [$0] } ?? [])
    }

    /// What the strip says about notifications and about time away: never
    /// silence when the relay fails (§2.8), and «While you were away» once.
    var pushIssues: [SourceIssue] {
        let enabled = PushRegistrar.shared.settings.enabled
        let verified = enabled ? PushVault.shared().seen().guardian.last : [:]
        var out: [SourceIssue] = []
        for source in sources {
            guard let machine = source as? MachineSource else { continue }
            if let issue = SourceHealth.pushIssue(sourceId: machine.id, name: machine.displayName, relay: machine.relayHealth,
                                                  enabled: enabled, lastVerified: verified[machine.id]?.at, now: now) { out.append(issue) }
            if let line = awayLines[machine.id], now.timeIntervalSince(line.at) < Self.awayShownFor {
                out.append(SourceIssue(sourceId: machine.id, kind: .away, text: "\(machine.displayName) · \(line.text)"))
            }
        }
        return out
    }

    /// How long «While you were away» stays in the strip.
    static let awayShownFor: TimeInterval = 120
    @ObservationIgnored private var awayLines: [String: (text: String, at: Date)] = [:]
    /// How often the app in front tells its machines so (presence, Q5): well
    /// inside `PushPlanner.presenceWindow`.
    static let presenceEvery: TimeInterval = 20
    @ObservationIgnored private var presenceTask: Task<Void, Never>?

    var dimmedSources: Set<String> { SourceHealth.dimmed(sourceStatuses, now: now) }

    /// What waits, counted on the rows the filter can show: a hidden row lights its
    /// own line, and is not counted twice.
    var countLine: String? {
        RowText.countLine(allSessions.filter { !prefs.hidden.contains($0.projectKey) })
    }

    /// The same count as a headline and the line under it.
    var summary: WaitingSummary {
        WaitingSummary.of(allSessions.filter { !prefs.hidden.contains($0.projectKey) })
    }

    /// What needs the person, in the column's order (the jump's queue; the column never moves).
    var needingYou: [LightSession] {
        WaitingQueue.needingYou(rows: rendering.rows,
                                hidden: allSessions.filter { prefs.hidden.contains($0.projectKey) })
    }

    /// Whether a waiting permission can be answered from here: the source lets the
    /// phone into the session's terminal (a Mac with actions off does not, Q17).
    func canAnswer(_ session: LightSession) -> Bool {
        session.status == .awaiting && session.pendingAsk != nil && terminalAvailability(for: session) == .available
            && source(id: session.sourceId)?.canAnswerFromList(session) != false
    }

    /// Allow or Deny from the list, as the Mac panel's row does: the dialog's own keys,
    /// sent through the session's terminal, which is then given back.
    ///
    /// On a machine this is a short tmux attach behind Face ID: the keys, then the
    /// terminal given back, in that order (`NodeTerminalTransport` keeps it).
    func answer(_ sessionId: String, _ answer: PermissionAnswer, confirmed: Bool = false) {
        guard let session = session(sessionId), canAnswer(session),
              let source = source(id: session.sourceId) else { return }
        // A command that destroys asks twice, wherever its Allow was pressed.
        if answer == .yes, !confirmed, let ask = session.pendingAsk, let impact = AskImpact.warning(for: ask) {
            pendingAllow = PendingAllow(sessionId: sessionId, ask: ask, impact: impact)
            return
        }
        guard let transport = source.makeTerminal(for: sessionId) else { return }
        transport.open(cols: 80, rows: 24)
        transport.send(answer.bytes)
        transport.close()
        Task { [weak self] in await self?.load(source) }
    }

    var allowance: AllowanceLine? {
        guard let world else { return nil }
        return AllowanceLine(account: DemoTimeline.account, percent: DemoTimeline.allowanceUsed,
                             resetsAt: world.start.addingTimeInterval(Double(DemoTimeline.allowanceResetMinutes) * 60))
    }

    var isDemo: Bool { demoEnabled }

    /// Why a Mac's own sessions are missing from the column: a Mac serves the
    /// phone once it is paired from LampBoard for Mac 2.4 (W5), so a person whose
    /// machines are all nodes sees none of the Mac's and should be told, once, at
    /// the foot. Never in the demo, never before the first answer, never once a Mac answers.
    var macNote: String? {
        guard !demoEnabled, !sources.isEmpty, !sources.contains(where: { $0.kind == .mac }),
              !states.values.contains(where: { $0.condition == .connecting })
        else { return nil }
        return Self.macNoteText
    }

    static let macNoteText = "Sessions on your Mac are not here: pair it with LampBoard for Mac 2.4 or later, in Settings › Machines › Pair a Mac."

    func source(id: String) -> (any LightsSource)? { sources.first { $0.id == id } }

    func session(_ id: String) -> LightSession? { allSessions.first { $0.id == id } }

    func row(containing sessionId: String) -> LightRow? {
        let rendering = rendering
        return (rendering.rows + (rendering.resting?.rows ?? [])).first { row in row.sessions.contains { $0.id == sessionId } }
    }

    func machineName(for sourceId: String) -> String {
        source(id: sourceId)?.displayName ?? sourceId
    }

    /// Whether the session's Mac said its switch is off (Q17). Read by the
    /// terminal's body instead of `terminalAvailability`, which follows every
    /// change of the source's state: re-drawn each time, the terminal's menus
    /// lost their items under a tap.
    func terminalIsOffOnThisMac(_ session: LightSession) -> Bool {
        (source(id: session.sourceId) as? MachineSource)?.macSwitchOff ?? false
    }

    func terminalAvailability(for session: LightSession) -> TerminalAvailability {
        if dimmedSources.contains(session.sourceId) { return .unavailable }
        return source(id: session.sourceId)?.terminalAvailability(for: session) ?? .unavailable
    }

    func action(for row: LightRow) -> TapAction {
        TapRoute.action(for: row, terminal: row.count > 1 ? .unavailable : terminalAvailability(for: row.primary))
    }

    func destination(for session: LightSession) -> Destination {
        TapRoute.destination(for: session, terminal: terminalAvailability(for: session))
    }

    func isMuted(_ key: String) -> Bool { prefs.muted.contains(key) }
    func isCalm(_ key: String) -> Bool { prefs.calm.contains(key) }
    func isFocused(_ key: String) -> Bool { prefs.focus == key }

    // MARK: - What the person does

    func toggleBlock(_ key: String) {
        if expanded.contains(key) { expanded.remove(key) } else { expanded.insert(key) }
    }

    /// A reading view appeared or went away; while one is open with the app active,
    /// what it shows is read (D172).
    func readingAppeared(_ sessionId: String, active: Bool) {
        reading[sessionId, default: 0] += 1
        if active, session(sessionId)?.status == .ready { markSeen([sessionId]) }
    }

    func readingDisappeared(_ sessionId: String) {
        let count = (reading[sessionId] ?? 1) - 1
        reading[sessionId] = count > 0 ? count : nil
    }

    /// Whether any window is in the foreground, as the scene delegates last said.
    var isAppActive: Bool { !activeScenes.isEmpty }

    /// A window came to the foreground or left it.
    func scene(_ id: ObjectIdentifier, isActive: Bool) {
        if isActive {
            activeScenes.insert(id)
            consumeWhatIsRead()
        } else {
            activeScenes.remove(id)
        }
        presenceChanged()
    }

    /// While a window is in front, every machine hears so every
    /// `presenceEvery` seconds, with the session being read when there is one;
    /// when none is, the beats stop and the machines' alerts flow again.
    private func presenceChanged() {
        guard isAppActive, !demoEnabled else {
            presenceTask?.cancel()
            presenceTask = nil
            return
        }
        guard presenceTask == nil else { return }
        presenceTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isAppActive else { return }
                self.beat()
                try? await Task.sleep(nanoseconds: UInt64(Self.presenceEvery * 1_000_000_000))
            }
        }
    }

    private func beat() {
        let session = reading.keys.sorted().first
        for source in sources where source is MachineSource {
            Task { try? await source.send(.presence(sessionId: session)) }
        }
        for case let machine as MachineSource in sources {
            if let line = machine.takeAway() { awayLines[machine.id] = (line, now) }
        }
        PushRegistrar.shared.registerEverywhere()
        var rows: [String: [String]] = [:]
        for case let machine as MachineSource in sources {
            rows[machine.id] = (states[machine.id]?.sessions ?? []).map(\.status.rawValue)
        }
        LiveActivityKeeper.shared.record(rows: rows, names: [:], at: Date())
    }

    /// «Don't alert me» from a notification: that row, on its machine.
    func silence(session sessionId: String, sourceId: String) {
        if let key = session(sessionId)?.projectKey, !prefs.muted.contains(key) {
            update { $0.muted.insert(key) }
        }
        guard let machine = source(id: sourceId) as? MachineSource else { return }
        Task { await machine.silence(session: sessionId) }
    }

    private func consumeWhatIsRead() {
        guard isAppActive else { return }
        let open = reading.keys.filter { id in session(id)?.status == .ready }
        if !open.isEmpty { markSeen(Array(open)) }
    }

    func markSeen(_ ids: [String]) {
        command(.markSeen(ids), for: ids)
    }

    func markUnread(_ id: String) {
        command(.markUnread(id), for: [id])
    }

    func rename(_ key: String, to name: String?) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        update { prefs in
            if let trimmed, !trimmed.isEmpty { prefs.names[key] = String(trimmed.prefix(80)) } else { prefs.names[key] = nil }
        }
        send(.rename(projectKey: key, name: prefs.names[key]), toSourceOf: key)
    }

    func setHidden(_ key: String, _ hidden: Bool) {
        update { prefs in if hidden { prefs.hidden.insert(key) } else { prefs.hidden.remove(key) } }
        send(.hide(projectKey: key, hidden: hidden), toSourceOf: key)
    }

    func showAllHidden() {
        let keys = prefs.hidden
        update { $0.hidden.removeAll() }
        for key in keys { send(.hide(projectKey: key, hidden: false), toSourceOf: key) }
    }

    func toggleMuted(_ key: String) {
        let muted = !prefs.muted.contains(key)
        update { prefs in if muted { prefs.muted.insert(key) } else { prefs.muted.remove(key) } }
        send(.mute(projectKey: key, muted: muted), toSourceOf: key)
    }

    func toggleCalm(_ key: String) {
        let calm = !prefs.calm.contains(key)
        update { prefs in if calm { prefs.calm.insert(key) } else { prefs.calm.remove(key) } }
        send(.calmBlink(projectKey: key, calm: calm), toSourceOf: key)
    }

    /// Rows dragged in Edit mode (`onMove` over the column's visible rows).
    func moveRows(from offsets: IndexSet, to destination: Int) {
        let visible = rendering.rows.map(\.id)
        setOrder(RowOrder.moving(offsets: offsets, to: destination, in: prefs.order, visible: visible))
    }

    func toggleFocus(_ key: String) {
        let focus: String? = prefs.focus == key ? nil : key
        update { $0.focus = focus }
        for source in sources { Task { try? await source.send(.focus(projectKey: focus)) } }
    }

    func move(_ key: String, by offset: Int) {
        let visible = rendering.rows.map(\.id)
        setOrder(RowOrder.moving(key, by: offset, in: prefs.order, visible: visible))
    }

    func setOrder(_ order: [String]) {
        update { $0.order = order }
        for source in sources {
            let mine = order.filter { $0.hasPrefix(source.id + ":") }
            Task { try? await source.send(.order(mine)) }
        }
    }

    func setOnlyWaiting(_ on: Bool) { update { $0.onlyWaiting = on } }
    func setShowsResting(_ on: Bool) { update { $0.showsResting = on } }
    func setGroupByMachine(_ on: Bool) { update { $0.groupByMachine = on } }

    func setDemoEnabled(_ on: Bool) {
        guard on != demoEnabled else { return }
        demoEnabled = on
        preferences.save(demoEnabled: on)
        rebuildSources()
    }

    /// A machine with its confirmed host key. The demo gives way to the first real one.
    func addMachine(_ machine: Machine) {
        machines.append(machine)
        preferences.save(machines: machines)
        if demoEnabled {
            demoEnabled = false
            preferences.save(demoEnabled: false)
        }
        rebuildSources()
    }

    /// A Mac paired from its QR code: a new machine, or the same Mac (by its
    /// host key) at its new addresses and with its new device id.
    func addOrReplaceMachine(_ machine: Machine) {
        if machines.contains(where: { $0.id == machine.id }) {
            updateMachine(machine)
        } else {
            addMachine(machine)
        }
    }

    /// A `lampboard://pair?…` link opened (the Camera app reading the Mac's QR
    /// code, or a scan): the pairing sheet shows it.
    var pendingPairing: MacPairingInvitation?

    /// The same machine with other addresses (Settings › Machines › Edit Addresses).
    func updateMachine(_ machine: Machine) {
        guard let index = machines.firstIndex(where: { $0.id == machine.id }) else { return }
        machines[index] = machine
        preferences.save(machines: machines)
        rebuildSources()
    }

    func removeMachines(at offsets: IndexSet) {
        for index in offsets where machines.indices.contains(index) {
            PushRegistrar.shared.forget(sourceId: MachineSource.sourceId(for: machines[index]))
        }
        machines = machines.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        preferences.save(machines: machines)
        rebuildSources()
    }

    func removeMachine(_ id: UUID) {
        guard let index = machines.firstIndex(where: { $0.id == id }) else { return }
        removeMachines(at: IndexSet(integer: index))
    }

    /// How a paired machine stands, for its screen in Settings.
    func condition(of machine: Machine) -> MachineCondition? {
        states[MachineSource.sourceId(for: machine)]?.condition
    }

    func stateAt(of machine: Machine) -> Date? {
        states[MachineSource.sourceId(for: machine)]?.stateAt
    }

    func sessionCount(of machine: Machine) -> Int {
        states[MachineSource.sourceId(for: machine)]?.sessions.count ?? 0
    }

    /// Try again on a machine's screen: it looks now, and starts over if it was
    /// waiting for the person (Face ID refused, its key not authorised yet).
    func retry(_ machine: Machine) {
        source(id: MachineSource.sourceId(for: machine))?.wake()
    }

    /// Back in front: every machine looks now, rather than at its next tick.
    func cameToForeground() {
        for source in sources { source.wake() }
        now = clock()
        // The badge counts what waits now, not what waited when the app left.
        Task { [weak self] in await self?.loadInbox() }
    }

    func transcript(_ sessionId: String, last: Int = 12) async throws -> TranscriptSlice {
        guard let session = session(sessionId), let source = source(id: session.sourceId) else {
            throw LightsSourceError.unknownSession(sessionId)
        }
        return try await source.transcript(sessionId, last: last)
    }

    func makeTerminal(for sessionId: String) -> TerminalTransport? {
        guard let session = session(sessionId), terminalAvailability(for: session) == .available else { return nil }
        return source(id: session.sourceId)?.makeTerminal(for: sessionId)
    }

    // MARK: - Plumbing

    private func update(_ change: (inout RowPrefs) -> Void) {
        var copy = prefs
        change(&copy)
        guard copy != prefs else { return }
        prefs = copy
        preferences.save(copy, demo: demoEnabled)
    }

    private func send(_ command: LightsCommand, toSourceOf key: String) {
        guard let source = sources.first(where: { key.hasPrefix($0.id + ":") }) else { return }
        Task { try? await source.send(command) }
    }

    /// A command that changes a session's state: sent, then that source read again,
    /// so the row changes at once rather than at the next event.
    private func command(_ command: LightsCommand, for ids: [String]) {
        let sourceIds = Set(ids.compactMap { session($0)?.sourceId })
        for source in sources where sourceIds.contains(source.id) {
            Task { [weak self] in
                try? await source.send(command)
                await self?.load(source)
            }
        }
    }
}
