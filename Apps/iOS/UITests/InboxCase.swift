import XCTest

/// What every test of the Inbox on the demo needs: the app on its invented Registro
/// (no network), an item opened, a wait for words. iPhone and iPad.
class InboxCase: XCTestCase {

    var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }

    var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// - Parameter how: how the demo's Inbox behaves (`-demo-inbox`).
    func launch(_ how: String = "", reset: Bool = true, arguments: [String] = [], tab: Bool = true) {
        app = XCUIApplication()
        app.launchArguments = ["-demo-frozen-at", "30", "-ui-testing", "-demo"] + (reset ? ["-reset-state"] : [])
            + (how.isEmpty ? [] : ["-demo-inbox", how]) + arguments
        app.launch()
        if tab { self.tab("Inbox").tap(); waitFor("inbox.lead") }
    }

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @discardableResult
    func waitFor(_ identifier: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element(identifier)
        XCTAssertTrue(found.waitForExistence(timeout: timeout), "\(identifier) did not appear", file: file, line: line)
        return found
    }

    func waitFor(_ identifier: String, toSay text: String, timeout: TimeInterval = 12, file: StaticString = #filePath, line: UInt = #line) {
        let said = NSPredicate { [unowned self] _, _ in
            self.app.descendants(matching: .any).matching(identifier: identifier).allElementsBoundByIndex.contains { $0.exists && $0.label.contains(text) }
        }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: said, object: nil)], timeout: timeout)
        XCTAssertEqual(result, .completed, "\(identifier) never said «\(text)»: «\(element(identifier).exists ? element(identifier).label : "absent")»", file: file, line: line)
    }

    func waitGone(_ identifier: String, timeout: TimeInterval = 12, file: StaticString = #filePath, line: UInt = #line) {
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element(identifier))], timeout: timeout)
        XCTAssertEqual(result, .completed, "\(identifier) is still there", file: file, line: line)
    }

    /// The tab's button, wherever the system draws the bar (the foot on an iPhone,
    /// the top of an iPad's window).
    func tab(_ title: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let inBar = app.tabBars.buttons[title]
        if inBar.waitForExistence(timeout: 5) { return inBar }
        let anywhere = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(anywhere.waitForExistence(timeout: 5), "no \(title) tab", file: file, line: line)
        return anywhere
    }

    func rowId(_ item: String) -> String { "inbox.row.demo-build/" + item }

    /// A row of the list, scrolled to.
    @discardableResult
    func row(_ item: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element(rowId(item))
        let list = element("inbox.list")
        for turn in 0..<8 where !(found.exists && found.isHittable) { if turn < 4 { list.swipeUp(velocity: .slow) } else { list.swipeDown() } }
        XCTAssertTrue(found.waitForExistence(timeout: 5), "\(item) is not in the list", file: file, line: line)
        return found
    }

    func show(_ view: String) { waitFor("inbox.tab.\(view)").tap() }

    func open(_ item: String, file: StaticString = #filePath, line: UInt = #line) {
        row(item, file: file, line: line).tap()
        waitFor("inbox.item.title", file: file, line: line)
    }

    /// A link given to the running app, as a notification gives it. `app.open` launches
    /// the app again (its state reset, measured 29 November): the system opens it instead,
    /// and its question, when it asks one, is answered.
    func follow(_ link: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let url = URL(string: link) else { return XCTFail("not a link: \(link)", file: file, line: line) }
        XCUIDevice.shared.system.open(url)
        let open = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
        if open.waitForExistence(timeout: 3) { open.tap() }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "the app is in front again", file: file, line: line)
    }

    /// On an iPhone, back to the list.
    func back() {
        guard !isPad else { return }
        waitFor("inbox.item.back").tap()
        waitFor("inbox.lead")
    }

    /// A button of the page, scrolled to.
    @discardableResult
    func button(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element("inbox.action.\(id)")
        reach(found, id, file: file, line: line)
        return found
    }

    func reach(_ found: XCUIElement, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let page = element("inbox.item.scroll")
        _ = found.waitForExistence(timeout: 4)
        // Over the field, which stays at the foot: what is under it cannot be pressed.
        let foot = element("inbox.field")
        func there() -> Bool { found.exists && found.isHittable && (!foot.exists || found.frame.midY < foot.frame.minY - 24) }
        for turn in 0..<8 where !there() { if turn < 5 { page.swipeUp(velocity: .slow) } else { page.swipeDown() } }
        XCTAssertTrue(found.exists, "\(name) is not on the page", file: file, line: line)
    }

    /// «Send now», which the demo waits for (`still`): no second counts, however loaded the Mac.
    func sendNow() {
        let found = waitFor("inbox.action.sendNow")
        if !found.isHittable { reach(found, "sendNow") }
        found.tap()
    }

    /// Words in the field, not sent.
    func write(_ words: String) {
        let field = waitFor("inbox.field")
        field.tap()
        field.typeText(words)
    }

    func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = (isPad ? "ipad-" : "iphone-") + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
