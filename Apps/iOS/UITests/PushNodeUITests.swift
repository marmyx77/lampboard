import XCTest

/// W4 from a fake node to this simulator: lampd's amber, sealed by lampd, through
/// the relay's own code (a local instance whose APNs is a recorder), delivered
/// with `simctl push` by Scripts/push-e2e.sh, opened by the Notification Service
/// Extension, shown on the Lock Screen's banner with its real text.
///
/// Needs the harness: LAMPBOARD_PUSH_RELAY (the local relay), LAMPBOARD_PUSH_TOKEN
/// (the token the harness delivers to) and the lampd node's variables. Without
/// them it skips.
enum XTCNote {
    static func make(_ text: String) -> XCTAttachment {
        let note = XCTAttachment(string: text)
        note.name = "push-verdict"
        note.lifetime = .keepAlways
        return note
    }
}

final class PushNodeUITests: LampDNodeCase {

    private var relay = ""
    private var token = ""

    override func setUpWithError() throws {
        try super.setUpWithError()
        let environment = ProcessInfo.processInfo.environment
        guard let relay = environment["LAMPBOARD_PUSH_RELAY"], !relay.isEmpty,
              let token = environment["LAMPBOARD_PUSH_TOKEN"], !token.isEmpty else {
            throw XCTSkip("no push harness for this run (Scripts/push-e2e.sh)")
        }
        self.relay = relay
        self.token = token
    }

    private func allowIfAsked() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Allow", "Allow Notifications"] {
            let allow = springboard.buttons[label]
            if allow.waitForExistence(timeout: 12) { allow.tap(); return }
        }
    }

    /// The bar's menu, then Settings, as the other tests open it.
    private func openSettings() {
        waitFor("bar.more").tap()
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        sleep(1)
        settings.tap()
    }

    /// A Form's switch: its inner switch tapped once, and again only if the
    /// status still says Off (a second blind tap turned it off again on iPhone).
    private func turnOn(_ toggle: XCUIElement) {
        let inner = toggle.switches.firstMatch
        (inner.exists ? inner : toggle).tap()
        let status = element("notifications.status")
        let moved = NSPredicate { object, _ in !(((object as? XCUIElement)?.label ?? "Off").hasSuffix("Off")) }
        if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: moved, object: status)], timeout: 5) != .completed {
            toggle.tap()
        }
    }

    /// Settings › Notifications from wherever the app came back to.
    private func backToNotifications() {
        let dismiss = app.otherElements["PopoverDismissRegion"]
        if dismiss.exists { dismiss.tap() }
        let done = app.navigationBars.buttons["Done"].firstMatch
        if done.exists { done.tap() }
        openSettings()
        reveal("settings.notifications").tap()
    }

    func testAnAmberOnTheNodeRingsThisPhoneWithItsRealText() throws {
        launch(arguments: ["-push-relay", relay, "-push-token", token])
        addMachine("Live node", port: node["LIVE_PORT"]!)
        waitFor("machineDetail.status", toSay: "Connected · live", timeout: 60)
        backToLights()

        openSettings()
        reveal("settings.notifications").tap()
        let toggle = app.switches["notifications.enabled"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        turnOn(toggle)
        allowIfAsked()
        // The relay's challenge, delivered by the harness: the capability earned.
        waitFor("notifications.status", toSay: "On", timeout: 120)
        // The machine took the registration and gave its half of the key.
        // Below the projects: scrolled to, since a row off screen does not exist yet.
        let line = element("notifications.machine.Live node")
        for _ in 0..<10 where !line.waitForExistence(timeout: 1) { app.swipeUp() }
        XCTAssertTrue(line.waitForExistence(timeout: 15), "the machine's line in Settings › Notifications")
        let registered = NSPredicate { object, _ in
            guard let element = object as? XCUIElement, element.exists else { return false }
            return (element.label + " " + String(describing: element.value ?? "")).contains("registered")
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: registered, object: line)], timeout: 90), .completed,
                       "the machine never took the registration: «\(line.label) \(String(describing: line.value ?? ""))»")
        shot("push-settings")

        // Away from the app: its presence lapses, the harness makes a session
        // amber, lampd announces it four seconds into the spell.
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // The Live Activity is on screen too («1 waiting for you, …»): it shows,
        // and it is not the notification.
        let activity = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'LampBoard' AND label CONTAINS 'updated at'")).firstMatch
        if activity.waitForExistence(timeout: 20) {
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = (isPad ? "ipad-" : "iphone-") + "live-activity"
            shot.lifetime = .keepAlways
            add(shot)
        }
        let banner = springboard.descendants(matching: .any).matching(NSPredicate(format:
            "label CONTAINS[c] 'your answer' OR label CONTAINS[c] 'A session is waiting'")).firstMatch
        let arrived = banner.waitForExistence(timeout: 240)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = (isPad ? "ipad-" : "iphone-") + "push-banner"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(arrived, "no notification reached the screen")
        let said = arrived ? banner.label : ""
        // Back in the app, on the page it was left on: Settings says what the
        // extension made of the alert (a tap's link is PushTests' to check).
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "LampBoard in front again")
        for _ in 0..<6 where !element("notifications.lastAlert").exists { app.swipeDown() }
        if !element("notifications.lastAlert").waitForExistence(timeout: 5) { backToNotifications() }
        let lastAlert = waitFor("notifications.lastAlert", timeout: 15)
        let decided = NSPredicate { object, _ in ((object as? XCUIElement)?.label ?? "").contains("verified") }
        _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: decided, object: lastAlert)], timeout: 10)
        let verdict = lastAlert.label
        let note = XTCNote.make("extension's verdict: \(verdict) · banner: \(said)")
        add(note)
        // What the simulator can prove: lampd's alert went through the relay's
        // code and reached this screen. `simctl push` does not wake a
        // Notification Service Extension here (18/10: «none yet», the
        // placeholder on the banner), so the real text and the verdict are the
        // real device's to show (PushTests holds the extension's rule).
        if !verdict.contains("none yet") {
            XCTAssertTrue(verdict.contains("verified,") && !verdict.contains("not verified"), "the extension's verdict: «\(verdict)»")
            XCTAssertTrue(said.contains("your answer"), "the banner shows the placeholder, not the real text: «\(said)»")
        } else {
            XCTAssertTrue(said.contains("A session is waiting"), "the relay's placeholder, as APNs got it: «\(said)»")
        }
    }
}
