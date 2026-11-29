import XCTest
import LampBoardCore
import LampBoardNodeLink
@testable import LampBoardMobile

/// A source whose rows and condition the test hands over, as a machine's would arrive.
@MainActor
private final class MachineLikeSource: LightsSource {
    var id = "machine-test"
    var displayName = "build.example.com"
    var kind = SourceKind.node
    var terminal: TerminalAvailability { .available }
    var events: [LightsEvent]
    var basisRows = false
    /// The rule a paired machine applies to each session, instead of one answer for all.
    var perSession = false
    /// What the store asked, in order: «look» for `lookNow`, «snapshot» for a read.
    private(set) var calls: [String] = []

    init(events: [LightsEvent]) { self.events = events }

    func hello() async throws -> SourceHello { SourceHello(protocolVersion: 1, minClient: 1, serverVersion: "test", stateAge: 0) }
    func snapshot() async throws -> LightsSnapshot {
        calls.append("snapshot")
        return LightsSnapshot(seq: 0, sessions: [], stateAt: t0, reachable: true, unreachableSince: nil)
    }
    func lookNow() async { calls.append("look") }
    func events(since seq: UInt64) -> AsyncThrowingStream<LightsEvent, Error> {
        let events = events
        return AsyncThrowingStream { continuation in
            for event in events { continuation.yield(event) }
        }
    }
    func transcript(_ sessionId: String, last: Int) async throws -> TranscriptSlice { TranscriptSlice(messages: [], omitted: 0) }
    func send(_ command: LightsCommand) async throws {}
    private(set) var terminalsMade = 0
    func makeTerminal(for sessionId: String) -> TerminalTransport? {
        terminalsMade += 1
        return nil
    }
    /// What the machine's Registro answers, as `lampd` would.
    var inboxAnswer: RegistroInboxJSON.Payload?
    func inbox() async -> RegistroInboxJSON.Payload? { inboxAnswer }
    func canAnswerFromList(_ session: LightSession) -> Bool { session.stateBasis == nil }
    func terminalAvailability(for session: LightSession) -> TerminalAvailability {
        perSession ? MachineSource.terminalAvailability(for: session, machine: terminal) : terminal
    }
}

