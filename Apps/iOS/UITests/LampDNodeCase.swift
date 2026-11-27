import XCTest

/// What every test against the fake nodes of Scripts/lampd-node.sh needs: the
/// nodes named for the run, the app launched with this run's keys, a machine
/// added and its host key confirmed, and the waits.
class LampDNodeCase: XCTestCase {

    var app: XCUIApplication!
    var node: [String: String] = [:]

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

    var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    func launch(readKey: String? = nil, arguments: [String] = [], environment: [String: String] = [:]) {
        app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-reset-state", "-no-demo"] + arguments
        for (name, value) in environment { app.launchEnvironment[name] = value }
        app.launchEnvironment["LAMPBOARD_TEST_READ_KEY"] = readKey ?? node["READ_KEY"]
        app.launchEnvironment["LAMPBOARD_TEST_ACTION_KEY"] = node["ACTION_KEY"]
        app.launch()
    }

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @discardableResult
    func waitFor(_ identifier: String, timeout: TimeInterval = 15,
                         file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element(identifier)
        XCTAssertTrue(found.waitForExistence(timeout: timeout), "\(identifier) did not appear", file: file, line: line)
        return found
    }

    func waitFor(_ identifier: String, toSay text: String, timeout: TimeInterval,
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
    func reveal(_ identifier: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element(identifier)
        for _ in 0..<8 where !(found.exists && found.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(found.waitForExistence(timeout: 5), "\(identifier) is not on the screen", file: file, line: line)
        return found
    }

    func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = (isPad ? "ipad-" : "iphone-") + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func replace(_ field: XCUIElement, with text: String) {
        field.tap()
        // A tap that lands while the form still moves leaves the field without the keyboard.
        for _ in 0..<3 where !((field.value(forKey: "hasKeyboardFocus") as? Bool) ?? true) {
            sleep(1)
            field.tap()
        }
        if let current = field.value as? String, !current.isEmpty, current != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        field.typeText(text)
    }

    /// Settings › Add a Machine, its host key confirmed; left on its screen.
    func addMachine(_ name: String, port: String) {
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

    func backToLights() {
        let back = app.navigationBars.buttons["Settings"].firstMatch
        if back.waitForExistence(timeout: 3) { back.tap() } else { app.navigationBars.buttons.element(boundBy: 0).tap() }
        let done = app.navigationBars.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
    }

    var rows: XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'row.'"))
    }

    var notice: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'issue.machine-'")).firstMatch
    }

}
