import XCTest
@testable import LampBoardMobile

/// The store over the frozen demo: what the views read, and what the person does.
@MainActor
final class StoreTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        suite = "lampboard.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func store() async -> LightsStore {
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30))
        store.start()
        for _ in 0..<50 where store.allSessions.count < 10 {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return store
    }

    func testTheDemoFillsTheColumnInItsOrder() async {
        let store = await store()
        XCTAssertTrue(store.isDemo)
        XCTAssertEqual(store.allSessions.count, 10)
        XCTAssertEqual(store.rendering.rows.map(\.id), Array(DemoTimeline.initialOrder.prefix(7)))
        XCTAssertEqual(store.countLine, "1 needs you · 2 to read · 1 stopped")
        XCTAssertEqual(store.issues.map(\.kind), [.unreachable])
        XCTAssertEqual(store.dimmedSources, [DemoMachine.lab.rawValue])
    }

    func testTheRouteUsesTheSourcesTerminal() async {
        let store = await store()
        let api = store.session("demo-api-00002")!
        XCTAssertEqual(store.destination(for: api), .terminal(api.id), "amber on the node: the terminal")
        let checkout = store.session("demo-checkout8")!
        XCTAssertEqual(store.destination(for: checkout), .reading(checkout.id), "a silent machine is read")
    }

    func testReadingOnScreenConsumesTheAnswer() async {
        let store = await store()
        store.readingAppeared("demo-docs-0001", active: true)
        for _ in 0..<50 where store.session("demo-docs-0001")?.status != .idle {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(store.session("demo-docs-0001")?.status, .idle)
        XCTAssertEqual(store.rendering.rows.first?.id, DemoTimeline.initialOrder[0], "and the row stays where it is")
    }

    func testReadingInTheBackgroundDoesNot() async {
        let store = await store()
        store.readingAppeared("demo-docs-0001", active: false)
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(store.session("demo-docs-0001")?.status, .ready)
    }

    func testArrangementIsKept() async {
        let store = await store()
        let second = DemoTimeline.initialOrder[1]
        store.move(second, by: -1)
        XCTAssertEqual(store.rendering.rows.first?.id, second)
        store.rename(second, to: "  Payments API ")
        XCTAssertEqual(store.rendering.rows.first?.displayName, "Payments API")
        store.setHidden(second, true)
        XCTAssertFalse(store.rendering.rows.contains { $0.id == second })

        let again = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30))
        again.start()
        XCTAssertEqual(again.prefs.order.first, second, "saved on the device")
        XCTAssertEqual(again.prefs.names[second], "Payments API")
        XCTAssertTrue(again.prefs.hidden.contains(second))
    }

    func testTurningTheDemoOffLeavesAnHonestEmptyColumn() async {
        let store = await store()
        store.setDemoEnabled(false)
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(store.allSessions.isEmpty)
        XCTAssertNil(store.allowance)
        store.addMachine(Machine(name: "build", host: "build.example.com", user: "dev"))
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(store.issues.count, 1, "a saved machine that is not connected says so")
    }
}

final class MachineTests: XCTestCase {
    func testAGoodEntry() {
        let machine = Machine.make(name: "", host: " build.example.com ", port: "2222", user: "dev")
        XCTAssertEqual(machine?.name, "build.example.com")
        XCTAssertEqual(machine?.address, "dev@build.example.com:2222")
        XCTAssertEqual(Machine.make(name: "Build", host: "build.example.com", port: "22", user: "dev")?.address,
                       "dev@build.example.com")
    }

    func testBadEntriesSayWhy() {
        XCTAssertFalse(Machine.problems(name: "", host: "", port: "22", user: "dev").isEmpty)
        XCTAssertFalse(Machine.problems(name: "", host: "-oProxyCommand=x", port: "22", user: "dev").isEmpty)
        XCTAssertFalse(Machine.problems(name: "", host: "a b", port: "22", user: "dev").isEmpty)
        XCTAssertFalse(Machine.problems(name: "", host: "h", port: "70000", user: "dev").isEmpty)
        XCTAssertFalse(Machine.problems(name: "", host: "h", port: "x", user: "dev").isEmpty)
        XCTAssertFalse(Machine.problems(name: "", host: "h", port: "22", user: "a;b").isEmpty)
        XCTAssertFalse(Machine.problems(name: "", host: "h", port: "22", user: "-l").isEmpty)
        XCTAssertNil(Machine.make(name: "", host: "", port: "22", user: "dev"))
    }
}

final class LaunchAndLinkTests: XCTestCase {
    func testLaunchArguments() {
        let options = LaunchOptions.parse(["app", "-demo-frozen-at", "30", "-ui-testing", "-reset-state",
                                           "-show-sent-bytes", "-open-url", "lampboard://session/demo-api-00002"])
        XCTAssertEqual(options.frozenAt, 30)
        XCTAssertTrue(options.uiTesting)
        XCTAssertTrue(options.resetState)
        XCTAssertTrue(options.showSentBytes)
        XCTAssertEqual(options.openURL?.absoluteString, "lampboard://session/demo-api-00002")
        XCTAssertNil(LaunchOptions.parse(["app", "-open-url", "https://example.com"]).openURL)
        XCTAssertNil(LaunchOptions.parse(["app", "-demo-frozen-at", "-1"]).frozenAt)
        XCTAssertEqual(LaunchOptions.parse(["app", "-demo-look-takes", "0.3"]).demoLookTakes, 0.3)
        XCTAssertEqual(LaunchOptions.parse(["app", "-demo-look-takes", "99"]).demoLookTakes, 0, "a test's wait, never a hang")
    }

    func testDeepLinks() {
        XCTAssertEqual(DeepLink.destination(of: URL(string: "lampboard://session/abc-1?view=reading")!)?.view, "reading")
        XCTAssertEqual(DeepLink.destination(of: URL(string: "lampboard://session/abc-1")!)?.sessionId, "abc-1")
        XCTAssertNil(DeepLink.destination(of: URL(string: "lampboard://session/")!))
        XCTAssertNil(DeepLink.destination(of: URL(string: "lampboard://other/abc")!))
        XCTAssertNil(DeepLink.destination(of: URL(string: "lampboard://session/a%20b")!))
        XCTAssertNil(DeepLink.destination(of: URL(string: "lampboard://session/abc?view=shell")!)?.view)
    }

    func testMarkdownSplit() {
        let blocks = MarkdownSplit.blocks("Intro **bold**\n\n```\nlet x = 1\n```\nAfter")
        XCTAssertEqual(blocks, [.prose("Intro **bold**\n"), .code("let x = 1"), .prose("After")])
        XCTAssertEqual(MarkdownSplit.blocks("```\nunclosed"), [.code("unclosed")])
    }
}

final class NewWindowLinkTests: XCTestCase {
    func testALinkRoundTrips() {
        for destination in [Destination.reading("demo-docs-0001"), .terminal("demo-api-00002")] {
            let url = DeepLink.url(for: destination)
            let back = DeepLink.destination(of: url)
            XCTAssertEqual(back?.sessionId, destination.sessionId)
            XCTAssertEqual(back?.view, url.query?.replacingOccurrences(of: "view=", with: ""))
        }
    }

    func testAWindowFindsItsSession() {
        let activity = NSUserActivity(activityType: NewWindow.activityType)
        activity.userInfo = ["url": "lampboard://session/demo-api-00002?view=terminal"]
        XCTAssertEqual(NewWindow.url(from: [activity])?.absoluteString, "lampboard://session/demo-api-00002?view=terminal")
        XCTAssertNil(NewWindow.url(from: [NSUserActivity(activityType: "other")]))
    }
}
