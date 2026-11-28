import XCTest
import LampBoardCore
@testable import LampBoardMobile

/// The Today tab (D4): every machine's readings as one, with the Inbox and the
/// sessions the phone holds; a machine without readings adds nothing.
@MainActor
final class TodayTabTests: XCTestCase {

    func testTheDemoMachineLeavesItsReadingsAndThePageDrawsThem() async throws {
        let store = LightsStore(defaults: UserDefaults(suiteName: "today.\(UUID())")!,
                                launch: LaunchOptions(frozenAt: 30, forceDemo: true))
        store.start()
        await store.loadToday()
        await store.loadInbox()
        XCTAssertTrue(store.todayLoadedOnce)
        XCTAssertEqual(store.todayReadings?.readings.map(\.kind), ["digest", "episode", "weather"])
        let page = store.todayPage(at: store.clock())
        XCTAssertEqual(page.toRead.map(\.text), [
            "The harbour reopens on Monday", "A bridge closes for a week from Tuesday", "The library extends its hours",
        ])
        XCTAssertEqual(page.listen?.text, "Listen · 12 min")
        XCTAssertEqual(page.weather?.text, "8° rain from 15:00 · 11° at most")
        XCTAssertEqual(page.toReadSource, "from your digest")
        XCTAssertTrue(page.headline.contains("the Inbox has"), "the demo's Inbox is pointed at: \(page.headline)")
    }

    func testAMachineWithoutReadingsAddsNoSection() async {
        let store = LightsStore(defaults: UserDefaults(suiteName: "today.\(UUID())")!,
                                launch: LaunchOptions(frozenAt: 30, forceNoDemo: true), extraSources: [QuietSource()])
        store.start()
        await store.loadToday()
        XCTAssertTrue(store.todayLoadedOnce)
        XCTAssertNil(store.todayReadings, "no machine keeps readings: none, never an error")
        let page = store.todayPage(at: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertTrue(page.toRead.isEmpty)
        XCTAssertNil(page.weather)
        XCTAssertNil(page.listen)
        XCTAssertEqual(page.columnLine, "Nothing to read today")
    }
}

/// A machine with no readings and no Inbox: an older `lampd`, or a Mac.
@MainActor
private final class QuietSource: LightsSource {
    let id = "quiet"
    let displayName = "quiet.example.com"
    let kind = SourceKind.node
    var terminal: TerminalAvailability { .available }

    func hello() async throws -> SourceHello { SourceHello(protocolVersion: 1, minClient: 1, serverVersion: "test", stateAge: 0) }
    func snapshot() async throws -> LightsSnapshot {
        LightsSnapshot(seq: 0, sessions: [], stateAt: Date(timeIntervalSince1970: 1_800_000_000), reachable: true, unreachableSince: nil)
    }
    func events(since seq: UInt64) -> AsyncThrowingStream<LightsEvent, Error> { AsyncThrowingStream { _ in } }
    func transcript(_ sessionId: String, last: Int) async throws -> TranscriptSlice { TranscriptSlice(messages: [], omitted: 0) }
    func send(_ command: LightsCommand) async throws {}
    func makeTerminal(for sessionId: String) -> TerminalTransport? { nil }
}
