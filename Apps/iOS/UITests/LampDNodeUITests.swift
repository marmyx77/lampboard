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
final class LampDNodeUITests: LampDNodeCase {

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

    /// «7 412» → 412: the count of frames timed, then the milliseconds.
    static func milliseconds(_ label: String) -> Int? {
        let parts = label.split(separator: " ")
        return parts.count == 2 ? Int(parts[1]) : nil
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
    /// and after the keyboard goes down and up, and after a rotation. On the
    /// simulator build 6's code passed this too, Face ID delay and all: the red is
    /// TerminalSizeTests'; this is the end-to-end guard.
    func testTmuxDrawsForTheTerminalOnScreen() throws {
        // Face ID holds the attach as on a phone: the view lays itself out and the
        // keyboard comes up before the terminal is there.
        launch(arguments: ["-show-sent-bytes"], environment: ["LAMPBOARD_TEST_FACE_ID_SECONDS": "3"])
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

    /// W3's exit, on the app: twenty trips to the background and back with a
    /// terminal open leave one tmux client, this phone's current one (no orphan),
    /// and each time the first frame comes back quickly: the median under the 1.5 s
    /// the plan holds the phone to (measured from the app back in front to the
    /// first bytes of tmux on screen). Then a terminal left (parked) and opened
    /// again: still one client.
    func testTwentyTripsToTheBackgroundLeaveNoOrphanAndComeBackQuickly() throws {
        launch(arguments: ["-show-sent-bytes"])
        addMachine("Live node", port: node["LIVE_PORT"]!)
        waitFor("machineDetail.status", toSay: "Connected · live", timeout: 60)
        backToLights()
        openApiTerminal()
        waitFor("terminal.view", timeout: 20)
        waitForSizesToAgree("attached")
        var frames: [Int] = []
        let frame = element("terminal.firstFrame")
        for trip in 1...20 {
            let before = frame.exists ? frame.label : "-"
            XCUIDevice.shared.press(.home)
            _ = app.wait(for: .runningBackgroundSuspended, timeout: 5) || app.wait(for: .runningBackground, timeout: 1)
            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "trip \(trip): back in front")
            let changed = NSPredicate { object, _ in
                guard let element = object as? XCUIElement, element.exists else { return false }
                return element.label != before && Self.milliseconds(element.label) != nil
            }
            let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: changed, object: frame)], timeout: 20)
            XCTAssertEqual(result, .completed, "trip \(trip): the terminal never drew again («\(frame.label)»)")
            if let ms = Self.milliseconds(frame.label) { frames.append(ms) }
        }
        waitForSizesToAgree("after twenty trips")
        waitFor("terminal.clients", toSay: "1", timeout: 20)
        XCTAssertEqual(element("terminal.clients").label, "1", "one client on the machine's tmux: this phone's, no orphan")
        let sorted = frames.sorted()
        let median = sorted.isEmpty ? Int.max : sorted[sorted.count / 2]
        let summary = "first frame after each trip (ms): \(frames); median \(median), max \(sorted.last ?? -1)"
        let note = XCTAttachment(string: summary)
        note.name = (isPad ? "ipad-" : "iphone-") + "first-frame"
        note.lifetime = .keepAlways
        add(note)
        print(summary)
        XCTAssertEqual(frames.count, 20, "a first frame for every trip")
        XCTAssertLessThan(median, 1_500, summary)

        // Left and opened again: the kept terminal attaches again, one client still.
        if isPad {
            waitFor("terminal.read").tap()
        } else {
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
        sleep(2)
        openApiTerminal()
        waitForSizesToAgree("opened again")
        waitFor("terminal.clients", toSay: "1", timeout: 20)
        XCTAssertEqual(element("terminal.clients").label, "1", "the parked client was given back, not left beside the new one")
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

    /// Node-run, 30 November, iPhone: right after a machine was added, More opened
    /// with a keyboard nobody asked for and then took no tap for fifty seconds, so
    /// neither Settings nor New session came. The machine's form had been left with
    /// its User field holding the keyboard while the form waited for the host key.
    /// No waits here beyond the menu's own: the first tap on an item answers.
    func testMoreAnswersRightAfterAMachineIsAdded() throws {
        launch()
        addMachine("Live node", port: node["LIVE_PORT"]!)
        waitFor("machineDetail.status", toSay: "Connected", timeout: 60)
        backToLights()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "the node's sessions as rows")
        // Who holds the keyboard, as the app itself says it (`-ui-testing`'s probe).
        let probe = { (id: String) -> String in self.element(id).exists ? self.element(id).label : "no probe" }
        sleep(1)
        let before = probe("debug.responder"), letGo = probe("debug.resigned"), asked = probe("debug.rootAsked")
        print("RESPONDER before More: \(before) | let go: \(letGo)")
        waitFor("bar.more").tap()
        let settings = app.buttons.matching(NSPredicate(format: "identifier == 'gearshape' AND label == 'Settings'")).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "More opened its menu")
        let focused = app.descendants(matching: .any).matching(NSPredicate(format: "hasKeyboardFocus == true"))
            .allElementsBoundByIndex.map { "\($0.elementType.rawValue):\($0.identifier)" }
        let keyboard = app.keyboards.firstMatch.waitForExistence(timeout: 2)
        print("RESPONDER with the menu: \(probe("debug.responder")) | keyboard: \(keyboard)")
        XCTAssertFalse(keyboard, "a keyboard came up with the menu; focus on: \(focused); "
                       + "before More: \(before); root asked: \(asked); let go: \(letGo); with the menu: \(probe("debug.responder"))")
        usleep(700_000)
        settings.tap()
        XCTAssertTrue(element("settings.machine.Live node").waitForExistence(timeout: 10),
                      "Settings opened from the menu on the first tap")
    }
}
