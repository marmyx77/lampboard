import XCTest

/// The phone's actions on a machine with `lampd` (W3c, D179), against the live
/// node of Scripts/lampd-node.sh, set with `fixture.py actions`: a fake `claude`
/// that writes its session file as the real one does, a project with files, a
/// conversation with a message box, one in VS Code for each device.
///
/// Each test leaves the node as a second device's run needs it: what it starts
/// it ends, and what it uses up (a Move, a row taken off) is the device's own.
final class ActionsUITests: LampDNodeCase {

    private var device: String { isPad ? "ipad" : "iphone" }

    /// The live machine added and its column shown, the terminal's words recorded.
    private func ready() {
        launch(arguments: ["-show-sent-bytes"])
        addMachine("Live node", port: node["LIVE_PORT"]!)
        waitFor("machineDetail.status", toSay: "Connected · live", timeout: 60)
        backToLights()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "the node's sessions as rows")
        // Settings' sheet sometimes outlives its Done on a loaded simulator: the column's bar is the sign it went.
        if !element("bar.more").waitForExistence(timeout: 10) {
            let done = app.navigationBars.buttons["Done"].firstMatch
            if done.exists { done.tap() }
            XCTAssertTrue(element("bar.more").waitForExistence(timeout: 15), "back on the column")
        }
    }

    private func row(containing text: String, timeout: TimeInterval = 30) -> XCUIElement {
        let found = rows.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: timeout), "no row says «\(text)»")
        return found
    }

    /// A control tapped once it can be: a menu's item exists before its
    /// animation ends, and a tap then lands nowhere.
    private func hit(_ identifier: String, timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) {
        let found = waitFor(identifier, timeout: timeout, file: file, line: line)
        // Not `isHittable`: a menu's item still animating fails that query outright.
        usleep(700_000)
        found.tap()
    }

    /// An item of a menu that leads somewhere, tapped again when the first tap
    /// opened nothing (the simulator drops a tap now and then while a menu animates).
    private func open(_ item: String, from button: String, until expected: String,
                      file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<3 {
            hit(button, file: file, line: line)
            hit(item, file: file, line: line)
            if element(expected).waitForExistence(timeout: 12) { return }
            // A menu left open is closed before trying again.
            if element(item).exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap() }
            // Late, not missed: a sheet that comes up on a loaded Mac covers the button
            // the next try would wait for (node-run, 30 November: «bar.more did not appear»).
            // Misread: that run's video shows More open with a keyboard and taking no tap
            // for fifty seconds, the form's keyboard left behind (see AddMachineView.field).
            if element(expected).waitForExistence(timeout: 20) { return }
        }
        XCTFail("\(item) never led to \(expected)", file: file, line: line)
    }

    private func menu(_ row: XCUIElement, _ title: String, under submenu: String? = nil) {
        // A long press that became a drag, or a menu still opening, shows no item: once more.
        for attempt in 0..<2 {
            row.press(forDuration: 1.2)
            if let submenu {
                // Not the column's own «More» (⋯), which the iPad keeps on screen beside the menu.
                let more = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != 'bar.more'", submenu)).firstMatch
                guard more.waitForExistence(timeout: 5) else { continue }
                usleep(300_000)
                more.tap()
            }
            let item = app.buttons[title].firstMatch
            if item.waitForExistence(timeout: 5) {
                usleep(300_000)
                item.tap()
                return
            }
            if attempt == 0 { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap() }
        }
        XCTFail("no «\(title)» in the row's menu")
    }

    private func screenSays(_ text: String, timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line) {
        waitFor("terminal.screen", toSay: text, timeout: timeout, file: file, line: line)
    }

    private func noteSays(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 45), "no word from the action", file: file, line: line)
        let said = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
        XCTAssertTrue(said.contains(text), "the action said «\(said)», not «\(text)»", file: file, line: line)
        alert.buttons["OK"].tap()
    }

    // MARK: -

    /// New session (H1.4-8): the form, Claude Code started in tmux on the node,
    /// its terminal open; then its row, and End closes it (D168).
    func testANewSessionStartsInTmuxAndEndsFromItsRow() throws {
        ready()
        open("bar.newSession", from: "bar.more", until: "new.folder")
        replace(waitFor("new.folder"), with: "/home/dev/work/uinew-\(device)")
        let bypass = element("new.permission.bypass")
        for _ in 0..<4 where !bypass.exists { app.swipeUp() }
        XCTAssertTrue(bypass.waitForExistence(timeout: 5), "Bypass is offered")
        XCTAssertFalse(bypass.isEnabled, "and waits for the Mac (W5)")
        hit("new.start")
        waitFor("screen.live", timeout: 45)
        let id = waitFor("live.session").label
        XCTAssertEqual(id.count, 36, "the conversation's id, chosen by the app: \(id)")
        // The fake `claude` says it started a new conversation under that id.
        screenSays("new")
        shot("action-new-session")
        // Back to the column on the iPhone; on the iPad it is beside the terminal
        // (its bar's first button is the column's Edit).
        if !isPad { app.navigationBars.buttons.element(boundBy: 0).tap() }

        // Its row, by the id the app chose, once the machine reports it: at the
        // foot of the column, a new row comes last in the person's order.
        let started = element("row." + String(id.prefix(8)))
        let deadline = Date().addingTimeInterval(60)
        while !started.exists, Date() < deadline {
            app.swipeUp()
            sleep(2)
        }
        XCTAssertTrue(started.exists, "its row arrived")
        menu(started, "End session…")
        waitFor("confirm.end").tap()
        noteSays("Ended")
        XCTAssertTrue(started.waitForNonExistence(timeout: 30), "its row went with it")
    }

    /// Move to LampBoard (L.H3): the VS Code conversation ends there and goes on
    /// in tmux, in its terminal here.
    func testAConversationInVSCodeMovesToTmux() throws {
        ready()
        let editor = row(containing: "site-\(device)")
        menu(editor, "Move to LampBoard…")
        waitFor("confirm.move").tap()
        waitFor("screen.live", timeout: 60)
        screenSays("--resume")
        shot("action-move")
    }

    /// `@name message` (H1.6-4): from the search, into the conversation's box.
    func testAMessageFromTheSearchIsSent() throws {
        ready()
        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 3) { app.swipeDown() }
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("@docs Example message from the phone")
        waitFor("search.send.b2000000").tap()
        noteSays("Sent to docs")
    }

    /// A background session opens with `claude attach` (L.A8), one at a time.
    func testABackgroundSessionOpensWithClaudeAttach() throws {
        ready()
        row(containing: "batch").tap()
        waitFor("screen.terminal")
        screenSays("attached job-example-1")
        shot("action-attach")
    }

    /// The project beside a session: its files and Markdown (H1.7-1, H1.7-2), an
    /// attachment copied by SFTP and cited without Enter (H1.2-9), a shell (H1.7-4).
    func testTheProjectBesideASession() throws {
        ready()
        row(containing: "api").tap()
        waitFor("screen.terminal")
        // A citation goes in as a paste: tmux's pane echoes it.
        let cited = element("terminal.screen")
        for _ in 0..<2 where !cited.label.contains("@.lampboard/allegati/example-note") {
            hit("terminal.project")
            hit("terminal.attachTest")
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS '@.lampboard/allegati/example-note'"),
                                                                object: cited)], timeout: 45)
        }
        screenSays("@.lampboard/allegati/example-note", timeout: 5)

        open("terminal.files", from: "terminal.project", until: "screen.files")
        waitFor("files.README.md", timeout: 30).tap()
        let heading = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Example API'")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 30), "the README drawn as Markdown")
        shot("action-markdown")
        waitFor("file.cite").tap()
        screenSays("@README.md")

        open("terminal.shell", from: "terminal.project", until: "screen.live")
        screenSays("work/api")
        shot("action-shell")
    }

    /// Projects (H1.1-4): the machine's, a folder kept by its service, a project's
    /// past conversations, a new session there.
    func testProjectsAreTheMachinesAndKeptThere() throws {
        ready()
        open("bar.projects", from: "bar.more", until: "projects.api")
        for _ in 0..<3 where !element("screen.project").exists {
            if element("projects.api").exists { hit("projects.api", timeout: 30) }
            _ = element("screen.project").waitForExistence(timeout: 12)
        }
        waitFor("screen.project")
        let keep = element("project.attach"), drop = element("project.detach")
        XCTAssertTrue(keep.waitForExistence(timeout: 20) || drop.exists, "keep or remove, as the machine says")
        let wasKept = drop.exists
        (wasKept ? drop : keep).tap()
        // Remove from Projects… asks first (P9).
        if wasKept { hit("project.detach.confirm", timeout: 20) }
        XCTAssertTrue(element(wasKept ? "project.attach" : "project.detach").waitForExistence(timeout: 20),
                      "the machine's service kept the change")
        hit("project.resume")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'resume.'"))
                        .firstMatch.waitForExistence(timeout: 30), "the project's past conversations")
        shot("action-resume")
    }

    /// «Remove this row» (L.B13): through the read key, kept by lampd; the
    /// row goes until its session speaks again.
    func testARowTakenOffTheListGoes() throws {
        ready()
        let target = row(containing: "spare-\(device)")
        menu(target, "Remove this row", under: "More")
        XCTAssertTrue(target.waitForNonExistence(timeout: 30), "taken off by the machine")
    }
}
