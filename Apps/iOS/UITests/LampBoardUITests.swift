import XCTest

/// The app driven as a person would, on the frozen demo (second 30: every state on screen).
/// The same tests run on an iPhone and on an iPad simulator.
final class LampBoardUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demo-frozen-at", "30", "-ui-testing", "-reset-state", "-show-sent-bytes"]
        app.launch()
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func waitFor(_ identifier: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element(identifier)
        XCTAssertTrue(found.waitForExistence(timeout: timeout), "\(identifier) did not appear", file: file, line: line)
        return found
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    // MARK: - The list

    func testTheLightsAreVisibleInTheirOrder() {
        let docs = waitFor("row.demo-doc")
        let api = waitFor("row.demo-api")
        let events = waitFor("row.demo-evt")
        XCTAssertLessThan(docs.frame.minY, api.frame.minY, "the person's order: docs-site, then api")
        XCTAssertLessThan(api.frame.minY, events.frame.minY)
        XCTAssertTrue(docs.label.hasPrefix("Docs site build, done"), docs.label)
        XCTAssertTrue(api.label.hasPrefix("Retry policy, needs you, Bash: npm publish"), api.label)
        XCTAssertTrue(events.label.contains("2 conversations"), events.label)
        XCTAssertTrue(events.label.contains("one also working"), "the covered dot, said: \(events.label)")
        XCTAssertTrue(waitFor("badge.demo").exists, "the demo says it is the demo")
        XCTAssertEqual(waitFor("bar.count").label, "1 needs you · 2 to read · 1 stopped")
        XCTAssertTrue(waitFor("issue.demo-lab").label.contains("lab.example.net unreachable"))
        XCTAssertTrue(waitFor("column.resting").label.hasPrefix("Resting · 1"))
        XCTAssertTrue(waitFor("column.hidden").label.hasPrefix("1 hidden"))
    }

    func testTheCountFiltersToWhatWaits() {
        waitFor("bar.count").tap()
        XCTAssertTrue(waitFor("column.filterNote").label.hasPrefix("and "), "it says how many it left out")
        XCTAssertFalse(element("row.demo-bil").exists, "a resting row is filtered out")
        XCTAssertTrue(element("row.demo-api").exists)
        element("bar.count").tap()
        XCTAssertTrue(waitFor("row.demo-bil").exists)
    }

    func testAProjectOfTwoOpensAndCloses() {
        let events = waitFor("row.demo-evt")
        XCTAssertEqual(events.value as? String, "collapsed")
        events.tap()
        XCTAssertTrue(waitFor("sub.demo-eve").exists, "its conversations appear under it")
        XCTAssertEqual(element("row.demo-evt").value as? String, "expanded")
    }

    // MARK: - Decision Q4

    func testTapOnGreenOpensTheLastAnswer() {
        waitFor("row.demo-doc").tap()
        XCTAssertTrue(waitFor("reading.terminal").exists, "Terminal is one tap away")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "42 pages, no broken links")).firstMatch
            .waitForExistence(timeout: 5))
        XCTAssertTrue(waitFor("reading.omitted").label.hasSuffix("not shown"), "it says what it left out")
    }

    func testTerminalOfAMacThatKeepsItOffSaysSo() {
        waitFor("row.demo-doc").tap()
        waitFor("reading.terminal").tap()
        let note = waitFor("terminal.unavailable")
        XCTAssertTrue(note.label.contains("off on this Mac"), note.label)
    }

    func testTapOnAmberOpensTheTerminal() {
        waitFor("row.demo-api").tap()
        XCTAssertTrue(waitFor("terminal.view").exists)
        XCTAssertTrue(waitFor("terminal.keyBar").exists)
        XCTAssertTrue(waitFor("key.esc").exists)
    }

    func testTapOnRedOpensTheTerminal() {
        waitFor("row.demo-mob").tap()
        XCTAssertTrue(waitFor("terminal.view").exists)
    }

    // MARK: - The key bar

    func testTheKeyBarSendsTheMeasuredBytes() {
        waitFor("row.demo-api").tap()
        let sent = waitFor("terminal.lastSent")
        let expectations: [(String, String)] = [
            ("key.down", "1b 5b 42"), ("key.up", "1b 5b 41"), ("key.shiftTab", "1b 5b 5a"),
            ("key.tab", "09"), ("key.ctrlC", "03"), ("key.esc", "1b"),
        ]
        for (key, hex) in expectations {
            waitFor(key).tap()
            XCTAssertEqual(sent.label, "sent " + hex, key)
        }
        let bar = waitFor("terminal.keyBar")
        bar.swipeLeft()
        for (key, hex) in [("key.ctrlJ", "0a"), ("key.enter", "0d"), ("key.slash", "2f"), ("key.at", "40")] {
            let button = waitFor(key)
            if !button.isHittable { bar.swipeLeft() }
            button.tap()
            XCTAssertEqual(sent.label, "sent " + hex, key)
        }
    }

    func testControlArmsTheNextKey() {
        waitFor("row.demo-api").tap()
        let control = waitFor("key.ctrl")
        control.tap()
        XCTAssertEqual(control.value as? String, "on")
        waitFor("key.esc").tap()
        XCTAssertEqual(element("key.ctrl").value as? String, "off", "a key from the bar disarms it")
    }

    // MARK: - Settings

    func testSettingsShowTheVersionAndTakeAMachine() {
        waitFor("bar.more").tap()
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(waitFor("settings.version").exists)
        waitFor("settings.addMachine").tap()
        let save = waitFor("machine.save")
        XCTAssertFalse(save.isEnabled, "nothing to save yet")
        waitFor("machine.host").tap()
        app.typeText("build.example.com")
        waitFor("machine.user").tap()
        app.typeText("dev")
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(app.staticTexts["dev@build.example.com"].waitForExistence(timeout: 5))
    }

    // MARK: - Starts, turns, windows

    /// A cold start on what the last run saved (no reset): the app comes up on its rows.
    func testAColdStartOnSavedStateComesUp() {
        waitFor("row.demo-api").tap()
        XCTAssertTrue(waitFor("terminal.view").exists)
        app.terminate()
        app.launchArguments = ["-demo-frozen-at", "30", "-ui-testing"]
        app.launch()
        XCTAssertTrue(waitFor("row.demo-doc").exists)
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// Turning the device with a terminal open keeps the terminal, its keys and the rows.
    func testTurningTheDeviceKeepsTheTerminal() {
        waitFor("row.demo-api").tap()
        XCTAssertTrue(waitFor("terminal.view").exists)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(waitFor("terminal.keyBar").exists)
        waitFor("key.esc").tap()
        XCTAssertEqual(waitFor("terminal.lastSent").label, "sent 1b")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(waitFor("terminal.view").exists)
        XCTAssertEqual(app.state, .runningForeground)
        if isPad { XCTAssertTrue(element("row.demo-doc").exists, "the column is still beside it") }
    }

    /// Going to the background and back with a reading open: nothing breaks, the reading is there.
    func testBackgroundAndBackKeepsTheReading() {
        waitFor("row.demo-doc").tap()
        XCTAssertTrue(waitFor("reading.terminal").exists)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(waitFor("reading.terminal").exists)
    }

    // MARK: - iPad

    func testOnIPadTheColumnStaysBesideTheSession() throws {
        guard isPad else { throw XCTSkip("iPad only") }
        XCTAssertTrue(waitFor("detail.placeholder").exists)
        waitFor("row.demo-api").tap()
        XCTAssertTrue(waitFor("terminal.view").exists)
        XCTAssertTrue(element("row.demo-doc").exists, "the column is still there")
        element("row.demo-doc").tap()
        XCTAssertTrue(waitFor("reading.terminal").exists)
        XCTAssertTrue(element("row.demo-api").isHittable)
    }
}
