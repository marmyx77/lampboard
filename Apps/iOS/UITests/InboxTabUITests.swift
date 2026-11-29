import XCTest

/// The tabs at the foot and the Inbox's answers under its rows, on the frozen
/// demo (its Inbox lives on build.example.com). iPhone and iPad.
final class InboxTabUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demo-frozen-at", "30", "-ui-testing", "-reset-state", "-demo"]
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func waitFor(_ identifier: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element(identifier)
        XCTAssertTrue(found.waitForExistence(timeout: timeout), "\(identifier) did not appear", file: file, line: line)
        return found
    }

    /// The Inbox is a lazy list: a row at its foot may need a scroll to exist.
    private func scrolledTo(_ identifier: String, up: Bool = false, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element(identifier)
        for _ in 0..<6 where !(found.exists && found.isHittable) {
            if up { app.collectionViews.firstMatch.swipeDown() } else { app.collectionViews.firstMatch.swipeUp() }
        }
        XCTAssertTrue(found.waitForExistence(timeout: 5), "\(identifier) did not appear", file: file, line: line)
        return found
    }

    /// The tab's button, wherever the system draws the bar (the foot on an
    /// iPhone, the top of an iPad's window).
    private func tab(_ title: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let inBar = app.tabBars.buttons[title]
        if inBar.waitForExistence(timeout: 5) { return inBar }
        let anywhere = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(anywhere.waitForExistence(timeout: 5), "no \(title) tab", file: file, line: line)
        return anywhere
    }

    func testTheTabsOpenTheirPages() {
        XCTAssertTrue(waitFor("row.demo-api").exists, "Sessions first: the lights")
        XCTAssertFalse(element("bar.inbox").exists, "the Inbox is a tab, not a button over the lights")
        tab("Today").tap()
        XCTAssertTrue(waitFor("today.toread").label.contains("from your digest"), element("today.toread").label)
        XCTAssertTrue(waitFor("today.weather").label.contains("rain from 15:00"), element("today.weather").label)
        XCTAssertTrue(waitFor("today.line.read.0").label.contains("The harbour reopens on Monday"), element("today.line.read.0").label)
        XCTAssertFalse(element("today.quiet").exists, "a day with readings says nothing of an empty one")
        tab("Inbox").tap()
        XCTAssertTrue(waitFor("inbox.headline").label.contains("need"), element("inbox.headline").label)
        tab("Sessions").tap()
        XCTAssertTrue(waitFor("row.demo-api").exists)
    }

    /// 28/11: an answer reached the machine and the phone said nothing. Under
    /// the row: the default first, then what it said, then the row is History.
    func testAnAnswerUnderTheRowSaysSoAndLeaves() {
        tab("Inbox").tap()
        XCTAssertTrue(waitFor("inbox.row.demo-build/merge").exists)
        XCTAssertTrue(waitFor("inbox.answer.option.wait").exists, "the options are under the row, no tap first")
        let lapse = scrolledTo("inbox.answer.option.lapse")
        let renew = element("inbox.answer.option.renew")
        XCTAssertTrue(renew.waitForExistence(timeout: 5))
        XCTAssertTrue(renew.label.hasSuffix("only you"), renew.label)
        XCTAssertTrue(lapse.frame.minY < renew.frame.minY - 1 || lapse.frame.minX < renew.frame.minX,
                      "an only-you option is never first")
        XCTAssertEqual(scrolledTo("inbox.history").label, "History (1)")
        scrolledTo("inbox.answer.option.merge", up: true).tap()
        // «Sending…» and «Answered: Merge» last a beat, shorter than XCUITest's
        // polling: their order is held by InboxTabTests; here, where the row ends.
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: element("inbox.answer.option.wait"))
        waitForExpectations(timeout: 10)
        XCTAssertEqual(scrolledTo("inbox.history").label, "History (2)", "the answered row is History")
    }

    /// A step with no options is «I did it»; FYI keeps Accept unverified.
    func testARowWithNoOptionsIsDone() {
        tab("Inbox").tap()
        XCTAssertTrue(scrolledTo("inbox.answer.did").exists)
        XCTAssertTrue(scrolledTo("inbox.answer.acceptUnverified").exists, "FYI keeps its own")
    }

    /// 28/11: «if there is no call to action to resolve, only one to postpone».
    /// A tap on the words opens the item's page: why, the step, the buttons.
    func testABrokenItemsPageHasItsStepAndWhatMovesItForward() {
        tab("Inbox").tap()
        waitFor("inbox.show.demo-build/backup").tap()
        XCTAssertEqual(waitFor("inbox.item.title").label, "Nightly backup not written since 06:10")
        XCTAssertTrue(app.staticTexts["backup login --name infra"].exists, "the step, whole")
        for id in ["did", "give", "snooze"] { XCTAssertTrue(element("inbox.item.\(id)").exists, id) }
        element("inbox.item.give").tap()
        XCTAssertTrue(waitFor("inbox.item.give.director").exists)
        XCTAssertTrue(element("inbox.item.give.builder").label.contains("when it next runs"))
        waitFor("inbox.item.did").tap()
        let status = waitFor("inbox.item.status")
        XCTAssertEqual(status.label, "Not yet: the check still fails.")
        XCTAssertTrue(element("inbox.item.did").label.contains("check again"))
    }

    /// Open session from an item's page opens its conversation, on Sessions.
    func testOpenSessionFromTheItemsPage() {
        tab("Inbox").tap()
        scrolledTo("inbox.show.demo-build/key").tap()
        waitFor("inbox.item.session").tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN {'screen.terminal', 'screen.reading', 'reading.screen'}"))
            .firstMatch.waitForExistence(timeout: 10) || element("terminal.read").exists, "the conversation is open")
    }

    /// Reply… on a question: the words go, and the question is History.
    func testAReplyFromTheItemsPage() {
        tab("Inbox").tap()
        waitFor("inbox.show.demo-build/merge").tap()
        XCTAssertTrue(waitFor("inbox.item.option.merge").label.contains("(default)"), element("inbox.item.option.merge").label)
        waitFor("inbox.item.reply").tap()
        let field = waitFor("inbox.item.replyField")
        field.tap()
        field.typeText("After Friday")
        waitFor("inbox.item.send").tap()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: element("inbox.item.reply"))
        waitForExpectations(timeout: 10)
    }
}
