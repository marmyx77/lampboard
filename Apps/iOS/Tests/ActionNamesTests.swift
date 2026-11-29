import LampBoardCore
import XCTest
@testable import LampBoardMobile

/// The phone calls an action what the Mac calls it (D193): the words written here
/// apart from `ActionName`, which the Mac's `ActionNamesSuite` holds the same way.
final class ActionNamesTests: XCTestCase {

    func testTheMenusWords() {
        let table: [(RowMenuItem, String)] = [
            (.openWithoutMarkingRead, "Open without marking as read"), (.rename(folder: nil), "Rename…"), (.hide, "Hide"),
            (.dontAlert(on: false), "Don't alert me"), (.dontBlink(on: false), "Don't blink"), (.focus(on: false), "Focus on this session"),
            (.markUnread, "Mark as unread"), (.moveUp, "Move up"), (.moveDown, "Move down"), (.moveHere, "Move to LampBoard…"),
            (.startHere, "New session here…"), (.endSession, "End session…"), (.dismiss, "Remove this row"),
            (.message, "Send a message…"), (.mention, "Mention in…"), (.files, "Files"),
        ]
        for (item, words) in table { XCTAssertEqual(item.title, words) }
        XCTAssertEqual(RowMenuItem.open.title, "Open", "the app is the Hub: the one name that is the phone's own")
    }

    func testTheScreensWords() {
        XCTAssertEqual(ActionName.legend.title, "What the lights mean")
        XCTAssertEqual(ActionName.onlyWaiting.label, "Show only what's waiting")
        XCTAssertEqual(ActionName.showHidden(2), "Show 2 hidden projects")
        XCTAssertEqual(ActionName.attachProject.label, "Attach a project…")
        XCTAssertEqual(ActionName.newSessionHere.label, "New session here…")
        XCTAssertEqual(ActionName.resumePast.label, "Resume a past conversation…")
        XCTAssertEqual(ActionName.removeFromProjects.label, "Remove from Projects…")
        XCTAssertEqual(ActionName.keepInProjects.label, "Keep in Projects")
        XCTAssertEqual(ActionName.endSession.title, "End session")
        XCTAssertEqual(ActionName.newSession.title, "New session")
        XCTAssertEqual(ActionName.readLastAnswer.label, "Read the last answer")
        XCTAssertEqual(NewWindow.title, "Open in a new window")
        XCTAssertEqual(RemoveProjectQuestion.title("shop"), "Remove “shop” from Projects?")
        XCTAssertEqual(ForgetMachineWords.title("node"), "Forget node?")
    }
}
