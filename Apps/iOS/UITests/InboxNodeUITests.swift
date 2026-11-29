import Network
import XCTest

/// The Inbox against a real `lampd` on a fake node, over ssh with this run's keys
/// (Scripts/lampd-node.sh): what the person says reaches a conversation's own box,
/// once; a kill, a machine out of reach and a second device lose nothing and send
/// nothing twice. Needs `lampd-node.sh control` beside it (LAMPBOARD_INBOX_CONTROL).
final class InboxNodeUITests: LampDNodeCase {

    private var control: (host: String, port: UInt16, token: String)!
    private var tag = ""

    override func setUpWithError() throws {
        try super.setUpWithError()
        let parts = (ProcessInfo.processInfo.environment["LAMPBOARD_INBOX_CONTROL"] ?? "").split(separator: ":").map(String.init)
        guard parts.count == 3, let port = UInt16(parts[1]) else { throw XCTSkip("no control of the node named for this run (LAMPBOARD_INBOX_CONTROL)") }
        control = (parts[0], port, parts[2])
        tag = "t" + String(UUID().uuidString.lowercased().filter(\.isLetter).prefix(6)) + (isPad ? "p" : "i")
        _ = ask("go")
    }

    override func tearDownWithError() throws { if control != nil { _ = ask("go") } }

