import XCTest

/// «Solo Mac» (W5, §5.3): the app with only a Mac, no `lampd`, no Tailscale.
/// The Mac is `MacSourceTests serve-phone` on the test Mac's loopback: its own
/// ssh server, the pairing window open with a known code, the person's yes
/// given at once, «Terminal and actions from iPhone & iPad» off (Q17).
///
/// What holds: the QR code's link pairs (the Camera app opens it the same
/// way); the Mac's rows arrive through the read key, the one it relays for a
/// node said as that node's; a green row read on the phone is read on the Mac
/// and comes back read; a terminal on the Mac with its switch off is said,
/// never a failure without words.
///
/// Skipped unless the run names the invitation (`LAMPBOARD_MAC_INVITE_B64`, passed
/// on by Scripts/remote-test.sh as `TEST_RUNNER_…`).
final class MacOnlyUITests: XCTestCase {

    var app: XCUIApplication!
    var invite = ""

    override func setUpWithError() throws {
        continueAfterFailure = false
        let encoded = ProcessInfo.processInfo.environment["LAMPBOARD_MAC_INVITE_B64"] ?? ""
        guard let data = Data(base64Encoded: encoded), let value = String(data: data, encoding: .utf8),
              value.hasPrefix("lampboard://pair") else {
            throw XCTSkip("no Mac named for this run (LAMPBOARD_MAC_INVITE_B64)")
        }
        invite = value
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @discardableResult
    private func waitFor(_ identifier: String, timeout: TimeInterval = 20,
                         file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element(identifier)
        XCTAssertTrue(found.waitForExistence(timeout: timeout), "\(identifier) did not appear", file: file, line: line)
        return found
    }

    private func row(_ title: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'row.' AND label CONTAINS %@", title)).firstMatch
    }

    private func waitForRow(_ title: String, toSay words: String, timeout: TimeInterval = 30,
                            file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate { [weak self] _, _ in
            guard let self else { return false }
            let found = self.row(title)
            return found.exists && found.label.contains(words)
        }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: timeout)
        XCTAssertEqual(result, .completed, "the row «\(title)» never said «\(words)»: «\(row(title).exists ? row(title).label : "absent")»",
                       file: file, line: line)
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = (isPad ? "ipad-" : "iphone-") + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testOnlyAMacPairedFromItsCodeServesItsRows() {
        app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-reset-state", "-no-demo", "-open-url", invite]
        app.launch()

        // The link of the QR code: the pairing sheet, the Mac's yes, its machine kept.
        waitFor("pair.paired", timeout: 60)
        shot("w5-paired")
        waitFor("pair.done").tap()

        // Its rows, through the read key: its own two, and the one it relays for a node.
        waitForRow("Example 1", toSay: "done")
        waitForRow("Example 2", toSay: "needs you")
        waitForRow("Example 3", toSay: "example-node")
        shot("w5-mac-rows")

        // A green row read here is read on the Mac, and comes back read.
        row("Example 1").tap()
        XCTAssertTrue(element("screen.reading").waitForExistence(timeout: 10), "green opens the answer to read (Q4)")
        if !isPad {
            let back = app.navigationBars.buttons.element(boundBy: 0)
            if back.waitForExistence(timeout: 5) { back.tap() }
        }
        waitForRow("Example 1", toSay: "resting")

        // The Mac's switch is off (Q17): its terminal is said off, not failed.
        row("Example 2").tap()
        let off = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'off on this Mac' OR label CONTAINS 'iPhone & iPad are off'")).firstMatch
        XCTAssertTrue(off.waitForExistence(timeout: 40), "the Mac's refusal said in words")
        shot("w5-mac-off")

        // Settings › Machines: the Mac among the machines, and the way to pair another.
        if !isPad {
            let back = app.navigationBars.buttons.element(boundBy: 0)
            if back.waitForExistence(timeout: 5) { back.tap() }
        }
        waitFor("bar.more").tap()
        app.buttons["Settings"].firstMatch.tap()
        waitFor("settings.machine.Example Mac")
        waitFor("settings.pairMac")
        shot("w5-settings-machines")
    }

    /// The welcome's found Mac (the list Bonjour fills, given at launch here: the
    /// simulator browses nothing) opens the pairing with the code to type; the
    /// scanner says what to do where there is no camera.
    func testTheWelcomeFindsAMacAndPairsWithItsCode() {
        app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-reset-state", "-no-demo", "-found-mac", "Example Mac||52022|Ab3+/x9Z"]
        app.launch()
        waitFor("empty.found.Example Mac")
        waitFor("empty.pairMac")
        shot("w5-welcome-bonjour")
        waitFor("empty.found.Example Mac").tap()
        waitFor("pair.code")
        waitFor("pair.scan").tap()
        // No scanner on the simulator: the sheet says what to do instead.
        waitFor("pair.noScanner")
        shot("w5-scanner")
        app.navigationBars.buttons["Cancel"].firstMatch.tap()
        waitFor("pair.code")
    }
}
