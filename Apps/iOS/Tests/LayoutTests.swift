import XCTest
@testable import LampBoardMobile

/// The column: one row per project, the person's order, nothing moves by itself.
final class LayoutTests: XCTestCase {

    private func render(_ sessions: [LightSession], _ options: LayoutOptions = LayoutOptions(), now: Date? = nil) -> LightsRendering {
        LightLayout.render(sessions, options: options, now: now)
    }

    func testTwoConversationsInOneProjectAreOneBlock() {
        let rendering = render([
            session("codex-done", .ready, project: "~/work/events"),
            session("claude-busy", .working, project: "~/work/events"),
        ])
        XCTAssertEqual(rendering.rows.count, 1)
        let row = rendering.rows[0]
        XCTAssertEqual(row.count, 2)
        XCTAssertEqual(row.status, .ready, "the most urgent wins the lamp")
        XCTAssertEqual(row.recalledStatus, .working, "and the row says what the lamp is covering")
        XCTAssertEqual(row.sessionIdsToClear, ["codex-done"], "opening consumes only the most urgent")
    }

    func testRestingIsNeverRecalled() {
        let row = row([session("a", .ready), session("b", .idle)])
        XCTAssertNil(row.recalledStatus)
    }

    func testTheSameFolderOnTwoMachinesIsTwoRows() {
        let rendering = render([
            session("a", .ready, project: "~/work/api", source: "mac"),
            session("b", .working, project: "~/work/api", source: "node"),
        ])
        XCTAssertEqual(rendering.rows.count, 2)
    }

    /// The bite of D23: a column that sorted by urgency would put the amber row first.
    func testAChangeOfStateMovesNoRow() {
        let order = ["mac:~/work/docs", "mac:~/work/api", "mac:~/work/events"]
        let options = LayoutOptions(order: order)
        let before = render([
            session("docs", .idle, project: "~/work/docs"),
            session("api", .working, project: "~/work/api"),
            session("events", .idle, project: "~/work/events"),
        ], options)
        let after = render([
            session("docs", .idle, project: "~/work/docs"),
            session("api", .ready, project: "~/work/api"),
            session("events", .awaiting, project: "~/work/events"),
        ], options)
        XCTAssertEqual(before.rows.map(\.id), order)
        XCTAssertEqual(after.rows.map(\.id), order, "the lamp lights where the row is")
    }

    func testUnknownProjectsGoAfterTheKnownOnesByName() {
        let rendering = render([
            session("z", .awaiting, project: "~/work/zeta"),
            session("a", .idle, project: "~/work/alpha"),
            session("k", .idle, project: "~/work/known"),
        ], LayoutOptions(order: ["mac:~/work/known"]))
        XCTAssertEqual(rendering.rows.map(\.primary.folderName), ["known", "alpha", "zeta"])
    }

    func testNewRowsAreAdoptedAtTheEnd() {
        XCTAssertEqual(RowOrder.adopting(["b", "c", "a"], into: ["a"]), ["a", "b", "c"])
        XCTAssertEqual(RowOrder.adopting(["a"], into: ["a", "b"]), ["a", "b"], "nothing is dropped")
    }

    func testMovingSwapsWithTheVisibleNeighbour() {
        let order = ["a", "hidden", "b", "c"]
        XCTAssertEqual(RowOrder.moving("b", by: -1, in: order, visible: ["a", "b", "c"]), ["b", "hidden", "a", "c"])
        XCTAssertEqual(RowOrder.moving("a", by: -1, in: order, visible: ["a", "b", "c"]), order, "the first cannot go up")
        XCTAssertEqual(RowOrder.moving("c", by: 1, in: order, visible: ["a", "b", "c"]), order, "the last cannot go down")
    }

    func testRestingFoldsAfterTwelveHours() {
        let now = t0.addingTimeInterval(13 * 3_600)
        let rendering = render([
            session("old", .idle, project: "~/work/legacy", since: 0),
            session("recent", .idle, project: "~/work/api", since: 2 * 3_600),
        ], now: now)
        XCTAssertEqual(rendering.rows.map(\.id), ["mac:~/work/api"])
        XCTAssertEqual(rendering.resting?.rows.map(\.id), ["mac:~/work/legacy"])
        XCTAssertEqual(rendering.resting?.line, "Resting · 1 — legacy")
    }

