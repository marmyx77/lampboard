import XCTest

/// W4 from a fake node to this simulator: lampd's amber, sealed by lampd, through
/// the relay's own code (a local instance whose APNs is a recorder), delivered
/// with `simctl push` by Scripts/push-e2e.sh, opened by the Notification Service
/// Extension, shown on the Lock Screen's banner with its real text.
///
/// Needs the harness: LAMPBOARD_PUSH_RELAY (the local relay), LAMPBOARD_PUSH_TOKEN
/// (the token the harness delivers to) and the lampd node's variables. Without
/// them it skips.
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

    /// The bar's menu, then Settings once the menu has settled.
    private func openSettings() {
        waitFor("bar.more").tap()
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        for _ in 0..<10 where !settings.isHittable { usleep(300_000) }
        settings.tap()
    }

    /// A Form's switch: tapped once, then again only if it did not move.
    private func turnOn(_ toggle: XCUIElement) {
        toggle.tap()
        let on = NSPredicate(format: "value == '1'")
        if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: on, object: toggle)], timeout: 4) != .completed {
            toggle.switches.firstMatch.tap()
        }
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
        let line = reveal("notifications.machine.Live node")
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
        let banner = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] 'Waiting for your answer' OR label CONTAINS[c] 'Live node'")).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 240), "no notification with the sealed text reached the Lock Screen")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = (isPad ? "ipad-" : "iphone-") + "push-banner"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertFalse(banner.label.contains("A session is waiting") && !banner.label.contains("Live node"),
                       "the placeholder, not the real text: \(banner.label)")
        // A tap opens the app on that session.
        banner.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "the tap opened LampBoard")
    }
}
