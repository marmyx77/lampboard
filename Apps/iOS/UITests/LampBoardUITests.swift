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

    /// The column is a lazy list: a line at its foot may need a scroll to exist.
    private func scrolledTo(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element(identifier)
        for _ in 0..<4 where !(found.exists && found.isHittable) {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(found.waitForExistence(timeout: 5), "\(identifier) did not appear", file: file, line: line)
        return found
    }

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
        XCTAssertTrue(scrolledTo("column.resting").label.hasPrefix("Resting · 1"))
        XCTAssertTrue(scrolledTo("column.hidden").label.hasPrefix("1 hidden"))
    }

    /// Pull to refresh and the bar stays the bar. A paired machine shows the empty column
    /// while it connects, then its rows; a pull held past the end of the look (a look over
    /// ssh takes a fraction of a second) left the navigation bar stretched over the top of
    /// the column, a dark band with the first row cut at its edge (build 4 on an iPhone, 17/10).
    func testPullToRefreshLeavesTheBarAsItWas() {
        app.terminate()
        app.launchArguments = ["-demo-frozen-at", "30", "-ui-testing", "-reset-state", "-no-demo",
                               "-demo-look-takes", "0.3"]
        app.launch()
        // The rows arrive after the empty column, as a machine's do once it answers.
        waitFor("empty.tryDemo").tap()
        let head = waitFor("bar.count")
        let docs = waitFor("row.demo-doc")
        let bar = app.navigationBars.firstMatch
        let restingBar = bar.frame, restingHead = head.frame.minY, restingDocs = docs.frame.minY
        let list = app.collectionViews.firstMatch
        list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
            .press(forDuration: 0.1, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)),
                   withVelocity: .slow, thenHoldForDuration: 1.5)
        let settled = NSPredicate { _, _ in abs(bar.frame.height - restingBar.height) < 1 }
        expectation(for: settled, evaluatedWith: nil)
        waitForExpectations(timeout: 5) { _ in
            let shot = XCTAttachment(screenshot: self.app.screenshot())
            shot.name = (self.isPad ? "ipad" : "iphone") + "-after-refresh"
            shot.lifetime = .keepAlways
            self.add(shot)
        }
        XCTAssertEqual(bar.frame.maxY, restingBar.maxY, accuracy: 1, "the bar is as tall as before the pull")
        XCTAssertEqual(head.frame.minY, restingHead, accuracy: 1, "the headline is back where it rests")
        XCTAssertEqual(docs.frame.minY, restingDocs, accuracy: 1, "and the rows with it")
        XCTAssertTrue(head.isHittable, "nothing covers the top of the column")
    }

    func testTheCountFiltersToWhatWaits() {
        waitFor("bar.count").tap()
        XCTAssertTrue(scrolledTo("column.filterNote").label.hasPrefix("and "), "it says how many it left out")
        XCTAssertFalse(element("row.demo-bil").exists, "a resting row is filtered out")
        XCTAssertTrue(element("row.demo-api").exists)
        scrolledTo("column.filterNote").tap()
        XCTAssertTrue(scrolledTo("row.demo-bil").exists, "«Show all» brings them back")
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
        XCTAssertFalse(waitFor("reading.terminal").isEnabled, "no door that only leads to «it's off»")
        XCTAssertTrue(waitFor("reading.terminalOff").label.contains("off on this Mac"))
        // A link straight to that terminal (a notification, a widget) still says why.
        app.terminate()
        app.launchArguments += ["-open-url", "lampboard://session/demo-docs-0001?view=terminal"]
        app.launch()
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

    // MARK: - The last answer, from anywhere

    /// Back one screen: the iPhone's back button. The iPad's column stays beside.
    private func back() {
        guard !isPad else { return }
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    /// The terminal's bar has «Read»: the last answer at any time, whatever the lamp,
    /// and back to the terminal, by the back button or by the reading's Terminal.
    func testTheTerminalReadsTheLastAnswerAndComesBack() {
        waitFor("row.demo-api").tap()
        XCTAssertTrue(waitFor("terminal.view").exists)
        let read = waitFor("terminal.read")
        XCTAssertEqual(read.label, "Read the last answer", "VoiceOver says where it leads")
        read.tap()
        XCTAssertTrue(waitFor("screen.reading").exists)
        if !isPad {
            back()
            XCTAssertTrue(waitFor("terminal.view").exists, "back is the terminal")
            waitFor("terminal.read").tap()
            XCTAssertTrue(waitFor("screen.reading").exists)
        }
        waitFor("reading.terminal").tap()
        XCTAssertTrue(waitFor("terminal.view").exists)
        if !isPad {
            back()
            XCTAssertTrue(waitFor("row.demo-doc").isHittable, "the terminal it came back to is the first one: back is the lights")
        }
    }

    /// Every row's long press offers the last answer, whatever its lamp.
    func testEveryRowsMenuReadsTheLastAnswer() {
        for id in ["row.demo-api", "row.demo-mob", "row.demo-doc"] {
            waitFor(id).press(forDuration: 1.2)
            let item = app.buttons["Read the last answer"].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "\(id): no «Read the last answer» in its menu")
            item.tap()
            XCTAssertTrue(waitFor("screen.reading").exists, id)
            back()
        }
    }

    // MARK: - The key bar

    func testTheKeyBarSendsTheMeasuredBytes() {
        waitFor("row.demo-api").tap()
        let sent = waitFor("terminal.lastSent")
        let bar = waitFor("terminal.keyBar")
        let expectations: [(String, String)] = [
            ("key.down", "1b 5b 42"), ("key.up", "1b 5b 41"), ("key.shiftTab", "1b 5b 5a"),
            ("key.tab", "09"), ("key.ctrlC", "03"), ("key.esc", "1b"),
            ("key.ctrlJ", "0a"), ("key.enter", "0d"), ("key.slash", "2f"), ("key.at", "40"),
        ]
        for (key, hex) in expectations {
            // The bar scrolls: bring the key into view from whichever side hides it.
            let button = waitFor(key)
            // Read from the frames: a key scrolled out of the bar has no hit point to ask about.
            if button.frame.minX < bar.frame.minX { bar.swipeRight() }
            if button.frame.maxX > bar.frame.maxX - 100 { bar.swipeLeft() }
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

    // MARK: - The way in

    func testTheJumpOpensTheSessionThatNeedsYou() {
        // The iPad's way in is its detail, waiting with the same session; the iPhone's is the jump bar.
        if isPad {
            waitFor("nextUp.open").tap()
            XCTAssertTrue(waitFor("terminal.permission").exists)
            return
        }
        // The amber row is in view with its own Allow and Deny: the bar does not repeat it.
        XCTAssertTrue(waitFor("ask.allow.demo-api").exists)
        XCTAssertFalse(element("jump.next").waitForExistence(timeout: 2), "the bar never repeats a row in view")
        // At a large text size the column is long: once the amber row has scrolled away, the bar is the way back.
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        _ = waitFor("row.demo-doc")
        let jump = element("jump.next")
        for _ in 0..<5 where !jump.exists {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(jump.waitForExistence(timeout: 5), "out of sight, the waiting row comes back as the bar")
        XCTAssertTrue(jump.label.hasPrefix("Retry policy needs you"), jump.label)
        jump.tap()
        XCTAssertTrue(waitFor("terminal.view").exists)
        XCTAssertTrue(waitFor("terminal.permission").exists, "the question is answered from above the keyboard")
    }

    func testYesSendsOne() {
        waitFor("row.demo-api").tap()
        waitFor("answer.yes").tap()
        XCTAssertEqual(waitFor("terminal.lastSent").label, "sent 31")
        XCTAssertFalse(element("terminal.permission").waitForExistence(timeout: 2), "answered: the buttons step aside")
    }

    func testNoSendsEscape() {
        waitFor("row.demo-api").tap()
        waitFor("answer.no").tap()
        XCTAssertEqual(waitFor("terminal.lastSent").label, "sent 1b")
    }

    func testAllowFromTheRow() {
        let api = waitFor("row.demo-api")
        let docsY = waitFor("row.demo-doc").frame.minY
        waitFor("ask.allow.demo-api").tap()
        let working = NSPredicate(format: "label BEGINSWITH %@", "Retry policy, working")
        expectation(for: working, evaluatedWith: api)
        waitForExpectations(timeout: 10)
        XCTAssertEqual(element("row.demo-doc").frame.minY, docsY, "no row moved")
        XCTAssertFalse(element("jump.next").exists, "nothing needs you any more")
    }

    func testASwipeOpensARow() {
        // The list's own swipe button (the iPad's detail has an «Open» of its own).
        // Waited for, and the swipe made again if the first did not take: tapped at
        // once, it was missed on a loaded iPhone simulator while the button slid in.
        let open = app.collectionViews.buttons["Open"].firstMatch
        for _ in 0..<2 where !open.exists {
            waitFor("row.demo-doc").swipeRight()
            _ = open.waitForExistence(timeout: 5)
        }
        open.tap()
        XCTAssertTrue(waitFor("reading.terminal").exists)
    }

    func testRowsMoveOnlyInEditMode() {
        let handles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Reorder"))
        XCTAssertEqual(handles.count, 0, "no grips outside Edit mode")
        waitFor("bar.edit").tap()
        XCTAssertTrue(handles.firstMatch.waitForExistence(timeout: 5), "Edit brings the system's handles")
        XCTAssertFalse(element("jump.next").exists, "nothing else in the way while arranging")
        let docsY = waitFor("row.demo-doc").frame.minY
        for _ in 0..<2 where element("row.demo-doc").frame.minY <= docsY {
            handles.element(boundBy: 0).press(forDuration: 1.0, thenDragTo: handles.element(boundBy: 3))
        }
        waitFor("bar.edit").tap()
        XCTAssertGreaterThan(waitFor("row.demo-doc").frame.minY, waitFor("row.demo-api").frame.minY,
                             "the dragged row stays where it was dropped")
    }

    // MARK: - Settings

    func testSettingsShowTheVersionAndTakeAMachine() {
        waitFor("bar.more").tap()
        app.buttons["Settings"].firstMatch.tap()
        waitFor("settings.addMachine").tap()
        let save = waitFor("machine.save")
        XCTAssertFalse(save.isEnabled, "nothing to save yet")
        waitFor("machine.host").tap()
        app.typeText("build.example.com")
        waitFor("machine.user").tap()
        app.typeText("dev")
        XCTAssertTrue(save.isEnabled)
        save.tap()
        // Nothing is saved before the machine has shown its host key: a name that
        // does not answer is said, and the entry stays to be corrected.
        XCTAssertTrue(waitFor("machine.failed", timeout: 30).label.contains("did not show its key"))
        XCTAssertEqual(waitFor("machine.save").label, "Try again")
        app.buttons["Cancel"].firstMatch.tap()
        // The version is at the foot of a form longer than the screen: drawn once scrolled to.
        _ = waitFor("settings.addMachine")
        for _ in 0..<5 where !element("settings.version").exists { app.swipeUp() }
        XCTAssertTrue(waitFor("settings.version").exists)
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

    // MARK: - W3d: the last four, the looks, the iPad's keys

    /// The last four terminals are kept (H1.1-5): one left and opened again is the
    /// same terminal, with what was typed in it, not a new one.
    func testAKeptTerminalComesBackAsItWasLeft() {
        waitFor("row.demo-api").tap()
        XCTAssertTrue(waitFor("terminal.view").exists)
        waitFor("key.esc").tap()
        XCTAssertEqual(waitFor("terminal.lastSent").label, "sent 1b")
        if isPad {
            waitFor("row.demo-doc").tap()
            XCTAssertTrue(waitFor("screen.reading").exists)
        } else {
            back()
            XCTAssertTrue(waitFor("row.demo-doc").exists)
        }
        waitFor("row.demo-api").tap()
        XCTAssertTrue(waitFor("terminal.view").exists)
        XCTAssertEqual(waitFor("terminal.lastSent").label, "sent 1b", "the same terminal came back, not a new one")
    }

    /// Settings › Terminal: a look of the Mac's and tighter letters reach the terminal.
    func testTheLookChosenIsTheTerminals() {
        waitFor("row.demo-api").tap()
        XCTAssertEqual(waitFor("terminal.look").label, "night #13151f")
        let before = columns(waitFor("terminal.sizes").label)
        back()
        if isPad { XCTAssertTrue(waitFor("bar.more").exists) }
        waitFor("bar.more").tap()
        app.buttons["Settings"].firstMatch.tap()
        waitFor("settings.terminal").tap()
        app.buttons["Lagoon"].firstMatch.tap()
        let letters = scrolledTo("look.letterSpacing")
        letters.adjust(toNormalizedSliderPosition: 0)
        app.navigationBars.buttons["Settings"].firstMatch.tap()
        app.navigationBars.buttons["Done"].firstMatch.tap()
        waitFor("row.demo-api").tap()
        XCTAssertEqual(waitFor("terminal.look").label, "lagoon #0f1a1f", "the look chosen")
        let after = columns(waitFor("terminal.sizes").label)
        XCTAssertGreaterThan(after, before, "tighter letters fit more columns (patch 2): \(before) then \(after)")
    }

    /// «view 52x40 · tmux …» → 52.
    private func columns(_ sizes: String) -> Int {
        Int(sizes.dropFirst(5).prefix { $0.isNumber }) ?? -1
    }

    /// On an iPad's keyboard, with no terminal on the right, O opens what needs you;
    /// in the terminal the same letter is typed into the session, never taken.
    func testOnIPadTheQueueKeysOpenAndStayOutOfTheTerminal() throws {
        guard isPad else { throw XCTSkip("iPad only") }
        XCTAssertTrue(waitFor("detail.placeholder").exists)
        XCTAssertTrue(waitFor("nextUp.session").label.contains("Retry policy"), waitFor("nextUp.session").label)
        sleep(1)
        app.typeKey("o", modifierFlags: [])
        XCTAssertTrue(waitFor("terminal.view").exists, "O opened the session that needs you")
        app.typeKey("o", modifierFlags: [])
        XCTAssertEqual(waitFor("terminal.lastSent").label, "sent 6f", "in the terminal O is a letter for the session")
        XCTAssertTrue(element("terminal.view").exists)
    }

    /// The Mac's text keys from an iPad's keyboard (the vendored SwiftTerm's patch 3).
    func testOnIPadTheMacsTextKeysReachTheSession() throws {
        guard isPad else { throw XCTSkip("iPad only") }
        waitFor("row.demo-api").tap()
        XCTAssertTrue(waitFor("terminal.view").exists)
        let sent = waitFor("terminal.lastSent")
        app.typeKey(XCUIKeyboardKey.leftArrow.rawValue, modifierFlags: .command)
        XCTAssertEqual(sent.label, "sent 01", "⌘← to the start of the line")
        app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: .command)
        XCTAssertEqual(sent.label, "sent 05", "⌘→ to its end")
        // ⌘⌫ and ⌥⌫ are not here: from XCUITest on the simulator neither reaches the
        // app at all (no press, no key command, measured three ways on 18/10), so
        // what they send is held by the unit test of the mapping, and the keys
        // themselves wait for an iPad's real keyboard (S-J2).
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
