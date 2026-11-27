import XCTest
import LampBoardCore
import LampBoardNodeLink
@testable import LampBoardMobile

/// The Inbox on the phone (D191): an answer is asked once, through the action
/// key, as `lampd item`; what the screen says of a row.
private func ok(_ output: String, _ code: Int = 0) -> NodeCommandResult { NodeCommandResult(output: output, exitCode: code) }

@MainActor
final class InboxTests: XCTestCase {

    func testAnAnswerGoesOnceAsLampdItem() async throws {
        let link = FakeActionLink { _ in ok("") }
        let actions = MachineActions(machineName: "build", link: link)
        try await actions.item(RegistroAction(item: "q1", verb: .answer, option: "keep"))
        XCTAssertEqual(link.commands.count, 1)
        XCTAssertEqual(link.repeatable.count, 0, "an answer is asked once: it must arrive once")
        XCTAssertTrue(link.commands[0].contains("item answer --item"), link.commands[0])
        XCTAssertFalse(MachineActions.onlyReads(.item(RegistroAction(item: "q1", verb: .seen))))
    }

    func testARefusedAnswerSaysWhy() async {
        let link = FakeActionLink { _ in NodeCommandResult(output: "no such item", exitCode: 1) }
        do {
            try await MachineActions(machineName: "build", link: link).item(RegistroAction(item: "q1", verb: .done))
            XCTFail("a refusal read as done")
        } catch {
            XCTAssertTrue("\(error)".contains("no such item"), "\(error)")
        }
    }

    func testWhatARowSays() {
        let json = #"{"id":"build/q1","section":"needsYou","mark":"amber","title":"Pause?","project":"mk","account":"a","count":1,"deadline":"2027-01-15T08:00:00Z","time":"2027-01-15T08:00:00Z","maybeAnswered":false,"directorUnseen":false}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let row = try! decoder.decode(RegistroInboxJSON.RowPayload.self, from: Data(json.utf8))
        XCTAssertTrue(InboxText.time(row).hasPrefix("by "))
        XCTAssertEqual(InboxText.sectionTitle("needsYou"), "Needs you")
        let tomorrow = InboxText.tomorrowMorning(now: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(Calendar.current.component(.hour, from: tomorrow), 9)
    }
}
