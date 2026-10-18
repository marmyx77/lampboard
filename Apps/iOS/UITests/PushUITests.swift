import XCTest

/// Notifications from the side a person sees (W4): permission, the relay's
/// proof of possession, the status Settings shows.
///
/// With nothing named, the app talks to the public relay (push.lampboard.site)
/// with the token APNs gives the simulator: the whole chain, relay to APNs to
/// this simulator and back. `LAMPBOARD_PUSH_RELAY` and `LAMPBOARD_PUSH_TOKEN`
/// point it at a check's own relay instead, whose silent push the check
/// delivers with `simctl push`.
final class PushUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func launch() {
        app = XCUIApplication()
        var arguments = ["-ui-testing", "-reset-state", "-demo-frozen-at", "30"]
        let environment = ProcessInfo.processInfo.environment
        if let relay = environment["LAMPBOARD_PUSH_RELAY"], !relay.isEmpty { arguments += ["-push-relay", relay] }
        if let token = environment["LAMPBOARD_PUSH_TOKEN"], !token.isEmpty { arguments += ["-push-token", token] }
        app.launchArguments = arguments
        app.launch()
    }

    private func openNotifications() {
        let more = element("bar.more")
        XCTAssertTrue(more.waitForExistence(timeout: 15))
        more.tap()
        app.buttons["Settings"].firstMatch.tap()
        let row = element("settings.notifications")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
    }

    /// iOS asks once; the button may come before or after the switch settles.
    private func allowIfAsked() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Allow", "Allow Notifications"] {
            let allow = springboard.buttons[label]
            if allow.waitForExistence(timeout: 12) { allow.tap(); return }
        }
    }

    private func status(becomes text: String, within seconds: TimeInterval) -> String {
        let status = element("notifications.status")
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if status.exists, String(describing: status.value ?? status.label).contains(text) || status.label.contains(text) { break }
            sleep(1)
        }
        return [status.label, String(describing: status.value ?? "")].joined(separator: " | ")
    }

    func testThisPhoneEarnsTheRelaysCapability() {
        launch()
        openNotifications()
        let toggle = app.switches["notifications.enabled"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        toggle.tap()
        let on = NSPredicate(format: "value == '1'")
        if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: on, object: toggle)], timeout: 4) != .completed {
            toggle.switches.firstMatch.tap()
        }
        allowIfAsked()
        let said = status(becomes: "On", within: 120)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "notifications-status"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(said.contains("On"), "the relay never vouched for this simulator: «\(said)»")
    }
}