    /// One line to the node's control, and its answer.
    @discardableResult
    private func ask(_ line: String) -> String {
        let connection = NWConnection(host: NWEndpoint.Host(control.host), port: NWEndpoint.Port(rawValue: control.port)!, using: .tcp)
        let done = expectation(description: line)
        var answer = Data()
        func read() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, complete, error in
                if let data { answer.append(data) }
                if complete || error != nil { done.fulfill() } else { read() }
            }
        }
        connection.start(queue: .main)
        connection.send(content: Data("\(control.token) \(line)\n".utf8), completion: .contentProcessed { _ in read() })
        wait(for: [done], timeout: 90)
        connection.cancel()
        return String(decoding: answer, as: UTF8.self)
    }

    /// What the conversation's box took that names this run's items.
    private func taken(_ words: String) -> Int { ask("box").components(separatedBy: "\n").filter { $0.contains(words) }.count }

    private func eventually(_ what: String, timeout: TimeInterval = 30, _ holds: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline { if holds() { return }; Thread.sleep(forTimeInterval: 0.7) }
        XCTFail(what)
    }

    /// The app on the live node, its Inbox in front.
    private func inbox(_ arguments: [String] = []) {
        launch(arguments: arguments)
        addMachine("live", port: node["LIVE_PORT"]!)
        backToLights()
        openTab()
    }

    private func openTab() {
        let tab = app.tabBars.buttons["Inbox"].waitForExistence(timeout: 5) ? app.tabBars.buttons["Inbox"]
            : app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Inbox'")).firstMatch
        tab.tap()
        waitFor("inbox.lead", timeout: 30)
    }

    private func again() {
        app.launchArguments = app.launchArguments.filter { $0 != "-reset-state" }
        app.launch()
        openTab()
    }

    private func open(_ item: String) {
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier ENDSWITH %@ AND identifier BEGINSWITH 'inbox.row.'", "/\(tag)-\(item)")).firstMatch
        for _ in 0..<10 where !(row.exists && row.isHittable) { if row.waitForExistence(timeout: 3), row.isHittable { break }; element("inbox.list").swipeUp(velocity: .slow) }
        XCTAssertTrue(row.exists, "\(tag)-\(item) is not in the list")
        row.tap()
        waitFor("inbox.item.title")
    }

    private func press(_ id: String) {
        let found = element("inbox.action.\(id)")
        _ = found.waitForExistence(timeout: 6)
        for _ in 0..<6 where !(found.exists && found.isHittable) { element("inbox.item.scroll").swipeUp(velocity: .slow) }
        XCTAssertTrue(found.exists, "\(id) is not on the page")
        found.tap()
    }

    private func say(_ words: String) {
        let field = waitFor("inbox.field")
        field.tap()
        field.typeText(words)
        waitFor("inbox.send").tap()
    }

    /// Words: held, sent, in the conversation's box once; its agent's reply is back,
    /// and what it settles is done on its word.
    func testWordsReachTheConversationOnceAndComeBack() {
        ask("file \(tag)")
        inbox()
        open("q")
        waitFor("inbox.goes", toSay: "Goes into", timeout: 10)
        say("And when exactly?")
        XCTAssertEqual(taken("And when exactly?"), 0, "nothing before its six seconds")
        waitFor("inbox.message.state", toSay: "from iPhone", timeout: 20)
        eventually("the box never took it") { self.taken("And when exactly?") == 1 }
        waitFor("inbox.message.state", toSay: "delivered", timeout: 30)
        shot("inbox-node-delivered")
        ask("say \(tag) On Monday at nine.")
        waitFor("inbox.message.agent", toSay: "On Monday at nine.", timeout: 30)
        press("option.ship")
        press("sendNow")
        eventually("the answer never arrived") { self.ask("show \(self.tag)-q").contains("\"closed\":\"answered\"") }
        ask("resolve \(tag)")
        waitFor("inbox.trip.title", toSay: "Done at", timeout: 30)
        waitFor("inbox.trip.aside", toSay: "says docs", timeout: 5)
        XCTAssertEqual(taken("And when exactly?"), 1, "once")
    }

    /// The app is killed in the six seconds: the node never heard, the words are kept.
    func testAKillInTheSixSecondsSendsNothing() {
        ask("file \(tag)")
        inbox()
        open("q")
        say("Killed before it left")
        waitFor("inbox.action.cancel")
        app.terminate()
        Thread.sleep(forTimeInterval: 8)
        XCTAssertEqual(taken("Killed before it left"), 0)
        XCTAssertFalse(ask("show \(tag)-q").contains("Killed before it left"))
        again()
        open("q")
        XCTAssertEqual(waitFor("inbox.field").value as? String, "Killed before it left")
        waitFor("inbox.send").tap()
        press("sendNow")
        eventually("sent after") { self.taken("Killed before it left") == 1 }
    }

    /// The person leaves the app in the six seconds: the words go, in the time iOS gives.
    func testTheBackgroundInTheSixSecondsSendsIt() {
        ask("file \(tag)")
        inbox()
        open("q")
        say("Said and put away")
        waitFor("inbox.action.cancel")
        XCUIDevice.shared.press(.home)
        eventually("it did not go while the app was away", timeout: 25) { self.taken("Said and put away") == 1 }
        app.activate()
        waitFor("inbox.message.state", toSay: "delivered", timeout: 30)
        XCTAssertEqual(taken("Said and put away"), 1)
    }

    /// The machine goes out of reach: the words are kept and said, and one press sends
    /// them, once, when it is back.
    func testAMachineOutOfReachKeepsTheWords() {
        ask("file \(tag)")
        inbox()
        open("q")
        waitFor("inbox.goes", toSay: "Goes into", timeout: 10)
        ask("pause")
        say("Written with no link")
        // Either the screen knew, or the press found out: kept, and said either way.
        waitFor("inbox.message.state", toSay: "kept here", timeout: 60)
        shot("inbox-node-offline")
        waitFor("inbox.goes", toSay: "does not answer", timeout: 60)
        ask("go")
        XCTAssertEqual(taken("Written with no link"), 0)
        let resend = element("inbox.action.resend")
        XCTAssertTrue(resend.waitForExistence(timeout: 60), "Send it now, once there is a link")
        resend.tap()
        press("sendNow")
        eventually("sent once the link was back", timeout: 40) { self.taken("Written with no link") == 1 }
        XCTAssertEqual(taken("Written with no link"), 1)
    }

    /// The Mac answers while this phone holds its own answer.
    func testTwoDevicesOnOneItem() {
        ask("file \(tag)")
        inbox()
        open("q")
        press("option.ship")
        waitFor("inbox.action.cancel")
        ask("answer \(tag) wait")
        waitFor("inbox.item.said", toSay: "from another device", timeout: 20)
        XCTAssertTrue(ask("show \(tag)-q").contains("Wait for Monday") || ask("show \(tag)-q").contains("\"answer\":\"wait\""), ask("show \(tag)-q"))
        shot("inbox-node-two-devices")
    }

    /// The question is asked again, otherwise, while its answer is held.
    func testAQuestionAskedAnewWhileHeld() {
        ask("file \(tag)")
        inbox()
        open("q")
        press("option.wait")
        waitFor("inbox.action.cancel")
        ask("anew \(tag)")
        waitFor("inbox.item.said", toSay: "The question changed after you read it", timeout: 20)
        XCTAssertTrue(element("inbox.action.option.never").waitForExistence(timeout: 5) || element("inbox.action.option.never@2").exists, "the new options")
        XCTAssertFalse(ask("show \(tag)-q").contains("\"closed\""))
    }

    /// A picture of the phone's reaches the machine beside its item, then comes back.
    func testANamedPictureReachesTheMachine() {
        ask("file \(tag)")
        inbox()
        open("p")
        let slot = element("inbox.slot.0")
        for _ in 0..<5 where !(slot.exists && slot.isHittable) { element("inbox.item.scroll").swipeUp(velocity: .slow) }
        slot.tap()
        waitFor("inbox.slot.0.test").tap()
        press("pictures")
        press("sendNow")
        eventually("the picture never arrived", timeout: 40) { self.ask("show \(self.tag)-p").contains("\"closed\":\"answered\"") }
        waitFor("inbox.picture", timeout: 20)
        shot("inbox-node-picture")
    }

    /// The conversation opened from an item: a line typed there is told to its machine,
    /// with the way back over it.
    func testALineTypedInTheConversationIsTold() {
        ask("file \(tag)")
        inbox()
        open("s")
        waitFor("inbox.item.conversation").tap()
        waitFor("terminal.view", timeout: 30)
        waitFor("inbox.back")
        // Keys one at a time, as a thumb presses them: several at once are not told.
        let view = element("terminal.view")
        _ = view.waitForExistence(timeout: 5)
        Thread.sleep(forTimeInterval: 2)
        for key in ["o", "k"] { app.typeText(key) }
        waitFor("key.enter").tap()
        eventually("the line was not told", timeout: 30) { self.ask("show \(self.tag)-s").contains("wrote in your conversation") }
        shot("inbox-node-conversation")
        waitFor("inbox.back").tap()
        XCTAssertEqual(waitFor("inbox.item.title").label, "Keep the retry policy?")
        waitFor("inbox.message.rule", toSay: "you wrote in the conversation", timeout: 20)
    }

    /// The steps' own check: not yet, in the machine's words.
    func testACheckSaysNotYet() {
        ask("file \(tag)")
        inbox()
        open("t")
        let tick = waitFor("inbox.tick.0")
        tick.tap()
        let ticked = NSPredicate(format: "value == 'done'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ticked, object: element("inbox.tick.0"))], timeout: 20), .completed)
        press("did")
        waitFor("inbox.trip.title", toSay: "Not yet", timeout: 30)
    }
}
