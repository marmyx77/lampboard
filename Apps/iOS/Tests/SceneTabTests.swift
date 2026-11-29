import XCTest
@testable import LampBoardMobile

/// A window's tabs and the terminal under them.
@MainActor
final class SceneTabTests: XCTestCase {

    /// iPad: a switch of tab is not leaving the terminal (P2); going on to
    /// another destination is, and so is a change of width.
    func testASwitchOfTabKeepsTheTerminalUntilTheWindowLeavesIt() {
        let router = SceneRouter()
        var given = 0
        XCTAssertFalse(router.keepsAttached(compact: false) { given += 1 }, "in front: it was left, give it back now")
        router.tab = .inbox
        XCTAssertTrue(router.keepsAttached(compact: false) { given += 1 }, "another tab: kept")
        XCTAssertEqual(given, 0)
        router.returned()
        router.left()
        XCTAssertEqual(given, 0, "back on it: nothing to give back")
        XCTAssertTrue(router.keepsAttached(compact: false) { given += 1 })
        router.left()
        router.left()
        XCTAssertEqual(given, 1, "left for another: given back once")
        XCTAssertFalse(router.keepsAttached(compact: true) { given += 1 }, "an iPhone's stack gives it back, as before")
        XCTAssertTrue(router.keepsAttached(compact: false) { given += 1 })
        router.carry(compact: true)
        XCTAssertEqual(given, 2)
    }
}
