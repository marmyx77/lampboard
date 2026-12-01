import XCTest

/// A project's pages against a real `lampd` (mock 8, D311): the fake node of
/// Scripts/lampd-node.sh, whose api project has a team (a lead, a helper under it)
/// and a goal (`fixture.py team`). Read by the read key over v1, done by the action key.
///
/// With LAMPBOARD_LAMPD_NODE_POCKET=1 the node also runs directors (`fixture.py pocket`):
/// per device, run-<device> has a run going and work waiting behind it, cap- and
/// keep-<device> spent 46k against a weekly cap of 20k and are held. The cases that
/// need them are skipped on a node without them: a skip is not a pass.
final class PocketNodeUITests: LampDNodeCase {

    private var device: String { isPad ? "ipad" : "iphone" }

    /// A link given to the running app, as a notification gives it (InboxCase.follow).
    private func follow(_ link: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let url = URL(string: link) else { return XCTFail("not a link: \(link)", file: file, line: line) }
        XCUIDevice.shared.system.open(url)
        let open = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
        if open.waitForExistence(timeout: 3) { open.tap() }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "the app is in front again", file: file, line: line)
    }

    /// A role's page of one of the projects `fixture.py pocket` makes, or a skip.
    private func role(_ project: String, _ slug: String = "lead", file: StaticString = #filePath, line: UInt = #line) throws {
        ready()
        waitFor("pocket.head.api", timeout: 45, file: file, line: line)
        follow("lampboard://project/\(project)/\(slug)", file: file, line: line)
        guard element("pocket.title").waitForExistence(timeout: 20), element("pocket.title").label == slug else {
            throw XCTSkip("no \(project) on this node: it was not brought up with LAMPBOARD_LAMPD_NODE_POCKET=1")
        }
    }

    private func waitGone(_ identifier: String, timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line) {
        let gone = NSPredicate(format: "exists == false")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: gone, object: element(identifier))], timeout: timeout), .completed,
                       "\(identifier) is still there", file: file, line: line)
    }

    private func retype(_ field: XCUIElement, _ text: String) {
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + text)
    }

    /// The runs of the role's «Last runs» that ended with this tag.
    private func runs(tagged tag: String) -> Int {
        let row = element("pocket.sheet.runs")
        for _ in 0..<8 where !(row.exists && row.isHittable) { element("pocket.scroll").swipeUp(velocity: .slow) }
        row.tap()
        let list = element("pocket.entries")
        _ = list.waitForExistence(timeout: 20)
        let count = list.staticTexts.matching(NSPredicate(format: "label == %@", tag)).count
        waitFor("pocket.sheet.close").tap()
        waitGone("pocket.sheet.title", timeout: 10)
        return count
    }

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

    // MARK: - Runs that really go (fixture.py pocket)

    /// T-B17, T-K07, T-K08, T-K09, T-K11, T-K14: the Usage page is the machine's count: its
    /// days, by role, by model and by task, a period that changes what is asked, its
    /// account's limits.
    func testUsageIsWhatTheMachineCounted() throws {
        try role("cap-\(device)")
        waitFor("pocket.back").tap()
        if !isPad { waitFor("pocket.back").tap() }
        let usage = waitFor("bar.usage", timeout: 20)
        usage.tap()
        XCTAssertEqual(waitFor("pocket.title").label, "Usage")
        let bars = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'pocket.day.'"))
        XCTAssertTrue(bars.firstMatch.waitForExistence(timeout: 30), "the days, from the machine")
        // The machine sends its last 14 days whatever the period (SpendDesk.daysShown).
        XCTAssertGreaterThanOrEqual(bars.count, 7)
        bars.element(boundBy: bars.count - 1).tap()
        // «30 Nov: 1.1 M»: the day and what it took, in thousands or millions.
        let head = waitFor("pocket.days.head", timeout: 10).label
        XCTAssertNotNil(head.range(of: #": [0-9.]+ ?[kM]$"#, options: .regularExpression), "the day's total: «\(head)»")
        element("pocket.by.Role").tap()
        // Each run of the fixture's director takes 46k: one at up, one more if the raise case
        // let it run again (it ran before this one) — the machine's own count, «…, 92k».
        let mine = waitFor("pocket.spent.cap-\(device)/lead", timeout: 20)
        let thousands = mine.label.range(of: #"[0-9]+(?=k)"#, options: .regularExpression).flatMap { Int(mine.label[$0]) } ?? 0
        XCTAssertTrue(thousands >= 46 && thousands % 46 == 0, "whole runs of 46k, counted on the machine: «\(mine.label)»")
        element("pocket.by.Model").tap()
        XCTAssertTrue(waitFor("pocket.spent.claude-opus-4-5", timeout: 20).exists)
        // T-K09: by task, as the machine counts its tasks (its directors' runs name none).
        element("pocket.by.Task").tap()
        XCTAssertTrue(waitFor("pocket.spent.No task", timeout: 20).exists, "the machine's tasks, asked by item")
        element("pocket.period.Month").tap()
        XCTAssertTrue(waitFor("pocket.spent.claude-opus-4-5", timeout: 30).exists, "a month asked of the machine, and answered")
        // T-K11: the machine's account, whose limits nobody read: not 0%.
        let account = element("pocket.account.away")
        for _ in 0..<8 where !(account.exists && account.isHittable) { element("pocket.scroll").swipeUp(velocity: .slow) }
        XCTAssertTrue(account.exists && account.label.contains("That is not 0%"), account.exists ? account.label : "no account")
    }

    /// T-B01, T-B09, T-L02: a cap the machine says is reached, a raise under what was spent
    /// refused, one over it sent with the face, and the machine lets the role go.
    func testACapReachedOnTheMachineIsRaisedThere() throws {
        try role("cap-\(device)")
        XCTAssertTrue(waitFor("pocket.hold.cap", timeout: 30).exists, "held by its cap, as the machine says")
        press("Raise and resume")
        let field = waitFor("pocket.cap.field")
        retype(field, "30")
        XCTAssertEqual(waitFor("pocket.cap.error").label, "More than what is spent, 46k.")
        XCTAssertFalse(element("pocket.cap.save").isEnabled)
        retype(field, "60")
        waitFor("pocket.cap.save").tap()
        waitFor("pocket.toast", toSay: "Raised, lead runs again", timeout: 30)
        waitGone("pocket.hold.cap", timeout: 45)
    }

    /// T-B10: the other answer to a cap: kept paused, and not asked again.
    func testACapReachedOnTheMachineIsKeptPaused() throws {
        try role("keep-\(device)")
        XCTAssertTrue(waitFor("pocket.hold.cap", timeout: 30).exists)
        press("Keep paused")
        waitFor("pocket.toast", toSay: "lead stays paused. Not asked again.", timeout: 30)
        // Read again from the machine: still held, and nothing left to answer.
        waitGone("pocket.button.Keep paused", timeout: 45)
        XCTAssertTrue(element("pocket.hold.cap").exists, "still held by its cap")
    }

    /// T-L16, T-L17, E-Q13: what waits is in line with why; Pause asks first while a run
    /// goes on, and stops it; Resume starts what waited behind it, once.
    func testPausingARunGoingOnIsAskedAndResumeStartsWhatWaited() throws {
        try role("run-\(device)")
        // A run going on has its Stop.
        XCTAssertTrue(waitFor("pocket.button.Stop", timeout: 45).exists, "the run going on, as the machine says")
        // E-Q13: what waits behind it is in line, with why.
        let waiting = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Work waiting in run-\(device)")).firstMatch
        XCTAssertTrue(waiting.waitForExistence(timeout: 20), "the work behind the run, in line")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'After the run in progress'")).firstMatch.exists, "and why it waits")
        let before = runs(tagged: "succeeded")
        press("Pause")
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "asked first: a run goes on")
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(element("pocket.button.Stop").exists, "Cancel leaves it going")
        press("Pause")
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10))
        app.alerts.firstMatch.buttons.matching(NSPredicate(format: "label == 'Pause'")).firstMatch.tap()
        XCTAssertTrue(waitFor("pocket.hold.manual", timeout: 45).exists)
        waitGone("pocket.button.Stop", timeout: 60)
        press("Resume")
        waitGone("pocket.hold.manual", timeout: 45)
        // A director is woken at most every two minutes: what waited goes within three.
        let deadline = Date().addingTimeInterval(200)
        var after = runs(tagged: "succeeded")
        while after < before + 1, Date() < deadline {
            sleep(15)
            after = runs(tagged: "succeeded")
        }
        XCTAssertEqual(after, before + 1, "what waited ran")
        sleep(20)
        XCTAssertEqual(runs(tagged: "succeeded"), before + 1, "once")
    }

    /// E-X1: Stop on the run: «Stopped by you» only once the machine says the process
    /// has ended.
    func testARunIsStoppedOnTheMachineAndOnlyThenCalledStopped() throws {
        try role("stop-\(device)")
        XCTAssertTrue(waitFor("pocket.button.Stop", timeout: 45).exists, "the run going on, as the machine says")
        XCTAssertTrue(waitFor("pocket.run.title").label.contains("Work going on in stop-\(device)"), element("pocket.run.title").label)
        press("Stop")
        waitFor("pocket.run.title", toSay: "Stopped by you at", timeout: 60)
        XCTAssertFalse(element("pocket.button.Stop").exists, "nothing left to stop")
    }

    /// E-M2: a run that has written nothing for five minutes is said quiet, with what to do;
    /// Wait 30 min is the machine's, and the page says no more of it.
    func testAQuietRunIsLeftAloneForHalfAnHour() throws {
        try role("quiet-\(device)")
        XCTAssertTrue(waitFor("pocket.button.Stop", timeout: 45).exists, "the run going on")
        // Quiet from five minutes after its last words: read again until the machine says so.
        let quiet = NSPredicate(format: "label BEGINSWITH 'Nothing written for'")
        let deadline = Date().addingTimeInterval(420)
        while !(element("pocket.run.text").exists && quiet.evaluate(with: element("pocket.run.text"))), Date() < deadline {
            sleep(20)
            follow("lampboard://project/quiet-\(device)/lead")
        }
        XCTAssertTrue(element("pocket.run.text").exists && quiet.evaluate(with: element("pocket.run.text")),
                      "said quiet: «\(element("pocket.run.text").exists ? element("pocket.run.text").label : "nothing")»")
        press("Wait 30 min")
        waitGone("pocket.button.Wait 30 min", timeout: 45)
        XCTAssertFalse(element("pocket.run.text").exists && quiet.evaluate(with: element("pocket.run.text")), "left alone for half an hour")
        XCTAssertTrue(element("pocket.button.Stop").exists, "and still going")
    }

    /// E-E19, E-Q18: the log of a run going on is the machine's, live, with its last words.
    func testTheLogOfARunGoingOnIsTheMachines() throws {
        try role("quiet-\(device)")
        XCTAssertTrue(waitFor("pocket.button.Stop", timeout: 45).exists, "the run going on")
        press("Log")
        waitFor("pocket.log.state", toSay: "Live.", timeout: 30)
        XCTAssertFalse(element("pocket.log.failed").exists, "read from the machine")
        let words = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Example work on the task'")).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 10), "the run's own words, in its log")
    }

    /// T-I01, T-L23, T-I02: a role's instructions, last runs and changes are read from its machine.
    func testInstructionsRunsAndChangesAreTheMachines() throws {
        try role("cap-\(device)")
        let open: (String) -> Void = { kind in
            let row = self.element("pocket.sheet.\(kind)")
            for _ in 0..<8 where !(row.exists && row.isHittable) { self.element("pocket.scroll").swipeUp(velocity: .slow) }
            row.tap()
        }
        open("instructions")
        waitFor("pocket.file.text", toSay: "You lead the example API's work.", timeout: 30)
        waitFor("pocket.sheet.close").tap()
        waitGone("pocket.sheet.title", timeout: 10)
        open("runs")
        let list = waitFor("pocket.entries", timeout: 30)
        XCTAssertTrue(list.staticTexts.matching(NSPredicate(format: "label == 'succeeded'")).firstMatch.exists, "its first run, ended well")
        waitFor("pocket.sheet.close").tap()
        waitGone("pocket.sheet.title", timeout: 10)
        open("changes")
        XCTAssertTrue(waitFor("pocket.entries", timeout: 30).exists, "the team's files as they were written, as changes")
        XCTAssertFalse(element("pocket.entries.none").exists)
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
