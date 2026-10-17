import XCTest

/// The app against a real machine: the fake node of the mobile plan, a container
/// with OpenSSH, tmux and a pretend Claude Code, never a person's own sessions.
///
/// Skipped unless the run names the node (Scripts/remote-test.sh passes these on
/// as `TEST_RUNNER_…`):
///   LAMPBOARD_FAKE_NODE_HOST, _PORT, _USER   where it answers
///   LAMPBOARD_FAKE_NODE_KEY                  a raw P-256 key in base64, already in
///                                            the node's authorized_keys
///   LAMPBOARD_FAKE_NODE_FINGERPRINT          its host key, as ssh-keygen -l prints it
final class FakeNodeUITests: XCTestCase {

    private var app: XCUIApplication!
    private var node: [String: String] = [:]

    override func setUpWithError() throws {
        continueAfterFailure = false
        let environment = ProcessInfo.processInfo.environment
        for name in ["HOST", "PORT", "USER", "KEY", "FINGERPRINT"] {
            guard let value = environment["LAMPBOARD_FAKE_NODE_" + name], !value.isEmpty else {
                throw XCTSkip("no fake node named for this run (LAMPBOARD_FAKE_NODE_\(name))")
            }
            node[name] = value
        }
        app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-reset-state", "-no-demo", "-show-sent-bytes"]
        app.launchEnvironment["LAMPBOARD_TEST_ACTION_KEY"] = node["KEY"]
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @discardableResult
    private func waitFor(_ identifier: String, timeout: TimeInterval = 15,
                         file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element(identifier)
        XCTAssertTrue(found.waitForExistence(timeout: timeout), "\(identifier) did not appear", file: file, line: line)
        return found
    }

    /// Waits until the element's label contains `text`. The screen's text has one
    /// line per row: a word the terminal wrapped at its width is split across two,
    /// so the rows are joined before looking (a long prompt line wraps on any device).
    private func waitFor(_ identifier: String, toSay text: String, timeout: TimeInterval,
                         file: StaticString = #filePath, line: UInt = #line) {
        let found = element(identifier)
        let predicate = NSPredicate { object, _ in
            guard let element = object as? XCUIElement, element.exists else { return false }
            return element.label.replacingOccurrences(of: "\n", with: "").contains(text)
        }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: found)
        let result = XCTWaiter.wait(for: [expectation], timeout: timeout)
        XCTAssertEqual(result, .completed, "\(identifier) never said «\(text)»: «\(found.exists ? found.label.suffix(300) : "absent")»",
                       file: file, line: line)
    }

    /// An element further down a form: scrolled to, since a row off screen does not exist yet.
    private func reveal(_ identifier: String) -> XCUIElement {
        let found = element(identifier)
        for _ in 0..<8 where !(found.exists && found.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(found.waitForExistence(timeout: 5), "\(identifier) is not on the screen")
        return found
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func replace(_ field: XCUIElement, with text: String) {
        field.tap()
        if let current = field.value as? String, !current.isEmpty, current != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        field.typeText(text)
    }

    /// Add the machine, confirm its key, see its row, open its terminal, type, see the
    /// echo; in the background the phone gives tmux's size back, and comes back.
    func testAMachineFromItsKeyToItsTerminal() throws {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad

        // Settings › Machines › Add a machine.
        waitFor("empty.machines").tap()
        waitFor("settings.addMachine").tap()
        replace(waitFor("machine.name"), with: "Fake node")
        replace(waitFor("machine.host"), with: node["HOST"]!)
        replace(waitFor("machine.port"), with: node["PORT"]!)
        replace(waitFor("machine.user"), with: node["USER"]!)
        waitFor("machine.save").tap()

        // The host key, shown and confirmed before anything is sent.
        let fingerprint = waitFor("machine.fingerprint", timeout: 30)
        XCTAssertEqual(fingerprint.label, node["FINGERPRINT"], "the key the machine presents")
        shot(isPad ? "ipad-add-machine-fingerprint" : "iphone-add-machine-fingerprint")
        reveal("machine.trust").tap()

        // Its screen: the condition, the phone's key.
        let entry = waitFor("settings.machine.Fake node")
        entry.tap()
        waitFor("machineDetail.status", toSay: "session files", timeout: 60)
        XCTAssertTrue(reveal("machineDetail.actionKey").label.hasPrefix("ecdsa-sha2-nistp256 "))
        shot(isPad ? "ipad-machine" : "iphone-machine")
        let back = app.navigationBars.buttons["Settings"].firstMatch
        if back.waitForExistence(timeout: 3) { back.tap() } else { app.navigationBars.buttons.element(boundBy: 0).tap() }
        XCTAssertTrue(waitFor("settings.addMachine").exists, "back in Settings")
        let done = app.navigationBars.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()

        // Its row, read over ssh, with what that cannot show said above it.
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'row.'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 60), "the fake node's session as a row")
        XCTAssertTrue(rows.firstMatch.label.contains("would not show"), rows.firstMatch.label)
        let notice = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'issue.machine-'")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        XCTAssertTrue(notice.label.contains("state from session files"), notice.label)
        shot(isPad ? "ipad-machine-lights" : "iphone-machine-lights")

        // Its terminal: tmux on the node, the pretend Claude's prompt, an echo.
        rows.firstMatch.tap()
        waitFor("terminal.view", timeout: 20)
        waitFor("terminal.screen", toSay: "❯", timeout: 60)
        let word = "lampboard\(Int.random(in: 1000...9999))"
        app.typeText(word)
        waitFor("terminal.screen", toSay: word, timeout: 15)
        XCTAssertTrue(waitFor("terminal.lastSent").label.hasPrefix("sent "), "the bytes went to the PTY")
        shot(isPad ? "ipad-machine-terminal" : "iphone-machine-terminal")

        // Q7: in the background the phone's client lets go of the size and detaches.
        XCUIDevice.shared.press(.home)
        sleep(15)  // long enough for the node's own `tmux list-clients` to see it gone
        app.activate()
        waitFor("terminal.sizeRule", toSay: "released 1 of 1", timeout: 15)
        // Back in front: attached again. The screen still holds what it drew before
        // the background, so only a new word's echo proves the new client is there.
        let connecting = element("terminal.connecting")
        if connecting.exists {
            XCTAssertTrue(connecting.waitForNonExistence(timeout: 30), "the terminal never attached again")
        }
        XCTAssertFalse(element("terminal.closed").exists, "coming back is not «the session ended»")
        let again = "back\(Int.random(in: 1000...9999))"
        app.typeText(again)
        waitFor("terminal.screen", toSay: again, timeout: 20)
        XCTAssertFalse(element("terminal.closed").exists, "the terminal is still open after the echo")
    }
}
