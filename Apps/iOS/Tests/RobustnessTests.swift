import XCTest
@testable import LampBoardMobile

/// A source that says what the test tells it to, duplicates included: the network's
/// word is data, and no word of it may trap the app.
@MainActor
private final class ScriptedSource: LightsSource {
    let id = "scripted"
    let displayName = "scripted.example.com"
    let kind = SourceKind.node
    let terminal = TerminalAvailability.available
    var snapshotSessions: [LightSession]
    var events: [LightsEvent]

    init(snapshot: [LightSession], events: [LightsEvent]) {
        self.snapshotSessions = snapshot
        self.events = events
    }

    func hello() async throws -> SourceHello { SourceHello(protocolVersion: 1, minClient: 1, serverVersion: "test", stateAge: 0) }
    func snapshot() async throws -> LightsSnapshot {
        LightsSnapshot(seq: 1, sessions: snapshotSessions, stateAt: Date(), reachable: true, unreachableSince: nil)
    }
    func events(since seq: UInt64) -> AsyncThrowingStream<LightsEvent, Error> {
        let events = events
        return AsyncThrowingStream { continuation in
            for event in events { continuation.yield(event) }
            continuation.finish()
        }
    }
    func transcript(_ sessionId: String, last: Int) async throws -> TranscriptSlice { TranscriptSlice(messages: [], omitted: 0) }
    func send(_ command: LightsCommand) async throws {}
    func makeTerminal(for sessionId: String) -> TerminalTransport? { nil }
}

@MainActor
final class RobustnessTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        suite = "lampboard.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        PreferenceStore(defaults: defaults).save(demoEnabled: false)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func settle(_ store: LightsStore, until done: () -> Bool) async {
        for _ in 0..<100 where !done() { try? await Task.sleep(nanoseconds: 20_000_000) }
    }

    /// The same session id twice in a snapshot and in an event: one row, the last word,
    /// and no trap (a dictionary built from «unique» keys traps on the second).
    func testASessionSentTwiceIsOneSession() async {
        let first = session("dup", .working, source: "scripted")
        var second = first
        second.status = .ready
        let source = ScriptedSource(snapshot: [first, first], events: [
            .upsert(seq: 2, sessions: [first, second], at: Date()),
            .upsert(seq: 3, sessions: [second, session("new", .idle, source: "scripted")], at: Date()),
        ])
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30), extraSources: [source])
        store.start()
        await settle(store) { store.allSessions.count == 2 }
        XCTAssertEqual(store.allSessions.map(\.id), ["dup", "new"])
        XCTAssertEqual(store.session("dup")?.status, .ready)
    }

    /// D172: an answer is read while it is on screen **and** the app is in front. A
    /// reading left open in a backgrounded app consumes nothing, whatever arrives.
    func testAReadingLeftOpenInTheBackgroundConsumesNothing() async {
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30, forceDemo: true))
        store.start()
        await settle(store) { store.allSessions.count >= 10 }
        let scene = ObjectIdentifier(self)
        store.scene(scene, isActive: false)
        store.readingAppeared("demo-docs-0001", active: false)
        await store.refresh()
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(store.session("demo-docs-0001")?.status, .ready, "nobody is looking")

        store.scene(scene, isActive: true)
        await settle(store) { store.session("demo-docs-0001")?.status != .ready }
        XCTAssertEqual(store.session("demo-docs-0001")?.status, .idle, "back in front, on screen: read")
    }

    /// A version that adds a setting must not lose the order and names saved by the one before.
    func testPreferencesFromAnOlderVersionKeepTheOrder() throws {
        let older = #"{"order":["a:~/x","b:~/y"],"names":{"a:~/x":"Payments"},"hidden":[],"muted":[],"calm":[],"conversationOrder":{},"onlyWaiting":false,"showsResting":true}"#
        let prefs = try JSONDecoder().decode(RowPrefs.self, from: Data(older.utf8))
        XCTAssertEqual(prefs.order, ["a:~/x", "b:~/y"])
        XCTAssertEqual(prefs.names["a:~/x"], "Payments")
        XCTAssertTrue(prefs.showsResting)
        XCTAssertFalse(prefs.groupByMachine)
    }

    /// A broken value in one field costs that field, not the rest.
    func testABrokenFieldCostsOnlyItself() throws {
        let broken = #"{"order":["a:~/x"],"hidden":"not a list","focus":7}"#
        let prefs = try JSONDecoder().decode(RowPrefs.self, from: Data(broken.utf8))
        XCTAssertEqual(prefs.order, ["a:~/x"])
        XCTAssertTrue(prefs.hidden.isEmpty)
        XCTAssertNil(prefs.focus)
    }

    /// iPad split view and Slide Over change the width under an open session: it stays open.
    func testAnOpenSessionSurvivesAChangeOfWidth() {
        let router = SceneRouter()
        router.open(.terminal("s1"), compact: false)
        router.carry(compact: true)
        XCTAssertEqual(router.path, [.terminal("s1")])
        router.carry(compact: false)
        XCTAssertEqual(router.selection, .terminal("s1"))
        XCTAssertTrue(router.path.isEmpty)
    }
}
