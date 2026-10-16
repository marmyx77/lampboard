import XCTest
import LampBoardNodeLink
@testable import LampBoardMobile

/// A source whose rows and condition the test hands over, as a machine's would arrive.
@MainActor
private final class MachineLikeSource: LightsSource {
    let id = "machine-test"
    let displayName = "build.example.com"
    let kind = SourceKind.node
    var terminal: TerminalAvailability { .available }
    var events: [LightsEvent]
    var basisRows = false

    init(events: [LightsEvent]) { self.events = events }

    func hello() async throws -> SourceHello { SourceHello(protocolVersion: 1, minClient: 1, serverVersion: "test", stateAge: 0) }
    func snapshot() async throws -> LightsSnapshot {
        LightsSnapshot(seq: 0, sessions: [], stateAt: t0, reachable: true, unreachableSince: nil)
    }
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
    func canAnswerFromList(_ session: LightSession) -> Bool { session.stateBasis == nil }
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
                                  unreachableSince: nil, condition: .limited)
        let issues = SourceHealth.issues([status], now: t0)
        XCTAssertEqual(issues.map(\.kind), [.limited])
        XCTAssertEqual(issues.first?.text, "build: state from session files · read 5s ago")
        XCTAssertEqual(SourceHealth.dimmed([status], now: t0), [], "the rows are as true as they say: not faded")
    }

    func testALimitedMachineThatStopsBeingReadGoesStale() {
        let status = SourceStatus(sourceId: "m", name: "build", stateAt: t0.addingTimeInterval(-120), reachable: true,
                                  unreachableSince: nil, condition: .limited)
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
            .condition(.limited, stateAt: now),
        ])
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30, forceNoDemo: true),
                                extraSources: [source])
        store.start()
        await settle(store) { store.allSessions.count == 1 && store.states["machine-test"]?.condition == .limited }
        XCTAssertEqual(store.allSessions.map(\.id), ["p1"])
        XCTAssertEqual(store.states["machine-test"]?.condition, .limited)
        XCTAssertEqual(store.issues.map(\.kind), [.limited])
        XCTAssertEqual(store.rendering.rows.first?.lampStyle(now: now), .hollow, "base data: the Mac's hollow lamp")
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
}