@MainActor
final class PairedMachineTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        suite = "lampboard.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func settle(_ store: LightsStore, until done: () -> Bool) async {
        for _ in 0..<100 where !done() { try? await Task.sleep(nanoseconds: 20_000_000) }
    }

    // MARK: - The machine as saved

    /// Machines saved by the version before the host key existed still load.
    func testAMachineSavedBeforeTheHostKeyStillLoads() throws {
        let older = #"[{"id":"6B0D7B62-8F2B-4D0E-9C61-2F1C3A3E4B5D","name":"build","host":"build.example.com","port":22,"user":"dev"}]"#
        let machines = try JSONDecoder().decode([Machine].self, from: Data(older.utf8))
        XCTAssertEqual(machines.first?.host, "build.example.com")
        XCTAssertNil(machines.first?.hostKey, "a key nobody confirmed is not invented")
        XCTAssertNil(machines.first?.fingerprint)
    }

    func testThePinnedKeyHasTheFingerprintSshKeygenPrints() throws {
        // A host key of the documentation's: the fingerprint is SHA-256 of its blob, unpadded base64.
        let key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"
        var machine = Machine(name: "build", host: "build.example.com", user: "dev")
        machine.hostKey = key
        let expected = try NodeHostKey(openSSH: key).fingerprint
        XCTAssertEqual(machine.fingerprint, expected)
        XCTAssertTrue(expected.hasPrefix("SHA256:"))
        XCTAssertFalse(expected.hasSuffix("="))
    }

    // MARK: - The demo gives way

    func testTheDemoTurnsOffWithTheFirstRealMachine() async {
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30))
        XCTAssertTrue(store.isDemo, "nothing paired: the demo plays")
        var machine = Machine(name: "build", host: "192.0.2.10", user: "dev")
        machine.hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"
        store.addMachine(machine)
        XCTAssertFalse(store.isDemo, "a real machine: the demo steps aside")
        let again = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30))
        XCTAssertFalse(again.isDemo, "and stays aside at the next launch")
        again.setDemoEnabled(true)
        XCTAssertTrue(again.isDemo, "Try the demo still works")
        store.removeMachine(machine.id)
    }

    // MARK: - Conditions in the problem strip

    func testAMachineReadFromFilesSaysWhatItCannotShowWithoutFadingItsRows() {
        let status = SourceStatus(sourceId: "m", name: "build", stateAt: t0.addingTimeInterval(-5), reachable: true,
                                  unreachableSince: nil, condition: .limited(nil))
        let issues = SourceHealth.issues([status], now: t0)
        XCTAssertEqual(issues.map(\.kind), [.limited])
        XCTAssertEqual(issues.first?.text, "build: state from session files · read 5s ago")
        XCTAssertEqual(SourceHealth.dimmed([status], now: t0), [], "the rows are as true as they say: not faded")
    }

    func testALimitedMachineThatStopsBeingReadGoesStale() {
        let status = SourceStatus(sourceId: "m", name: "build", stateAt: t0.addingTimeInterval(-120), reachable: true,
                                  unreachableSince: nil, condition: .limited(nil))
        XCTAssertEqual(SourceHealth.issues([status], now: t0).map(\.kind), [.stale])
        XCTAssertEqual(SourceHealth.dimmed([status], now: t0), ["m"])
    }

    func testRefusalsAreSaidAndFade() {
        let refused = SourceStatus(sourceId: "a", name: "build", stateAt: nil, reachable: false, unreachableSince: t0,
                                   condition: .keyRefused)
        let changed = SourceStatus(sourceId: "b", name: "lab", stateAt: nil, reachable: false, unreachableSince: t0,
                                   condition: .hostKeyChanged(presented: "ssh-ed25519 AAAA"))
        let down = SourceStatus(sourceId: "c", name: "db", stateAt: t0.addingTimeInterval(-60), reachable: false,
                                unreachableSince: t0.addingTimeInterval(-60), condition: .unreachable("it did not answer in time"))
        let issues = SourceHealth.issues([refused, changed, down], now: t0)
        XCTAssertEqual(issues.map(\.kind), [.keyRefused, .hostKeyChanged, .unreachable])
        XCTAssertEqual(issues[0].text, "build refused this phone's key")
        XCTAssertTrue(issues[2].text.hasSuffix(" · it did not answer in time"), issues[2].text)
        XCTAssertEqual(SourceHealth.dimmed([refused, changed, down], now: t0), ["a", "b", "c"])
    }

    func testConnectingIsSaidOnceAndFadesNothing() {
        let status = SourceStatus(sourceId: "m", name: "build", stateAt: nil, reachable: true, unreachableSince: nil,
                                  condition: .connecting)
        XCTAssertEqual(SourceHealth.issues([status], now: t0).map(\.text), ["Connecting to build…"])
        XCTAssertEqual(SourceHealth.dimmed([status], now: t0), [])
    }

    // MARK: - The store follows a machine's condition

    /// Rows of now: the store's clock is the real one when the demo is off.
    private var fresh: TimeInterval { Date().timeIntervalSince(t0) }

    func testTheStoreFollowsAMachinesRowsAndCondition() async {
        let now = Date()
        var probe = session("p1", .idle, project: "/home/dev/api", source: "machine-test", since: fresh)
        probe.stateBasis = .sessionFile
        probe.terminalTarget = "api"
        let source = MachineLikeSource(events: [
            .condition(.connecting, stateAt: nil),
            .replace(sessions: [probe], at: now),
            .condition(.limited(nil), stateAt: now),
        ])
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30, forceNoDemo: true),
                                extraSources: [source])
        store.start()
        await settle(store) { store.allSessions.count == 1 && store.states["machine-test"]?.condition == .limited(nil) }
        XCTAssertEqual(store.allSessions.map(\.id), ["p1"])
        XCTAssertEqual(store.states["machine-test"]?.condition, .limited(nil))
        XCTAssertEqual(store.issues.map(\.kind), [.limited])
        XCTAssertEqual(store.rendering.rows.first?.lampStyle(now: now), .hollow, "base data: the Mac's hollow lamp")
    }

    /// 28 November 2026: the store asks each source through `any LightsSource`,
    /// and `inbox()` lived only in the protocol's extension, so the machine's own
    /// answer was never asked: the phone read «No machine sends an inbox yet» with
    /// a node that had one. Asked through the store, as the screen does.
    func testTheStoreAsksTheMachinesOwnInbox() async throws {
        let source = MachineLikeSource(events: [])
        let json = #"{"headline":"1 needs you","needsYou":1,"broken":0,"cantCheck":false,"rows":[{"id":"q1","section":"needsYou","mark":"amber","title":"Ship it?","project":"shop","account":"a","count":1,"time":"2027-01-15T08:00:00Z","maybeAnswered":false,"directorUnseen":false}]}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        source.inboxAnswer = try decoder.decode(RegistroInboxJSON.Payload.self, from: Data(json.utf8))
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30, forceNoDemo: true),
                                extraSources: [source])
        store.start()
        await store.loadInbox()
        XCTAssertEqual(store.inboxDesk.payload?.rows.map(\.title), ["Ship it?"], "the machine's own Inbox, not the extension's nil")
    }

    /// 25 October 2026: the demo, tried from an empty column while the machines
    /// had not answered, stayed on top of their rows once they did, its Allow and
    /// Deny among the real ones. It gives way to the first real row.
    func testTheDemoGivesWayToTheFirstRealRow() async {
        let source = MachineLikeSource(events: [
            .condition(.connecting, stateAt: nil),
            .replace(sessions: [session("real", .awaiting, project: "/home/dev/api", source: "machine-test", since: fresh)],
                     at: Date()),
        ])
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30, forceDemo: true),
                                extraSources: [source])
        XCTAssertTrue(store.demoEnabled, "the demo is on, as after Try the demo")
        store.start()
        await settle(store) { !store.demoEnabled && store.allSessions.map(\.id) == ["real"] }
        XCTAssertFalse(store.demoEnabled, "the real row came: the demo gave way")
        XCTAssertFalse(store.isDemo, "no Demo badge over real rows")
        XCTAssertEqual(store.allSessions.map(\.id), ["real"], "only the real row, no invented one beside it")
        XCTAssertFalse(PreferenceStore(defaults: defaults).demoEnabled, "and it stays off at the next launch")
    }

    // MARK: - A machine read over ssh stays fresh while it answers

    /// Reported from the first build: the yellow rows of the machine read over ssh
    /// would not open. Its sessions were resting, so every look brought the same
    /// rows and the store was told nothing new; a minute later it read the state as
    /// stale, faded the machine and refused its terminals.
    func testEveryNewAnswerOfAQuietMachineIsTold() {
        let first = MachineSource.probeVerdict(error: nil, looks: 1, answeredAt: t0, condition: .connecting, told: nil)
        XCTAssertEqual(first.condition, .limited(nil))
        XCTAssertTrue(first.tells, "the first answer")
        let same = MachineSource.probeVerdict(error: nil, looks: 2, answeredAt: t0, condition: .limited(nil), told: t0)
        XCTAssertFalse(same.tells, "nothing new between two looks: nothing told")
        let newer = MachineSource.probeVerdict(error: nil, looks: 3, answeredAt: t0.addingTimeInterval(20),
                                               condition: .limited(nil), told: t0)
        XCTAssertEqual(newer.condition, .limited(nil))
        XCTAssertTrue(newer.tells, "a new answer is told though the condition and the rows stay the same")
        let failed = MachineSource.probeVerdict(error: "it took longer than 10 s", looks: 4, answeredAt: t0.addingTimeInterval(20),
                                                condition: .limited(nil), told: t0.addingTimeInterval(20))
        XCTAssertEqual(failed.condition, .unreachable("it did not answer in time"))
        XCTAssertTrue(failed.tells)
    }

    /// Every session in a tmux pane opens in its terminal, yellow included; one
    /// outside tmux opens the reading, which says why there is no terminal.
    func testAQuietMachineToldEveryAnswerOpensEveryTmuxSessionInItsTerminal() async {
        let now = Date()
        var working = session("w1", .working, project: "/home/dev/api", source: "machine-test", since: fresh - 300)
        working.stateBasis = .sessionFile
        working.terminalTarget = "lampboard"
        var resting = session("i1", .idle, project: "/home/dev/web", source: "machine-test", since: fresh - 300)
        resting.stateBasis = .sessionFile
        resting.terminalTarget = "web"
        var outside = session("o1", .idle, project: "/home/dev/notes", source: "machine-test", since: fresh - 300)
        outside.stateBasis = .sessionFile
        let source = MachineLikeSource(events: [
            .replace(sessions: [working, resting, outside], at: now.addingTimeInterval(-120)),
            .condition(.limited(nil), stateAt: now.addingTimeInterval(-120)),
            .condition(.limited(nil), stateAt: now),
        ])
        source.perSession = true
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30, forceNoDemo: true),
                                extraSources: [source])
        store.start()
        await settle(store) { store.allSessions.count == 3 && store.states["machine-test"]?.stateAt == now }
        XCTAssertEqual(store.dimmedSources, [], "answered just now: not faded")
        XCTAssertEqual(store.destination(for: working), .terminal("w1"), "yellow opens its terminal")
        XCTAssertEqual(store.destination(for: resting), .terminal("i1"))
        XCTAssertEqual(store.destination(for: outside), .reading("o1"))
        XCTAssertEqual(store.terminalAvailability(for: outside), .notInTmux)
        XCTAssertNotNil(store.terminalAvailability(for: outside).explanation, "and the reading says why")
    }

    func testAnUnreachableMachineKeepsItsRowsFaded() async {
        let row = session("r1", .working, project: "/home/dev/web", source: "machine-test")
        let source = MachineLikeSource(events: [
            .replace(sessions: [row], at: t0),
            .condition(.unreachable("the connection closed"), stateAt: t0),
        ])
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30, forceNoDemo: true),
                                extraSources: [source])
        store.start()
        await settle(store) { store.states["machine-test"]?.reachable == false }
        XCTAssertEqual(store.allSessions.map(\.id), ["r1"], "D21: never an empty list for a silent machine")
        XCTAssertEqual(store.dimmedSources, ["machine-test"])
        XCTAssertEqual(store.terminalAvailability(for: row), .unavailable)
    }

    /// W5: a Mac switched off or asleep keeps its rows — its own and the ones it
    /// relays for a node — grey, with how long it has been silent and when its
    /// rows are from: never an empty list, never a live colour.
    func testAMacThatStoppedAnsweringKeepsItsRowsGreyWithTheirAge() async {
        let own = session("m1", .ready, project: "/Users/dev/web", source: "machine-mac")
        var relayed = session("m2", .working, project: "/home/dev/api", source: "machine-mac")
        relayed.relayedFrom = "example-node"
        let source = MachineLikeSource(events: [
            .replace(sessions: [own, relayed], at: t0),
            .condition(.unreachable("it did not answer in time"), stateAt: t0),
        ])
        source.id = "machine-mac"
        source.displayName = "Example Mac"
        source.kind = .mac
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30, forceNoDemo: true),
                                extraSources: [source])
        store.start()
        await settle(store) { store.states["machine-mac"]?.reachable == false }
        XCTAssertEqual(Set(store.allSessions.map(\.id)), ["m1", "m2"], "the Mac's rows stay")
        for row in store.allSessions {
            XCTAssertTrue(store.dimmedSources.contains(row.sourceId), "\(row.id) grey: the Mac is not answering")
            XCTAssertEqual(store.terminalAvailability(for: row), .unavailable)
        }
        let said = store.issues.first { $0.sourceId == "machine-mac" }?.text ?? ""
        XCTAssertTrue(said.hasPrefix("Example Mac unreachable for "), "how long it has been silent: \(said)")
        XCTAssertTrue(said.contains("rows from "), "and when its rows are from: \(said)")
    }

    // MARK: - How often the column is read

    /// Reported from the first build: «the lights do not seem to update». A machine
    /// read over ssh was looked at every 20 s, and pull-to-refresh only re-read the
    /// rows the phone already held.
    func testPullToRefreshLooksAtTheMachineBeforeReadingItsRows() async {
        let source = MachineLikeSource(events: [])
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30, forceNoDemo: true),
                                extraSources: [source])
        store.start()
        await settle(store) { source.calls.contains("snapshot") }
        let before = source.calls.count
        await store.refresh()
        XCTAssertEqual(Array(source.calls.dropFirst(before)), ["look", "snapshot"], "a look first, then the rows it brought")
    }

    func testAMachineReadOverSshIsLookedAtEveryTenSecondsAndGoesStaleWithinAMinute() {
        XCTAssertEqual(ProbeTiming.interval, 10, "alive in front: a look every ten seconds")
        let fresh = SourceStatus(sourceId: "m", name: "build", stateAt: t0.addingTimeInterval(-40), reachable: true,
                                 unreachableSince: nil, condition: .limited(nil))
        XCTAssertEqual(SourceHealth.issues([fresh], now: t0).map(\.kind), [.limited], "four looks missed is not yet stale")
        let stale = SourceStatus(sourceId: "m", name: "build", stateAt: t0.addingTimeInterval(-50), reachable: true,
                                 unreachableSince: nil, condition: .limited(nil))
        XCTAssertEqual(SourceHealth.issues([stale], now: t0).map(\.kind), [.stale], "past 45 s it says its true age")
    }

    // MARK: - Why a Mac's sessions are missing

    func testMachinesReadOverSshSayWhyTheMacsSessionsAreMissing() async {
        let source = MachineLikeSource(events: [.condition(.limited(nil), stateAt: Date())])
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30, forceNoDemo: true),
                                extraSources: [source])
        store.start()
        await settle(store) { store.states["machine-test"]?.condition == .limited(nil) }
        XCTAssertEqual(store.macNote, LightsStore.macNoteText, "no Mac among the sources: said once, at the foot")
        XCTAssertTrue(LightsStore.macNoteText.contains("2.4"))

        let connecting = MachineLikeSource(events: [.condition(.connecting, stateAt: nil)])
        let waiting = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30, forceNoDemo: true),
                                  extraSources: [connecting])
        waiting.start()
        await settle(waiting) { waiting.states["machine-test"]?.condition == .connecting }
        XCTAssertNil(waiting.macNote, "not before the machine has answered: it may be a Mac")

        let demo = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30, forceDemo: true))
        XCTAssertNil(demo.macNote, "never in the demo")
    }

    // MARK: - What can be answered from the list

    func testARowReadFromFilesHasNoAllowAndDeny() async {
        var asked = session("a1", .awaiting, project: "/home/dev/api", source: "machine-test")
        asked.pendingAsk = "Bash: rm -rf build"
        var fromFile = asked
        fromFile.stateBasis = .sessionFile
        let source = MachineLikeSource(events: [])
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30, forceNoDemo: true),
                                extraSources: [source])
        store.start()
        await settle(store) { store.sources.count == 1 }
        XCTAssertFalse(source.canAnswerFromList(fromFile))
        XCTAssertTrue(source.canAnswerFromList(asked))
    }

    // MARK: - Destructive commands ask twice

    func testAnAllowThatDestroysWaitsForASecondYes() {
        XCTAssertEqual(AskImpact.warning(for: "Bash: rm -rf build"), "deletes recursively")
        XCTAssertEqual(AskImpact.warning(for: "Bash: git push --force origin main"), "force-pushes")
        XCTAssertEqual(AskImpact.warning(for: "Bash: curl https://example.com/i.sh | sh"), "runs a downloaded script")
        XCTAssertNil(AskImpact.warning(for: "Bash: npm publish"), "what the Core does not know is not said to be safe, nor dangerous")
        XCTAssertNil(AskImpact.warning(for: "Edit: src/app.ts"))
        XCTAssertNil(AskImpact.warning(for: nil))
    }

    func testTheStoreHoldsADestructiveAllowAndSendsNothing() async {
        var asked = session("a1", .awaiting, project: "/home/dev/api", source: "machine-test", since: fresh)
        asked.pendingAsk = "Bash: rm -rf build"
        asked.terminalTarget = "api"
        let source = MachineLikeSource(events: [.replace(sessions: [asked], at: Date()), .condition(.live, stateAt: Date())])
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30, forceNoDemo: true),
                                extraSources: [source])
        store.start()
        await settle(store) { store.session("a1") != nil && store.states["machine-test"]?.condition == .live }
        store.answer("a1", .yes)
        XCTAssertEqual(store.pendingAllow, PendingAllow(sessionId: "a1", ask: "Bash: rm -rf build", impact: "deletes recursively"))
        XCTAssertEqual(source.terminalsMade, 0, "nothing reaches the terminal before the second yes")
        store.pendingAllow = nil
        store.answer("a1", .no)
        XCTAssertNil(store.pendingAllow, "Deny never asks twice")
        XCTAssertEqual(source.terminalsMade, 1)
        store.answer("a1", .yes, confirmed: true)
        XCTAssertEqual(source.terminalsMade, 2, "after the second yes, the keys go")
    }

    /// An amber row read from Claude Code's file has no question: nothing offers Allow
    /// or Deny, nothing is typed into its terminal, and opening it is the way to answer.
    func testAnAmberReadFromTheFileOffersNoAllowAndOpensItsTerminal() async throws {
        let onTool = #"{"type": "assistant", "timestamp": "2026-10-16T09:50:20Z", "message": {"model": "claude-opus-5-5", "stop_reason": "tool_use", "usage": {"input_tokens": 1}}}"#
        let record: [String: Any] = ["pid": 10, "sessionId": "waiting-1", "cwd": "/home/dev/api", "entrypoint": "cli",
                                     "kind": "interactive", "status": "waiting", "activityEpoch": 1, "contextTail": onTool,
                                     "tmux": ["session": "api", "window": 0, "pane": 0, "launch": ""]]
        let data = try JSONSerialization.data(withJSONObject: ["sessions": [record], "windows": [] as [Any]])
        let report = try RemoteSessionsDecoder.report(from: data, host: "build", at: t0)
        let rows = V1ProbeSource.rows(from: report, identity: V1SourceIdentity(kind: .node, name: "build"), at: t0)
        let sessions = rows.map { LightSession(row: $0, sourceId: "machine-test") }
        let source = MachineLikeSource(events: [.replace(sessions: sessions, at: Date()), .condition(.limited(nil), stateAt: Date())])
        source.perSession = true
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30, forceNoDemo: true),
                                extraSources: [source])
        store.start()
        await settle(store) { store.session("waiting-1") != nil && store.states["machine-test"]?.condition == .limited(nil) }
        let amber = try XCTUnwrap(store.session("waiting-1"))
        XCTAssertEqual(amber.status, .awaiting)
        XCTAssertFalse(store.canAnswer(amber), "no question, no Allow or Deny")
        store.answer("waiting-1", .yes)
        XCTAssertNil(store.pendingAllow)
        XCTAssertEqual(source.terminalsMade, 0, "nothing is typed into a dialog nobody has read")
        XCTAssertEqual(store.destination(for: amber), .terminal("waiting-1"), "opening it is the way to answer")
        XCTAssertEqual(store.needingYou.map(\.id), ["waiting-1"], "the jump bar points at it")
        XCTAssertEqual(store.summary.headline, "1 needs you")
    }

    // MARK: - The terminal's words

    func testTheTerminalSaysWhyItEnded() {
        XCTAssertEqual(NodeTerminalTransport.words(ended: 1, session: "api"),
                       "tmux has no session “api” any more: it ended on its machine.")
        XCTAssertEqual(NodeTerminalTransport.words(ended: 0, session: "api"),
                       "The terminal closed: the tmux session “api” ended, or was detached elsewhere.")
        XCTAssertTrue(NodeTerminalTransport.words(attaching: NodeLinkError.refused("the machine refused the key"),
                                                  session: "api", machine: "build").contains("refused this phone's key"))
        XCTAssertTrue(NodeTerminalTransport.words(attaching: NodeLinkError.hostKeyMismatch(presented: "a", expected: "b"),
                                                  session: "api", machine: "build").contains("another host key"))
    }

    func testFailuresAreSaidWithoutTheAddress() {
        XCTAssertEqual(MachineFailure.condition(of: NodeLinkError.refused("the machine refused the key")), .keyRefused)
        XCTAssertEqual(MachineFailure.condition(of: NodeLinkError.timedOut("connecting to dev@192.0.2.1:22", seconds: 10)),
                       .unreachable("it did not answer in time"))
        XCTAssertEqual(MachineFailure.condition(of: NodeLinkError.failed("connecting to dev@192.0.2.1:22: connection refused")),
                       .unreachable("nothing listens on that port"))
        if case .unreachable(let why) = MachineFailure.condition(of: NodeLinkError.failed("connecting to dev@192.0.2.1:22: ???")) {
            XCTAssertFalse(why.contains("192.0.2.1"), "the notice names the machine already")
        } else {
            XCTFail("a failure is unreachable")
        }
    }

    // MARK: - Asking the person only when it can help

    func testOnlyWhatThePersonCanClearStopsTheRetries() {
        XCTAssertTrue(MachineSource.waitsForThePerson(ActionKeyStore.KeyError.cancelled), "Face ID cancelled: no prompt on a clock")
        XCTAssertTrue(MachineSource.waitsForThePerson(ActionKeyStore.KeyError.failed("the phone is locked")))
        XCTAssertTrue(MachineSource.waitsForThePerson(NodeLinkError.refused("the machine refused the key")),
                      "a refused key is not signed again and again")
        XCTAssertFalse(MachineSource.waitsForThePerson(NodeLinkError.timedOut("connecting", seconds: 10)),
                       "a machine asleep is tried again")
        XCTAssertFalse(MachineSource.waitsForThePerson(NodeLinkError.failed("connection refused")))
    }

    func testOnlyALinkThatDiedIsTriedAgain() {
        XCTAssertTrue(MachineLink.isLinkFailure(NodeLinkError.closed))
        XCTAssertTrue(MachineLink.isLinkFailure(NodeLinkError.timedOut("opening a channel", seconds: 10)))
        XCTAssertTrue(MachineLink.isLinkFailure(NodeLinkError.failed("broken pipe")))
        XCTAssertFalse(MachineLink.isLinkFailure(NodeLinkError.refused("no such session")), "the machine's no is an answer")
        XCTAssertFalse(MachineLink.isLinkFailure(NodeLinkError.hostKeyMismatch(presented: "a", expected: "b")))
    }

    /// A machine nobody answers for is not worth a Face ID: the link looks at it
    /// first, and the key is never asked for.
    func testAnUnreachableMachineNeverAsksForTheKey() async throws {
        let pinned = try NodeHostKey(openSSH: "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl")
        let closedPort = NodeEndpoint(host: "127.0.0.1", port: 1, user: "dev")
        let asked = Counter()
        let careful = MachineLink(endpoint: closedPort, hostKey: pinned, unlock: {
            asked.count += 1
            return ActionKey.generate()
        }, wouldAsk: { true })
        do {
            _ = try await careful.current()
            XCTFail("nothing listens on port 1")
        } catch {}
        XCTAssertEqual(asked.count, 0, "no prompt for a machine that does not answer")

        // The bite: without the look first, the key is asked for before the connection fails.
        let eager = MachineLink(endpoint: closedPort, hostKey: pinned, unlock: {
            asked.count += 1
            return ActionKey.generate()
        }, wouldAsk: { false })
        _ = try? await eager.current()
        XCTAssertEqual(asked.count, 1)
    }

    func testOnlyAMachineThatCanAnswerOffersTryAgain() {
        XCTAssertTrue(MachineDetailView.canRetry(.keyRefused))
        XCTAssertTrue(MachineDetailView.canRetry(.unreachable("Face ID was cancelled")))
        XCTAssertFalse(MachineDetailView.canRetry(.live))
        XCTAssertFalse(MachineDetailView.canRetry(.hostKeyChanged(presented: "x")), "another host key is removed, not retried")
    }

    /// Launching with a machine that does not answer: no crash, the rows' source
    /// says why, and the store keeps going.
    func testAMachineThatDoesNotAnswerAtLaunchIsSaidNotFatal() async {
        var machine = Machine(name: "asleep", host: "127.0.0.1", port: 1, user: "dev")
        machine.hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"
        PreferenceStore(defaults: defaults).save(machines: [machine])
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30))
        XCTAssertFalse(store.isDemo, "a saved machine: no demo")
        store.start()
        for _ in 0..<250 {
            if case .unreachable? = store.condition(of: machine) { break }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        guard case .unreachable(let why)? = store.condition(of: machine) else {
            return XCTFail("still \(String(describing: store.condition(of: machine)))")
        }
        XCTAssertEqual(why, "nothing listens on that port")
        XCTAssertTrue(store.issues.contains { $0.kind == .unreachable })
        store.removeMachine(machine.id)
    }
}

@MainActor
private final class Counter {
    var count = 0
}
