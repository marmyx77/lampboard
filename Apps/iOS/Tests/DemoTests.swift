import XCTest
@testable import LampBoardMobile

/// The demo: invented, complete, and a pure function of time.
final class DemoTests: XCTestCase {

    private func at(_ second: TimeInterval, _ marks: DemoMarks = DemoMarks()) -> [String: LightSession] {
        Dictionary(uniqueKeysWithValues: DemoTimeline.sessions(elapsed: second, start: t0, marks: marks).map { ($0.id, $0) })
    }

    func testItFollowsTheBeatsOfTheMacsScript() {
        XCTAssertEqual(at(0)["demo-docs-0001"]?.status, .idle)
        XCTAssertEqual(at(1)["demo-docs-0001"]?.status, .working)
        XCTAssertEqual(at(6)["demo-docs-0001"]?.status, .ready)
        XCTAssertEqual(at(6)["demo-docs-0001"]?.lastMessage, "The docs build is ready: 42 pages, no broken links.")
        XCTAssertEqual(at(10)["demo-api-00002"]?.status, .working)
        XCTAssertEqual(at(11)["demo-api-00002"]?.status, .awaiting)
        XCTAssertEqual(at(11)["demo-api-00002"]?.pendingAsk, "Bash: npm publish")
        XCTAssertEqual(at(9)["demo-search-05"]?.status, .waiting)
        XCTAssertEqual(at(19)["demo-mobile-04"]?.status, .working)
        XCTAssertEqual(at(20)["demo-mobile-04"]?.status, .failed)
        XCTAssertEqual(at(20)["demo-mobile-04"]?.failureReason, .rateLimit)
    }

    func testAtThirtySecondsEveryStateIsOnScreen() {
        let statuses = Set(at(30).values.map(\.status))
        XCTAssertEqual(statuses, Set(LightStatus.allCases))
    }

    func testTheRowsAPhoneNeedsAreThere() {
        let rendering = LightLayout.render(Array(at(30).values),
                                           options: RowPrefs.demo.layoutOptions, now: t0.addingTimeInterval(30))
        let rows = rendering.rows
        XCTAssertTrue(rows.contains { $0.count == 2 }, "a project of two conversations")
        XCTAssertTrue(rows.contains { $0.unreadBadge == "✉2" })
        XCTAssertTrue(rows.contains { $0.sessions.contains { $0.fileConflict != nil } })
        XCTAssertTrue(rows.contains { $0.primary.cacheMinutes != nil })
        XCTAssertEqual(Set(rows.compactMap { $0.context?.modelInitial }), ["O", "S", "H", "G"])
        XCTAssertEqual(rendering.resting?.rows.map(\.primary.folderName), ["legacy-import"])
        XCTAssertEqual(rendering.hidden?.status, .ready, "the hidden row lights up")
        XCTAssertEqual(rows.map(\.id), Array(DemoTimeline.initialOrder.prefix(7)), "the demo's order, untouched")
    }

    func testReadingAnAnswerRestsIt() {
        var marks = DemoMarks()
        marks.seen["demo-docs-0001"] = 20
        XCTAssertEqual(at(30, marks)["demo-docs-0001"]?.status, .idle)
        marks.unread["demo-docs-0001"] = 25
        XCTAssertEqual(at(30, marks)["demo-docs-0001"]?.status, .ready, "marked unread, green again")
        var early = DemoMarks()
        early.seen["demo-docs-0001"] = 3
        XCTAssertEqual(at(30, early)["demo-docs-0001"]?.status, .ready, "read before it answered: the answer is new")
    }

    func testAnsweringThePermissionPublishes() {
        var marks = DemoMarks()
        marks.answered["demo-api-00002"] = (20, true)
        XCTAssertEqual(at(21, marks)["demo-api-00002"]?.status, .working)
        XCTAssertEqual(at(25, marks)["demo-api-00002"]?.status, .ready)
        XCTAssertEqual(at(25, marks)["demo-api-00002"]?.lastMessage, DemoTimeline.publishAnswer)
        marks.answered["demo-api-00002"] = (20, false)
        XCTAssertEqual(at(21, marks)["demo-api-00002"]?.lastMessage, DemoTimeline.declinedAnswer)
    }

