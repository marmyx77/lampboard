import XCTest
@testable import LampBoardMobile

/// The words on a row, and where a tap leads (decision Q4).
final class RowTextTests: XCTestCase {

    func testSecondLineSaysTheSituation() {
        var asking = session("a", .awaiting)
        asking.pendingAsk = "Bash: npm publish"
        XCTAssertEqual(RowText.activity(for: row([asking]), now: t0), "Bash: npm publish")

        var failed = session("b", .failed)
        failed.failureReason = .rateLimit
        XCTAssertEqual(RowText.activity(for: row([failed]), now: t0), "request limit reached")

        var working = session("c", .working)
        working.runningTool = RunningTool(tool: "Bash", detail: "npm test", since: t0)
        XCTAssertEqual(RowText.activity(for: row([working]), now: t0.addingTimeInterval(60)), "Bash npm test")
        XCTAssertEqual(RowText.activity(for: row([working]), now: t0.addingTimeInterval(18 * 60)), "stuck 18m on npm test")

        var done = session("d", .ready)
        done.lastMessage = "\n\n  \nThe docs build is ready.\nSecond line."
        XCTAssertEqual(RowText.activity(for: row([done]), now: t0), "The docs build is ready.", "the first line with words")

        var paused = session("e", .waiting)
        paused.waitingOn = ["shell", "shell", "monitor"]
        XCTAssertEqual(RowText.activity(for: row([paused]), now: t0), "waiting on shell ×2, monitor")

        XCTAssertEqual(RowText.activity(for: row([session("f", .idle)]), now: t0), "Claude Code")
    }

    func testABlockSaysHowManyMore() {
        var done = session("a", .ready)
        done.lastMessage = "Fixed."
        XCTAssertEqual(RowText.activity(for: row([done, session("b", .working)]), now: t0), "Fixed. · +1")
    }

    func testSecondLineIsCutAndFlat() {
        var done = session("a", .ready)
        done.lastMessage = String(repeating: "word\t", count: 40)
        let line = RowText.activity(for: row([done]), now: t0)
        XCTAssertEqual(line.count, RowText.maxActivity)
        XCTAssertTrue(line.hasSuffix("…"))
        XCTAssertFalse(line.contains("\t"))
    }

    func testRightHandSlot() {
        var working = session("a", .working, since: 0)
        XCTAssertEqual(RowText.timeLabel(for: row([working]), now: t0.addingTimeInterval(42 * 60)), "42m", "how long")
        working.runningTool = RunningTool(tool: "Bash", detail: nil, since: t0)
        XCTAssertEqual(RowText.timeLabel(for: row([working]), now: t0.addingTimeInterval(18 * 60)), "⌛ 18m", "stuck")
        var failed = session("b", .failed)
        failed.failureReason = .overloaded
        XCTAssertEqual(RowText.timeLabel(for: row([failed]), now: t0.addingTimeInterval(600)), "overloaded", "why")
        XCTAssertEqual(RowText.timeLabel(for: row([session("c", .ready)]), now: t0.addingTimeInterval(3 * 3_600)), "3.0h", "how long ago")
    }

    func testCountLine() {
        XCTAssertEqual(RowText.countLine([session("a", .awaiting), session("b", .ready), session("c", .ready),
                                          session("d", .failed), session("e", .working)]),
                       "1 needs you · 2 to read · 1 stopped")
        XCTAssertEqual(RowText.countLine([session("a", .awaiting), session("b", .awaiting)]), "2 need you")
        XCTAssertNil(RowText.countLine([session("a", .working), session("b", .idle)]))
    }

    func testVoiceOverSentenceHasNameAndState() {
        var block = row([session("a", .ready, title: "Fix"), session("b", .working)])
        let sentence = RowText.accessibilitySentence(for: block, machine: "build.example.com", now: t0)
        XCTAssertTrue(sentence.hasPrefix("api, 2 conversations, done, "), sentence)
        XCTAssertTrue(sentence.contains("on build.example.com"))
        XCTAssertTrue(sentence.contains("one also working"), "the covered dot is colour only: say it")
        XCTAssertFalse(RowText.accessibilitySentence(for: block, machine: nil, now: t0, expanded: true)
            .contains("one also"), "open, the conversations say it themselves")
        block = row([session("c", .awaiting, title: "Retry policy")])
        XCTAssertTrue(RowText.accessibilitySentence(for: block, machine: nil, now: t0).hasPrefix("Retry policy, needs you"))
    }

    func testMachineInitial() {
        XCTAssertEqual(RowText.machineInitial("build.example.com"), "B")
        XCTAssertEqual(RowText.machineInitial("Desk Mac"), "D")
        XCTAssertEqual(RowText.machineInitial("  lab"), "L")
        XCTAssertEqual(RowText.machineInitial("—"), "R", "no letter: the panel's R")
    }
}

final class TapRouteTests: XCTestCase {

    /// Q4: green reads, amber and red open the terminal.
    func testGreenReadsAmberAndRedOpenTheTerminal() {
        XCTAssertEqual(TapRoute.action(for: row([session("g", .ready)]), terminal: .available), .open(.reading("g")))
        XCTAssertEqual(TapRoute.action(for: row([session("a", .awaiting)]), terminal: .available), .open(.terminal("a")))
        XCTAssertEqual(TapRoute.action(for: row([session("r", .failed)]), terminal: .available), .open(.terminal("r")))
    }

