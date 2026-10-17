import CryptoKit
import XCTest

/// The app against `lampd` (W3b of the mobile plan): two fake Linux machines
/// from Scripts/lampd-node.sh, with this run's keys authorised by `lampd devices
/// add` as the owner of a machine does it (gesture 17).
///
///   live    lampd's service runs; one session changes every few seconds
///   files   lampd is installed and its service stopped
///
/// What holds: the lights come through the read key and never ask for Face ID
/// (on the simulator, the action key's unlocks are counted: each would be a
/// prompt on a phone); a live machine is heard as it changes; a stopped service
/// says «reading files»; a read key the machine does not know falls back to the
/// action key and says so.
///
/// Skipped unless the run names the nodes (`lampd-node.sh env`, passed on by
/// Scripts/remote-test.sh as `TEST_RUNNER_…`).
final class LampDNodeUITests: XCTestCase {

    private var app: XCUIApplication!
    private var node: [String: String] = [:]

    override func setUpWithError() throws {
        continueAfterFailure = false
        let environment = ProcessInfo.processInfo.environment
        for name in ["HOST", "LIVE_PORT", "FILES_PORT", "USER", "READ_KEY", "ACTION_KEY", "FINGERPRINT"] {
            guard let value = environment["LAMPBOARD_LAMPD_NODE_" + name], !value.isEmpty else {
                throw XCTSkip("no lampd node named for this run (LAMPBOARD_LAMPD_NODE_\(name))")
            }
            node[name] = value
        }
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func launch(readKey: String? = nil, showSentBytes: Bool = false, faceIDSeconds: Int? = nil) {
        app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-reset-state", "-no-demo"] + (showSentBytes ? ["-show-sent-bytes"] : [])
        if let faceIDSeconds { app.launchEnvironment["LAMPBOARD_TEST_FACE_ID_SECONDS"] = String(faceIDSeconds) }
        app.launchEnvironment["LAMPBOARD_TEST_READ_KEY"] = readKey ?? node["READ_KEY"]
        app.launchEnvironment["LAMPBOARD_TEST_ACTION_KEY"] = node["ACTION_KEY"]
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

    private func waitFor(_ identifier: String, toSay text: String, timeout: TimeInterval,
                         file: StaticString = #filePath, line: UInt = #line) {
        let found = element(identifier)
        let predicate = NSPredicate { object, _ in
            guard let element = object as? XCUIElement, element.exists else { return false }
            return element.label.contains(text)
        }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: found)], timeout: timeout)
        XCTAssertEqual(result, .completed, "\(identifier) never said «\(text)»: «\(found.exists ? found.label : "absent")»",
                       file: file, line: line)
    }

    /// An element further down a form: scrolled to, since a row off screen does not exist yet.
    @discardableResult
    private func reveal(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element(identifier)
        for _ in 0..<8 where !(found.exists && found.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(found.waitForExistence(timeout: 5), "\(identifier) is not on the screen", file: file, line: line)
        return found
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = (isPad ? "ipad-" : "iphone-") + name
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

    /// Settings › Add a Machine, its host key confirmed; left on its screen.
    private func addMachine(_ name: String, port: String) {
        waitFor("empty.machines").tap()
        waitFor("settings.addMachine").tap()
        replace(waitFor("machine.name"), with: name)
        replace(waitFor("machine.host"), with: node["HOST"]!)
        replace(waitFor("machine.port"), with: port)
        replace(waitFor("machine.user"), with: node["USER"]!)
        waitFor("machine.save").tap()
        let fingerprint = waitFor("machine.fingerprint", timeout: 30)
        XCTAssertEqual(fingerprint.label, node["FINGERPRINT"], "the key the machine presents")
        reveal("machine.trust").tap()
        waitFor("settings.machine.\(name)").tap()
    }

    private func backToLights() {
        let back = app.navigationBars.buttons["Settings"].firstMatch
        if back.waitForExistence(timeout: 3) { back.tap() } else { app.navigationBars.buttons.element(boundBy: 0).tap() }
        let done = app.navigationBars.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
    }

    private var rows: XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'row.'"))
    }

    private var notice: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'issue.machine-'")).firstMatch
    }

    /// What the row of the session in tmux «api» says now, or that it is not shown.
    private func apiRow() -> String {
        let row = rows.matching(NSPredicate(format: "label CONTAINS 'api'")).firstMatch
        return row.exists ? row.label : "absent"
    }

    /// The terminal's size as the view draws it and as tmux gives it to this
    /// phone's client agree (`terminal.sizes`: «view 52x40 · tmux 52x40»).
    private func waitForSizesToAgree(_ moment: String, timeout: TimeInterval = 25,
                                     file: StaticString = #filePath, line: UInt = #line) {
        let found = element("terminal.sizes")
        let predicate = NSPredicate { object, _ in
            guard let element = object as? XCUIElement, element.exists else { return false }
            return Self.sizesAgree(element.label)
        }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: found)], timeout: timeout)
        XCTAssertEqual(result, .completed, "\(moment): tmux draws for another size than the view's: «\(found.exists ? found.label : "absent")»",
                       file: file, line: line)
    }

    static func sizesAgree(_ label: String) -> Bool {
        let parts = label.components(separatedBy: " · ")
        guard parts.count == 2, parts[0].hasPrefix("view "), parts[1].hasPrefix("tmux ") else { return false }
        let view = parts[0].dropFirst(5), tmux = parts[1].dropFirst(5)
        return !view.isEmpty && view.contains("x") && view == tmux
    }

    /// The terminal of the session in tmux «api»: its row leads there unless its
    /// lamp is green (Q4), and the node flips it every six seconds.
    private func openApiTerminal() {
        for _ in 0..<6 {
            let row = rows.matching(NSPredicate(format: "label CONTAINS 'api'")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 30), "the session in tmux «api» as a row")
            row.tap()
            if element("screen.terminal").waitForExistence(timeout: 5) { return }
            let back = app.navigationBars.buttons.element(boundBy: 0)
            if back.exists { back.tap() }
            sleep(6)
        }
        XCTFail("the row of «api» never led to its terminal")
    }

    // MARK: -

    /// Build 6 on a real iPhone: tmux drew for 80 columns on a 52-column screen, so
    /// every line spilled into the next («the first characters do not scroll»).
    /// tmux gives this phone's client the terminal's own size from the attach on,
    /// and after the keyboard goes down and up, and after a rotation. Seen red on
    /// build 6's code: «view 52x26 · tmux 80x25».
    func testTmuxDrawsForTheTerminalOnScreen() throws {
        // Face ID holds the attach as on a phone: the view lays itself out and the
        // keyboard comes up before the terminal is there.
        launch(showSentBytes: true, faceIDSeconds: 3)
        addMachine("Live node", port: node["LIVE_PORT"]!)
        waitFor("machineDetail.status", toSay: "Connected · live", timeout: 60)
        backToLights()
        openApiTerminal()
        waitFor("terminal.view", timeout: 20)
        waitForSizesToAgree("attached")
        shot("terminal-sizes")
        if !isPad {
            waitFor("key.keyboard").tap()
            waitForSizesToAgree("keyboard down")
            waitFor("key.keyboard").tap()
            waitForSizesToAgree("keyboard up again")
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForSizesToAgree("landscape")
        XCUIDevice.shared.orientation = .portrait
        waitForSizesToAgree("portrait again")
    }

    /// lampd's service runs: the machine is live through the read key, it is heard
    /// as it changes with no pull, and Face ID is never asked.
    func testLampdIsHeardLiveThroughTheReadKeyWithoutFaceID() throws {
        launch()
        addMachine("Live node", port: node["LIVE_PORT"]!)
        waitFor("machineDetail.status", toSay: "Connected · live", timeout: 60)
        waitFor("machineDetail.faceIdAsks", toSay: "Action key used 0 times · Face ID asked 0 times", timeout: 5)

        // Gesture 17 as the screen gives it: one line with this phone's two keys.
        let gesture = reveal("machineDetail.gesture").label
        XCTAssertTrue(gesture.hasPrefix("lampd devices add --name '"), gesture)
        let readKey = reveal("machineDetail.readKey").label
        let actionKey = reveal("machineDetail.actionKey").label
        XCTAssertTrue(readKey.hasPrefix("ecdsa-sha2-nistp256 ") && actionKey.hasPrefix("ecdsa-sha2-nistp256 "))
        XCTAssertNotEqual(readKey, actionKey, "two keys")
        XCTAssertTrue(gesture.contains("--read '\(readKey)'"), gesture)
        XCTAssertTrue(gesture.contains("--action '\(actionKey)'"), gesture)
        shot("lampd-machine")
        backToLights()

        // The rows, and no notice: nothing is read from the files over ssh here.
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "the node's sessions as rows")
        sleep(2)
        XCTAssertFalse(notice.exists && notice.label.contains("session files"), notice.label)
        XCTAssertFalse(notice.exists && notice.label.contains("reading files"), notice.label)
        shot("lampd-lights")

        // Heard as it changes: the node flips the session in «api» every six
        // seconds, lampd looks every five, and nobody touches the screen.
        var seen = [apiRow()]
        let deadline = Date().addingTimeInterval(40)
        while seen.count < 3, Date() < deadline {
            sleep(1)
            let now = apiRow()
            if now != seen.last { seen.append(now) }
        }
        XCTAssertGreaterThanOrEqual(seen.count, 3, "the row changed on its own twice: \(seen)")

        // And still no Face ID after all of it.
        waitFor("bar.more").tap()
        app.buttons["Settings"].firstMatch.tap()
        waitFor("settings.machine.Live node").tap()
        waitFor("machineDetail.faceIdAsks", toSay: "Action key used 0 times · Face ID asked 0 times", timeout: 5)
    }

    /// lampd's service is stopped: lampd v1-stdio reads the files itself, the
    /// strip says «reading files», and Face ID is never asked.
    func testAStoppedServiceSaysReadingFilesAndStillAsksNoFaceID() throws {
        launch()
        addMachine("Files node", port: node["FILES_PORT"]!)
        waitFor("machineDetail.status", toSay: "Connected · reading files", timeout: 60)
        waitFor("machineDetail.faceIdAsks", toSay: "Action key used 0 times · Face ID asked 0 times", timeout: 5)
        backToLights()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "the lights, read from the files")
        XCTAssertTrue(notice.waitForExistence(timeout: 10), "the strip says how they are read")
        XCTAssertTrue(notice.label.contains("reading files"), notice.label)
        shot("lampd-reading-files")
    }

    /// A read key the machine never authorised: the lights come with the action
    /// key, as before lampd, and the strip says why instead of being silent.
    func testAReadKeyTheMachineDoesNotKnowFallsBackAndSaysSo() throws {
        let stranger = P256.Signing.PrivateKey().rawRepresentation.base64EncodedString()
        launch(readKey: stranger)
        addMachine("Live node", port: node["LIVE_PORT"]!)
        waitFor("machineDetail.status", toSay: "lights from session files", timeout: 90)
        waitFor("machineDetail.status", toSay: "read key", timeout: 5)
        XCTAssertFalse(element("machineDetail.faceIdAsks").label.contains("Action key used 0 times"),
                       "read with the action key, as before lampd")
        backToLights()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "the lights, read with the action key")
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        XCTAssertTrue(notice.label.contains("does not take this phone's read key"), notice.label)
        shot("lampd-read-key-refused")
    }
}