    /// The repository's rule for demo data (D64, «no personal data in public products»),
    /// applied to everything the demo can show.
    func testNothingInTheDemoBelongsToAnybody() {
        let sessions = DemoTimeline.sessions(elapsed: 600, start: t0)
        var text = DemoTimeline.account + DemoMachine.allCases.map(\.displayName).joined()
        for session in sessions {
            XCTAssertTrue(DemoTimeline.inventedProjects.contains(session.folderName), session.project)
            text += session.project + (session.title ?? "") + (session.lastMessage ?? "") + (session.pendingAsk ?? "")
            text += DemoTranscripts.messages(for: session.id, lastMessage: session.lastMessage).map(\.text).joined()
        }
        let domain = DemoTimeline.account.split(separator: "@").last.map(String.init)
        XCTAssertTrue(["example.com", "example.net"].contains(domain ?? ""))
        for marker in ["/Users/", "/home/", "@gmail", "@icloud", "100.64.", "100.1", ".local", ".ts.net"] {
            XCTAssertFalse(text.contains(marker), "the demo contains \(marker)")
        }
        for machine in DemoMachine.allCases where machine.displayName.contains(".") {
            XCTAssertTrue(machine.displayName.hasSuffix(".example.com") || machine.displayName.hasSuffix(".example.net"),
                          machine.displayName)
        }
    }

    func testTranscriptSliceSaysWhatItLeftOut() {
        let messages = DemoTranscripts.messages(for: "demo-docs-0001", lastMessage: nil)
        let slice = DemoTranscripts.slice(messages, last: 12)
        XCTAssertEqual(slice.messages.count, 12)
        XCTAssertEqual(slice.omitted, messages.count - 12)
        XCTAssertGreaterThan(slice.omitted, 0)
    }
}

/// The demo sources, the way the store sees them.
@MainActor
final class DemoSourceTests: XCTestCase {

    func testTheSilentMachineKeepsItsRowsWithTheirAge() async throws {
        let world = DemoWorld(start: t0, frozenElapsed: 30)
        let lab = DemoLightsSource(machine: .lab, world: world)
        let snapshot = try await lab.snapshot()
        XCTAssertFalse(snapshot.reachable)
        XCTAssertFalse(snapshot.sessions.isEmpty, "never an empty list (D21)")
        XCTAssertEqual(snapshot.unreachableSince, t0.addingTimeInterval(-DemoTimeline.labSilentFor))
        do {
            _ = try await lab.hello()
            XCTFail("a silent machine does not say hello")
        } catch {}
    }

    func testOnlyTheNodeOffersATerminal() {
        let world = DemoWorld(start: t0, frozenElapsed: 30)
        XCTAssertNotNil(DemoLightsSource(machine: .build, world: world).makeTerminal(for: "demo-api-00002"))
        XCTAssertNil(DemoLightsSource(machine: .mac, world: world).makeTerminal(for: "demo-docs-0001"), "Q17: off on the Mac")
        XCTAssertNil(DemoLightsSource(machine: .lab, world: world).makeTerminal(for: "demo-checkout8"))
    }

    func testMarkSeenGoesThroughTheSource() async throws {
        let world = DemoWorld(start: t0, frozenElapsed: 30)
        let mac = DemoLightsSource(machine: .mac, world: world)
        try await mac.send(.markSeen(["demo-docs-0001"]))
        let docs = try await mac.snapshot().sessions.first { $0.id == "demo-docs-0001" }
        XCTAssertEqual(docs?.status, .idle)
    }

    func testFrozenDemoAgreesWithAStatusBarAt941() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let world = DemoWorld.frozen(at: 30, calendar: calendar)
        let parts = calendar.dateComponents([.hour, .minute, .second], from: world.now())
        XCTAssertEqual([parts.hour, parts.minute, parts.second], [9, 41, 0])
        XCTAssertEqual(world.elapsed, 30)
    }
}
