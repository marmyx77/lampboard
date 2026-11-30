import XCTest

/// A project's pages on the demo's invented team (mock 8), iPhone and iPad: each way
/// in, each thing done and read back.
final class PocketUITests: InboxCase {

    private func start(_ how: String = "on", at url: String? = nil) {
        launch(arguments: ["-demo-project", how] + (url.map { ["-open-url", $0] } ?? []), tab: false)
    }

    private func press(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let found = element("pocket.button.\(title)")
        scrollTo(found, title, file: file, line: line)
        found.tap()
    }

    private func scrollTo(_ found: XCUIElement, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        _ = found.waitForExistence(timeout: 5)
        for _ in 0..<8 where !(found.exists && found.isHittable) { element("pocket.scroll").swipeUp(velocity: .slow) }
        XCTAssertTrue(found.exists && found.isHittable, "\(name) is not on the page", file: file, line: line)
    }

    func testTheRowsAreAsTheyWereWithoutAPageToOpen() {
        launch(tab: false)
        XCTAssertTrue(waitFor("row.demo-api").exists)
        XCTAssertFalse(element("pocket.head.shop").exists)
        XCTAssertFalse(element("bar.usage").exists)
    }

    func testTheNameOverTheRowOpensThePageAndTheRowOpensTheSession() {
        start()
        XCTAssertTrue(waitFor("row.demo-api").exists)
        waitFor("pocket.head.shop").tap()
        XCTAssertEqual(waitFor("pocket.title").label, "shop")
        XCTAssertEqual(element("pocket.goal.state").label, "Going")
        if !isPad {
            XCTAssertTrue(tab("Inbox").exists, "the tabs stay under the page")
            waitFor("pocket.back").tap()
            XCTAssertTrue(waitFor("pocket.head.shop").exists)
        }
    }

    /// iPad: the team's roles in the column under the project's name, the project's own rows
    /// still under them. iPhone: the column has the name alone, its roles are on the page.
    func testTheColumnListsTheTeamOnlyOnAnIPad() {
        start()
        XCTAssertTrue(waitFor("row.demo-api").exists, "the project's own row is still there")
        XCTAssertTrue(waitFor("pocket.head.shop").exists)
        guard isPad else {
            XCTAssertFalse(element("pocket.column.qa").exists, "no role in an iPhone's column")
            return
        }
        waitFor("pocket.column.qa").tap()
        XCTAssertEqual(waitFor("pocket.title").label, "qa")
        XCTAssertTrue(element("pocket.hold.manual").exists)
    }

    func testARoleIsStoppedAndOnlyThenCalledStopped() {
        start(at: "lampboard://project/shop/coder")
        XCTAssertEqual(waitFor("pocket.run.title").label, "Checkout retry, tests")
        press("Stop")
        waitFor("pocket.run.title", toSay: "Stopped by you at", timeout: 8)
        press("Run it again")
        waitFor("pocket.run.title", toSay: "Asked by you", timeout: 8)
    }

    func testWhatDoesNotEndIsSaid() {
        start("noend", at: "lampboard://project/shop/coder")
        press("Stop")
        waitFor("pocket.run.title", toSay: "It did not end", timeout: 8)
        XCTAssertTrue(element("pocket.button.Stop again").exists)
    }

    func testPausingARoleAtWorkIsAskedFirst() {
        start(at: "lampboard://project/shop/coder")
        press("Pause")
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Cancel"].tap()
        XCTAssertEqual(element("pocket.run.title").label, "Checkout retry, tests")
        press("Pause")
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        // The alert's own button: its title is the word too.
        app.alerts.firstMatch.buttons.matching(NSPredicate(format: "label == 'Pause'")).firstMatch.tap()
        waitFor("pocket.hold.manual")
        waitFor("pocket.toast", toSay: "coder paused")
        waitFor("pocket.toast.button").tap()
        waitGone("pocket.hold.manual")
    }

