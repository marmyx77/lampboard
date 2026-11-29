import XCTest
import LampBoardCore
import LampBoardNodeLink
@testable import LampBoardMobile

/// An item's page on the phone (28/11/2026: «if there is no call to action to
/// resolve, only one to postpone»): its buttons do what they say, a refusal is
/// said, and nothing the list had is lost.
@MainActor
final class InboxItemTests: XCTestCase {

    private func demo() async throws -> LightsStore {
        let store = LightsStore(defaults: UserDefaults(suiteName: "item.\(UUID())")!,
                                launch: LaunchOptions(frozenAt: 30, forceDemo: true))
        store.start()
        await store.loadInbox()
        return store
    }

    private func row(_ store: LightsStore, _ name: String) throws -> RegistroInboxJSON.RowPayload {
        try XCTUnwrap(store.inboxBoard.payload?.rows.first { $0.id.hasSuffix("/" + name) })
    }

    func testABrokenRowOffersWhatMovesItForwardInTheListAndOnItsPage() async throws {
        let store = try await demo()
        let backup = try row(store, "backup")
        XCTAssertEqual(InboxButton.buttons(for: backup).map(\.title), ["I did it", "Tomorrow 9:00"])
        let page = ItemPage(backup, now: Date(), device: .phone)
        XCTAssertEqual(page.actions.map(\.title), ["I did it", "Give to…", "Snooze…"])
        XCTAssertFalse(page.nothingToDo)
        let key = try row(store, "key")
        XCTAssertEqual(InboxButton.buttons(for: key).map(\.title), ["I did it", "Tomorrow 9:00", "Open the dashboard"])
        XCTAssertEqual(ItemPage(key, now: Date(), device: .phone).actions.map(\.title),
                       ["I did it", "Open the dashboard", "Reply…", "Give to…", "Snooze…"])
    }

    func testIDidItOnABrokenItemStaysAndSaysNotYet() async throws {
        let store = try await demo()
        let backup = try row(store, "backup")
        let went = await store.act(.did, on: backup, beat: 0)
        XCTAssertTrue(went)
        let after = try row(store, "backup")
        XCTAssertEqual(after.section, "broken", "only its check takes it away")
        let page = ItemPage(after, now: Date(), device: .phone)
        XCTAssertEqual(page.status, "Not yet: the check still fails.")
        XCTAssertEqual(page.actions.first?.title, "I did it, check again")
        XCTAssertNil(store.inboxBoard.state(after.id))
    }

    func testAReplyAndASnoozeLeaveTheListAndAnEmptyReplyIsRefusedInWords() async throws {
        let store = try await demo()
        let merge = try row(store, "merge")
        let empty = await store.act(.answer, on: merge, text: "", beat: 0)
        XCTAssertFalse(empty)
        XCTAssertEqual(store.inboxBoard.state(merge.id), .failed("Not sent: an answer carries an option or words."))
        let replied = await store.act(.answer, on: merge, text: "After Friday", beat: 0)
        XCTAssertTrue(replied)
        XCTAssertEqual(try row(store, "merge").section, "history")
        let renew = try row(store, "renew")
        let parked = await store.act(.snooze, on: renew, until: Date().addingTimeInterval(3600), beat: 0)
        XCTAssertTrue(parked)
        XCTAssertNil(store.inboxBoard.payload?.rows.first { $0.id == renew.id })
    }

    func testAMachineThatRefusesSaysWhyUnderTheButtons() async throws {
        let link = FakeActionLink { _ in NodeCommandResult(output: "lampd: no conversation of builder is known on this machine", exitCode: 1) }
        do {
            try await MachineActions(machineName: "build", link: link).item(RegistroAction(item: "q1", verb: .give, to: "shop/builder"))
            XCTFail("a refusal read as done")
        } catch {
            XCTAssertTrue("\(error)".contains("no conversation of builder"), "\(error)")
        }
        XCTAssertTrue(link.commands[0].contains("item give --item"), link.commands[0])
        try await MachineActions(machineName: "build", link: FakeActionLink { _ in NodeCommandResult(output: "", exitCode: 0) })
            .item(RegistroAction(item: "q1", verb: .did))
    }

    /// The default is said in words, never by colour alone (P3).
    func testTheDefaultIsSaidInWords() async throws {
        let store = try await demo()
        let merge = try row(store, "merge")
        XCTAssertEqual(InboxButton.buttons(for: merge).first?.title, "Merge (default)")
        XCTAssertEqual(ItemPage(merge, now: Date(), device: .phone).actions.first?.small, "default")
        let renew = try row(store, "renew")
        XCTAssertEqual(ItemPage(renew, now: Date(), device: .phone).actions.first { $0.onlyYou }?.small, "Face ID")
    }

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
