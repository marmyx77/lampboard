import XCTest

/// A project's pages against a real `lampd` (mock 8, D311): the fake node of
/// Scripts/lampd-node.sh, whose api project has a team (a lead, a helper under it)
/// and a goal (`fixture.py team`). Read by the read key over v1, done by the action key.
final class PocketNodeUITests: LampDNodeCase {

    private func ready() {
        launch(environment: ["LAMPBOARD_TEST_FACE_ID_SECONDS": "0.3"])
        addMachine("Live node", port: node["LIVE_PORT"]!)
        waitFor("machineDetail.status", toSay: "Connected · live", timeout: 60)
        backToLights()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "the node's sessions as rows")
    }

    private func press(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let found = element("pocket.button.\(title)")
        _ = found.waitForExistence(timeout: 10)
        for _ in 0..<8 where !(found.exists && found.isHittable) { element("pocket.scroll").swipeUp(velocity: .slow) }
        XCTAssertTrue(found.exists && found.isHittable, "\(title) is not on the page", file: file, line: line)
        found.tap()
    }

    func testTheProjectsPageIsTheMachines() {
        ready()
        // The name over the api project's row: drawn because the machine says it has a team.
        waitFor("pocket.head.api", timeout: 45).tap()
        XCTAssertEqual(waitFor("pocket.title").label, "api")
        waitFor("pocket.goal.text", toSay: "Answer every request within a day", timeout: 20)
        XCTAssertTrue(waitFor("pocket.role.lead", timeout: 20).exists)
        XCTAssertTrue(element("pocket.role.helper").exists)
    }

    func testARoleIsPausedOnTheMachineAndResumed() {
        ready()
        waitFor("pocket.head.api", timeout: 45).tap()
        waitFor("pocket.role.helper", timeout: 20).tap()
        XCTAssertEqual(waitFor("pocket.title").label, "helper")
        press("Pause")
        // Back from the machine: the hold is its, read again over v1.
        XCTAssertTrue(waitFor("pocket.hold.manual", timeout: 30).exists)
        press("Resume")
        let gone = NSPredicate(format: "exists == false")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: gone, object: element("pocket.hold.manual"))], timeout: 30), .completed)
    }

    func testWhatHasNoRoadIsOffAndSaysWhy() {
        ready()
        waitFor("pocket.head.api", timeout: 45).tap()
        let pauseAll = waitFor("pocket.pauseAll", timeout: 20)
        XCTAssertFalse(pauseAll.isEnabled, "Pause all has no road to a machine yet")
    }

    func testTheGoalTakesANewNumberOnTheMachine() {
        ready()
        waitFor("pocket.head.api", timeout: 45).tap()
        press("New number")
        let field = waitFor("pocket.number.field")
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "13")
        waitFor("pocket.number.save").tap()
        waitFor("pocket.toast", toSay: "Saved", timeout: 30)
        // Read again from the machine.
        press("New number")
        XCTAssertEqual(waitFor("pocket.number.field").value as? String, "13")
    }
}