    func testAnAnswerInARestingProjectKeepsItUp() {
        let now = t0.addingTimeInterval(13 * 3_600)
        let rendering = render([session("old", .ready, project: "~/work/legacy", since: 0)], now: now)
        XCTAssertNil(rendering.resting)
        XCTAssertEqual(rendering.rows.count, 1)
    }

    func testHiddenIsNotForgotten() {
        let rendering = render([
            session("shown", .idle, project: "~/work/api"),
            session("hid", .ready, project: "~/work/status-page"),
        ], LayoutOptions(hidden: ["mac:~/work/status-page"]))
        XCTAssertEqual(rendering.rows.map(\.id), ["mac:~/work/api"])
        XCTAssertEqual(rendering.hidden?.sessionCount, 1)
        XCTAssertEqual(rendering.hidden?.status, .ready)
        XCTAssertEqual(rendering.hidden?.needsAttention, true)
    }

    func testOnlyWhatIsWaitingSaysHowManyItLeftOut() {
        let rendering = render([
            session("a", .awaiting, project: "~/work/a"),
            session("b", .working, project: "~/work/b"),
            session("c", .idle, project: "~/work/c"),
            session("d", .idle, project: "~/work/c"),
        ], LayoutOptions(onlyWaiting: true))
        XCTAssertEqual(rendering.rows.map(\.primary.id), ["a"])
        XCTAssertEqual(rendering.filteredOut, 3)
    }

    func testUnreadBadgeFromTwo() {
        var one = session("a", .ready)
        one.unreadAnswers = 1
        XCTAssertNil(row([one]).unreadBadge)
        one.unreadAnswers = 2
        XCTAssertEqual(row([one]).unreadBadge, "✉2")
    }

    func testNamesTheRowWins() {
        let single = session("a", .idle, title: "Retry policy")
        XCTAssertEqual(row([single]).displayName, "Retry policy")
        let block = row([session("a", .idle, title: "One"), session("b", .idle, title: "Two")])
        XCTAssertEqual(block.displayName, "api", "several conversations are called by the folder")
        let named = LightRow(id: single.projectKey, sessions: [single], alias: "  Payments  ")
        XCTAssertEqual(named.displayName, "Payments")
    }

    func testSlotsFollowTheOrder() {
        let rendering = render([
            session("a", .idle, project: "~/work/a"),
            session("b", .idle, project: "~/work/b"),
        ], LayoutOptions(order: ["mac:~/work/b", "mac:~/work/a"]))
        XCTAssertEqual(rendering.row(inSlot: 1)?.primary.id, "b")
        XCTAssertEqual(rendering.row(inSlot: 2)?.primary.id, "a")
        XCTAssertNil(rendering.row(inSlot: 3))
        XCTAssertNil(rendering.row(inSlot: 0))
    }

    func testConversationsKeepThePersonsOrder() {
        let block = LightRow(id: "k", sessions: [session("late", .ready, since: 10), session("early", .working, since: 0)],
                             conversationOrder: ["late"])
        XCTAssertEqual(block.members.map(\.id), ["late", "early"])
        let plain = LightRow(id: "k", sessions: [session("late", .ready, since: 10), session("early", .working, since: 0)])
        XCTAssertEqual(plain.members.map(\.id), ["early", "late"], "otherwise in the order they were opened")
    }

    func testStuckLampIsDashed() {
        var stuck = session("a", .working)
        stuck.runningTool = RunningTool(tool: "Bash", detail: "npm test", since: t0)
        XCTAssertEqual(row([stuck]).lampStyle(now: t0.addingTimeInterval(14 * 60)), .solid)
        XCTAssertEqual(row([stuck]).lampStyle(now: t0.addingTimeInterval(15 * 60)), .stalled)
    }
}
