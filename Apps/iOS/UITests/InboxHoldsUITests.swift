import XCTest

/// lampd's own cards on the phone (A-A17, A-A22): a failed run leads the blocked work it holds,
/// counted once; a card of what holds work is drawn in its work's box. iPhone and iPad.
final class InboxHoldsUITests: InboxCase {

    func testTheBlockedWorkComesWithItsRunAndTheTokenSaysWhatItHolds() {
        launch("lane8")
        XCTAssertFalse(element(rowId("rel")).exists, "what comes with the run is not a row of its own")
        XCTAssertFalse(element(rowId("vcard")).exists, "the card is on its work's row")
        open("run")
        waitFor("item.comes")
        XCTAssertTrue(element("item.comes.line.0").exists && element("item.comes.line.1").exists, "both blocked cards under the run")
        shot("comes-with-it")
        back()
        // The way back ends before a row is looked for: in the middle of it a row has no point to tap.
        Thread.sleep(forTimeInterval: 1)
        open("vtok")
        waitFor("item.holding")
        waitFor("item.holding.head", toSay: "Holds 3 tasks")
        XCTAssertTrue(element("item.holding.wait.2").exists, "the three that wait")
        // In sight for the picture: it is under the steps on a phone.
        for _ in 0..<4 where !element("item.holding.head").isHittable { element("item.scroll").swipeUp(velocity: .slow) }
        shot("holds")
    }
}
