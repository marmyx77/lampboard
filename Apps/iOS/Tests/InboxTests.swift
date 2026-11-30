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

    /// Why a machine said no, in `lampd`'s own words; and what is known of each failure.
    func testARefusedAnswerSaysWhy() async {
        func failure(_ answer: @escaping (String) throws -> NodeCommandResult) async -> ItemFailure? {
            do {
                try await MachineActions(machineName: "build", link: FakeActionLink(answer: answer)).item(RegistroAction(item: "q1", verb: .done))
                return nil
            } catch { return error as? ItemFailure }
        }
        let refused = await failure { _ in ok("docs-1\nlampd: the question changed after you read it: your words are kept here, not sent\n", 1) }
        XCTAssertEqual(refused, ItemFailure(.refused, "the question changed after you read it: your words are kept here, not sent"))
        // To a phone `lampd` prints the reason too, for the apps that read only that (D206): said once.
        let twice = await failure { _ in ok("already answered \"Blue\" from Mac: that answer stands\nlampd: already answered \"Blue\" from Mac: that answer stands\n", 1) }
        XCTAssertEqual(twice, ItemFailure(.refused, "already answered \"Blue\" from Mac: that answer stands"))
        let cut = await failure { _ in throw NodeLinkError.closed }
        XCTAssertEqual(cut?.kind, .unknown, "the link went while it left: it may have arrived")
        let late = await failure { _ in throw NodeLinkError.timedOut("running a command", seconds: 30) }
        XCTAssertEqual(late?.kind, .unknown)
        let cancelled = await failure { _ in throw ActionKeyStore.KeyError.cancelled }
        XCTAssertEqual(cancelled?.kind, .notSent, "Face ID refused: it never left")
        let gone = await failure { _ in ok("", 127) }
        XCTAssertEqual(gone, ItemFailure(.refused, "the machine did not take it"))
    }

    /// The way there is looked at with a command that may be asked again, and a
    /// machine out of reach is known before anything is sent.
    func testTheWayThereIsLookedAtFirst() async {
        let link = FakeActionLink { _ in ok("") }
        try? await MachineActions(machineName: "build", link: link).prepare()
        XCTAssertEqual(link.repeatable, ["true"])
        do {
            try await MachineActions(machineName: "build", link: FakeActionLink { _ in throw NodeLinkError.timedOut("connecting", seconds: 4) }).prepare()
            XCTFail("a machine out of reach read as there")
        } catch { XCTAssertEqual((error as? ItemFailure)?.kind, .notSent) }
    }

    /// A picture: a folder of its own by SFTP, then `lampd`, which names it.
    func testAPictureGoesUpToItsItem() async throws {
        let id = String(repeating: "a", count: 32) + ".png"
        let link = FakeActionLink { command in ok(command.contains("mktemp") ? "/tmp/lampboard-picture.Ab12Cd34\n" : id + "\n") }
        let kept = try await MachineActions(machineName: "build", link: link).picture([1, 2, 3], named: "a.png", item: "q1")
        XCTAssertEqual(kept, id)
        XCTAssertEqual(link.uploads.map(\.0), ["/tmp/lampboard-picture.Ab12Cd34/picture"])
        XCTAssertTrue(link.commands.last?.contains("item attach") == true, "\(link.commands)")
        XCTAssertEqual(link.repeatable.count, 0)
        let full = FakeActionLink { command in
            command.contains("mktemp") ? ok("/tmp/lampboard-picture.Ab12Cd34\n") : ok("lampd: this machine's disk is nearly full: under 5 GB would be left\n", 1)
        }
        do {
            _ = try await MachineActions(machineName: "build", link: full).picture([1], named: "a.png", item: "q1")
            XCTFail("a refusal read as kept")
        } catch { XCTAssertEqual(error as? ItemFailure, ItemFailure(.refused, "this machine's disk is nearly full: under 5 GB would be left")) }
        do {
            _ = try await MachineActions(machineName: "build", link: link).picture([UInt8](repeating: 0, count: ItemFile.maxBytes + 1), named: "a.png", item: "q1")
            XCTFail("too big, and sent")
        } catch { XCTAssertEqual((error as? ItemFailure)?.message, "a picture is at most 4 MB") }
    }
}