    func testQuietColoursOpenTheTerminalWhenAllowed() {
        for status in [LightStatus.working, .waiting, .idle] {
            XCTAssertEqual(TapRoute.action(for: row([session("s", status)]), terminal: .available), .open(.terminal("s")))
            XCTAssertEqual(TapRoute.action(for: row([session("s", status)]), terminal: .unavailable), .open(.reading("s")))
        }
    }

    /// Q17: a Mac keeps its terminal off until turned on; its amber row is read, with the reason.
    func testAMacWithTheTerminalOffIsRead() {
        XCTAssertEqual(TapRoute.action(for: row([session("a", .awaiting)]), terminal: .offOnThisMac), .open(.reading("a")))
        XCTAssertNotNil(TerminalAvailability.offOnThisMac.explanation)
        XCTAssertTrue(TerminalAvailability.offOnThisMac.explanation!.contains("Settings › iPhone & iPad"))
        XCTAssertNil(TerminalAvailability.available.explanation)
    }

    func testABlockOpensAndCloses() {
        let block = row([session("a", .awaiting), session("b", .ready)])
        XCTAssertEqual(TapRoute.action(for: block, terminal: .available), .toggleBlock(block.id))
    }
}

final class SourceHealthTests: XCTestCase {

    private func calendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    func testUnreachableSaysForHowLongAndHowOldTheRowsAre() {
        let silent = SourceStatus(sourceId: "lab", name: "lab.example.net", stateAt: t0,
                                  reachable: false, unreachableSince: t0)
        let issues = SourceHealth.issues([silent], now: t0.addingTimeInterval(180), calendar: calendar())
        XCTAssertEqual(issues.map(\.text), ["lab.example.net unreachable for 3m · rows from 08:53"])
        XCTAssertEqual(issues.first?.kind, .unreachable)
    }

    /// E13: one lost ping lights nothing, two do.
    func testStaleAfterTwoPingsAndFiveSeconds() {
        XCTAssertEqual(SourceHealth.staleAfter, 35)
        let source = SourceStatus(sourceId: "b", name: "build.example.com", stateAt: t0, reachable: true, unreachableSince: nil)
        XCTAssertTrue(SourceHealth.issues([source], now: t0.addingTimeInterval(30)).isEmpty)
        XCTAssertTrue(SourceHealth.issues([source], now: t0.addingTimeInterval(35)).isEmpty)
        let stale = SourceHealth.issues([source], now: t0.addingTimeInterval(36))
        XCTAssertEqual(stale.map(\.text), ["build.example.com: state is 36s old"])
        XCTAssertEqual(SourceHealth.dimmed([source], now: t0.addingTimeInterval(36)), ["b"])
    }
}

final class RowMenuTests: XCTestCase {
    func testTheMacsWordsInTheMacsOrder() {
        let menu = RowMenu.of(row([session("a", .ready)]), muted: false, calm: false, focused: true,
                              canMoveUp: true, canMoveDown: false)
        // `Menus.row` on the Mac: Open in the Hub ─ Rename… · Hide · Quiet › · More ›,
        // and «Open without marking as read» first under More, for every state.
        XCTAssertEqual(menu.open.map(\.title), ["Open"])
        XCTAssertEqual(menu.main.map(\.title), ["Rename…", "Hide"])
        XCTAssertEqual(menu.quiet.map(\.title), ["Don't alert me", "Focus on this session"])
        XCTAssertEqual(menu.quiet.map(\.isChecked), [false, true])
        XCTAssertEqual(menu.more.map(\.title), ["Open without marking as read", "Move up"])
    }

    func testARenamedRowSaysTheFolderUnderneath() {
        let renamed = LightRow(id: "mac:~/work/api", sessions: [session("a", .working)], alias: "Payments")
        let menu = RowMenu.of(renamed, muted: false, calm: false, focused: false, canMoveUp: false, canMoveDown: false)
        XCTAssertEqual(menu.main.first?.title, "Rename… (“api” underneath)")
    }

    func testDontBlinkOnlyForAmber() {
        let amber = RowMenu.of(row([session("a", .awaiting)]), muted: false, calm: false, focused: false,
                               canMoveUp: false, canMoveDown: false)
        XCTAssertTrue(amber.quiet.contains(.dontBlink(on: false)))
        let resting = RowMenu.of(row([session("a", .idle)]), muted: false, calm: false, focused: false,
                                 canMoveUp: false, canMoveDown: true)
        XCTAssertFalse(resting.quiet.contains { $0.title == "Don't blink" })
        let calmed = RowMenu.of(row([session("a", .idle)]), muted: false, calm: true, focused: false,
                                canMoveUp: false, canMoveDown: false)
        XCTAssertTrue(calmed.quiet.contains(.dontBlink(on: true)), "while it is on it can be turned off, as on the Mac")
        XCTAssertEqual(resting.more.map(\.title), ["Open without marking as read", "Mark as unread", "Move down"])
    }
}