    func testACapIsRaisedWithTheFace() {
        start(at: "lampboard://project/shop/qa")
        press("Raise and resume")
        let field = waitFor("pocket.cap.field")
        XCTAssertEqual(field.value as? String, "900")
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "500")
        XCTAssertEqual(waitFor("pocket.cap.error").label, "More than what is spent, 600k.")
        XCTAssertFalse(element("pocket.cap.save").isEnabled)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "900")
        let save = waitFor("pocket.cap.save")
        XCTAssertTrue(save.isHittable, "Save is where a finger reaches, over the keyboard")
        save.tap()
        waitFor("pocket.toast", toSay: "Raised. Still paused by you", timeout: 8)
        waitGone("pocket.hold.cap")
        XCTAssertTrue(element("pocket.hold.manual").exists, "what you stopped stays stopped")
    }

    func testARefusedFaceSendsNothing() {
        start("noface", at: "lampboard://project/shop/qa")
        press("Raise and resume")
        waitFor("pocket.cap.save").tap()
        waitFor("pocket.face", toSay: "Face ID did not recognise you", timeout: 8)
        waitFor("pocket.face.close").tap()
        XCTAssertTrue(element("pocket.hold.cap").exists)
    }

    func testAProposedRoleIsAddedOrNot() {
        start(at: "lampboard://project/shop/growth")
        waitFor("pocket.why")
        press("Ask for changes")
        XCTAssertEqual(waitFor("pocket.ask.send").label, "Send to director")
        XCTAssertFalse(element("pocket.ask.send").isEnabled)
        waitFor("pocket.sheet.close").tap()
        press("Add it")
        waitFor("pocket.toast", toSay: "Added exactly as you read it", timeout: 8)
    }

    func testTheGoalTakesANewNumberAndIsReached() {
        start(at: "lampboard://project/shop")
        press("New number")
        let field = waitFor("pocket.number.field")
        XCTAssertEqual(field.value as? String, "143", "it starts from the number that stands")
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "200")
        let save = waitFor("pocket.number.save")
        XCTAssertTrue(save.isHittable, "Save is where a finger reaches, over the keyboard")
        save.tap()
        waitFor("pocket.goal.state", toSay: "Reached")
        press("What works on it")
        XCTAssertEqual(waitFor("pocket.sheet.title").label, "What works on it")
    }

    func testAProjectWithNothingAsksForAGoal() {
        start(at: "lampboard://project/invoices")
        waitFor("pocket.goal.none")
        // No team: its conversations, as the mock draws them since 8257ae63.
        waitFor("pocket.conversation.invoices")
        waitFor("pocket.goal.add").tap()
        let sentence = waitFor("pocket.goal.sentence")
        XCTAssertFalse(element("pocket.goal.save").isEnabled)
        sentence.tap()
        sentence.typeText("Answer within a day")
        waitFor("pocket.goal.save").tap()
        waitFor("pocket.goal.text", toSay: "Answer within a day")
    }

    func testTheLogInstructionsRunsAndChangesAreRead() {
        start(at: "lampboard://project/shop/coder")
        press("Log")
        waitFor("pocket.log.state", toSay: "Live.")
        waitFor("pocket.log.earlier").tap()
        waitGone("pocket.log.earlier")
        waitFor("pocket.sheet.close").tap()
        for (kind, title) in [("instructions", "Instructions"), ("runs", "Last runs"), ("changes", "Changes")] {
            let row = element("pocket.sheet.\(kind)")
            scrollTo(row, title)
            row.tap()
            XCTAssertEqual(waitFor("pocket.sheet.title").label, title)
            waitFor("pocket.sheet.close").tap()
            waitGone("pocket.sheet.title")
        }
    }

    func testTheQueueGivesOneBack() {
        start(at: "lampboard://project/shop/qa")
        press("Take out")
        waitFor("pocket.toast", toSay: "Out of line")
        XCTAssertFalse(element("pocket.button.Take out").exists)
        waitFor("pocket.toast.button").tap()
        XCTAssertTrue(element("pocket.button.Take out").waitForExistence(timeout: 5))
    }

    func testUsageByPeriodAndByWhom() {
        start(at: "lampboard://usage")
        // The fourth bar, whatever day it is: the demo's days end today.
        let bars = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'pocket.day.'"))
        XCTAssertTrue(bars.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(bars.count, 7)
        bars.element(boundBy: 3).tap()
        waitFor("pocket.days.head", toSay: "980k")
        element("pocket.by.Model").tap()
        XCTAssertTrue(waitFor("pocket.spent.opus").exists)
        let gaps = element("pocket.gaps")
        scrollTo(gaps, "gaps")
        gaps.tap()
        XCTAssertEqual(waitFor("pocket.sheet.title").label, "Without a count")
    }

    func testARoutineIsPausedAndRunNow() {
        start(at: "lampboard://project/shop")
        let row = element("pocket.routine.weekly")
        scrollTo(row, "weekly")
        row.tap()
        waitFor("pocket.routine.text", toSay: "Next: Fri 4 Dec")
        waitFor("pocket.button.Pause").tap()
        waitFor("pocket.routine.text", toSay: "Paused")
        waitFor("pocket.button.Run now").tap()
        waitFor("pocket.toast", toSay: "Started")
    }

    func testWithTheMachineAwayNothingIsOffered() {
        start("offline", at: "lampboard://project/shop/coder")
        waitFor("pocket.banner")
        XCTAssertFalse(waitFor("pocket.button.Pause").isEnabled)
        XCTAssertFalse(element("pocket.button.Stop").isEnabled)
        XCTAssertTrue(element("pocket.button.Log").isEnabled)
    }

    func testWhatCouldNotBeReadIsSaid() {
        start("error", at: "lampboard://project/shop")
        waitFor("pocket.team.again")
        start("error", at: "lampboard://usage")
        waitFor("pocket.usage.again")
    }
}
