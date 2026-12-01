import XCTest
import LampBoardCore
import LampBoardNodeLink
@testable import LampBoardMobile

/// An item's page on the phone (D203): every button it draws is a verb its machine
/// takes or something of this phone, in every state of the demo, whichever way the
/// machine behaves.
@MainActor
final class InboxItemTests: XCTestCase {

    private func demo(_ how: Set<String> = ["quiet"]) async throws -> LightsStore {
        var launch = LaunchOptions(frozenAt: 30, forceDemo: true)
        launch.demoInbox = how
        let store = LightsStore(defaults: UserDefaults(suiteName: "item.\(UUID())")!, launch: launch, inboxStore: .scratch())
        store.start()
        await store.loadInbox()
        return store
    }

    private func row(_ store: LightsStore, _ name: String) throws -> RegistroInboxJSON.RowPayload {
        try XCTUnwrap(store.inboxDesk.rows.first { $0.id.hasSuffix("/" + name) }, name)
    }

    private func buttons(_ item: InboxItem) -> [ItemButton] {
        let thread = item.thread.flatMap(\.buttons)
        let goes = [item.goes.button, item.conversation].compactMap { $0 }
        return item.boxes.flatMap(\.buttons) + item.options.map(\.button) + item.links + item.actions + item.more + item.related + thread + goes
    }

    func testTheThreeViewsHoldEveryItem() async throws {
        let desk = try await demo().inboxDesk
        func titles(_ view: ItemPlace.View, fold: Bool = false) -> [String] {
            var looking = InboxList.Looking()
            looking.view = view
            looking.foldOpen = fold
            return desk.list(looking).sections.map { "\($0.title): \($0.rows.count)" }
        }
        XCTAssertEqual(titles(.todo), ["Decide: 3", "Do: 8", "Nobody is on it: 4"])
        XCTAssertEqual(titles(.waiting), ["Did not arrive: 1", "Waiting for a check: 1", "No word back · 1: 1"])
        XCTAssertEqual(titles(.done), ["Today: 1", "Yesterday: 1", "Told, nothing to do: 1"])
        XCTAssertEqual(desk.list(.init()).lead, "3 to decide, 8 to do, about 37 min")
    }

    /// No dead button: whatever the machine is, each one drawn does something.
    func testEveryButtonDrawnDoesSomething() async throws {
        for how in [["quiet"], ["quiet", "older"], ["quiet", "offline"], ["quiet", "unpaired"]] as [Set<String>] {
            let store = try await demo(how), desk = store.inboxDesk
            XCTAssertGreaterThan(desk.rows.count, 10, "\(how)")
            for row in desk.rows {
                let item = desk.item(row), takes = Set(row.facts?.verbs ?? [])
                for button in buttons(item) {
                    func verb(_ verb: RegistroAction.Verb) {
                        XCTAssertTrue(takes.contains(verb.rawValue) && !how.contains("unpaired"), "\(how) \(row.id): \(button.title) sends \(verb.rawValue)")
                    }
                    switch button.act {
                    case .option, .prior: verb(.answer)
                    case .pictures: XCTAssertFalse(takes.isDisjoint(with: ["answer", "say"]))
                    case .give, .popGive: verb(.give)
                    case .already, .notMine: XCTAssertFalse(takes.isDisjoint(with: ["answer", "say"]))
                    case .did: verb(.did)
                    case .step: verb(.step)
                    case .drop: verb(.drop)
                    case .tick: verb(.tick)
                    case .snooze, .popSnooze: verb(.snooze)
                    case .wake: verb(.wake)
                    case .restore: verb(.restore)
                    case .keep: verb(.keep)
                    case .reopen: verb(.reopen)
                    case .undo: verb(.undo)
                    case .change: verb(.change)
                    case .retry: verb(.retry)
                    case .close: XCTAssertFalse(takes.isDisjoint(with: ["close", "done"]))
                    case .clear, .putAway: verb(.clear)
                    case .accept: verb(.acceptUnverified)
                    case .approve: verb(.approve)
                    case .askChanges: verb(.requestChanges)
                    case .sendBack: verb(.sendBack)
                    case .join, .popJoin: verb(.join)
                    case .split, .run: XCTFail("the Mac's alone: \(button.title)")
                    case .resume, .start: XCTAssertTrue(desk.item(row).here.startable)
                    case .conversation: XCTAssertTrue(desk.reach.opens(row, "demo-build"))
                    case .again, .resend, .discard, .cancel, .sendNow, .next, .copy, .popMore, .link, .show: break
                    }
                }
            }
        }
    }

    /// Not paired to act: read, with the reason; a phone that may only read sends nothing.
    func testAPhoneThatMayOnlyReadSaysSo() async throws {
        let store = try await demo(["quiet", "unpaired"]), desk = store.inboxDesk
        let spend = try row(store, "spend")
        XCTAssertFalse(desk.takes(spend.id))
        XCTAssertTrue(desk.item(spend).options.isEmpty)
        desk.say(spend, .words, "hello")
        XCTAssertNil(desk.drafts.local[spend.id])
        let went = await desk.act(spend, .done)
        XCTAssertFalse(went)
        XCTAssertEqual(desk.said[spend.id]?.text, "This machine takes answers only with its action key paired.")
    }

    /// A lampd of 2.6: every item is in a view, what it takes is there, what it does
    /// not is said.
    func testAnOlderMachineDegradesInWords() async throws {
        let store = try await demo(["quiet", "older"]), desk = store.inboxDesk
        let list = desk.list(.init())
        XCTAssertGreaterThan(list.todoCount, 5)
        let spend = try row(store, "spend")
        XCTAssertEqual(desk.item(spend).options.map(\.button.title), ["Cap at 60 $", "Accept 115 $"])
        XCTAssertTrue(desk.item(spend).goes.writes, "an answer in words, as 2.6 takes it")
        XCTAssertFalse(desk.item(spend).takesFiles)
        desk.say(spend, .words, "Cap it")
        XCTAssertEqual(InboxSay.verb(.words, on: spend, can: []), .answer)
        let night = try row(store, "night")
        XCTAssertFalse(desk.item(night).goes.writes)
        XCTAssertTrue(desk.item(night).goes.text.contains("takes no messages"), desk.item(night).goes.text)
    }

    /// The person's words are a message, on an item with a frozen act too: the engine
    /// holds the act for them (docs/10). Where a machine takes no message, an answer.
    func testWordsOnAFrozenActAreAMessageThatHoldsIt() async throws {
        let store = try await demo()
        var spend = try row(store, "spend")
        XCTAssertEqual(InboxSay.verb(.words, on: spend, can: store.inboxDesk.can(spend.id)), .say)
        let act = #"{"kind":"reversible","hash":"abc","parts":[],"preconditions":[],"splits":false,"runs":true}"#
        spend.facts?.act = try JSONDecoder().decode(ItemFacts.Act.self, from: Data(act.utf8))
        XCTAssertEqual(InboxSay.verb(.words, on: spend, can: store.inboxDesk.can(spend.id)), .say)
        XCTAssertEqual(InboxSay.verb(.words, on: spend, can: []), .answer)
    }

    func testWhatVoiceOverSaysOfARow() async throws {
        let store = try await demo(), desk = store.inboxDesk
        let spend = try row(store, "spend")
        XCTAssertEqual(InboxRowView.spoken(desk.list(.init()).line(spend), title: spend.title),
                       "Decide, Hosting: cap at 60 $ or accept 115 $?, shop · director · 1 min, 13 h")
        let feed = try row(store, "feed")
        XCTAssertTrue(InboxRowView.spoken(desk.list(.init()).line(feed), title: feed.title).hasPrefix("Did not arrive, "))
        XCTAssertEqual(InboxRail.spoken([.init("Sent 09:20", .on), .init("Delivered", now: true), .init("Done")]), "Sent 09:20; Delivered, waited for; Done, not yet")
    }

    /// On the phone who it is with is one of the quiet words, before the age (the mock's).
    func testThePhonesChips() async throws {
        let store = try await demo(), desk = store.inboxDesk
        XCTAssertEqual(InboxItemView.words(desk.item(try row(store, "vtok")), wide: false), ["about 5 min", "Not 15:00–22:00", "director", "1 h ago"])
        XCTAssertEqual(InboxItemView.words(desk.item(try row(store, "vtok")), wide: true), ["about 5 min", "Not 15:00–22:00", "1 h ago"])
    }

    /// The language: the machine's, said to each; the first choice is the Mac's own.
    func testTheLanguageAgentsWriteIn() async throws {
        XCTAssertEqual(AgentLanguageSection.choices(chosen: "system", preferred: ["it-IT"]).map(\.label), ["Same as your Mac", "Italiano", "English"])
        XCTAssertEqual(MachineSource.commands(.language("it"), rows: [], sourceId: "m"), [V1Command(action: .language, name: "it")])
        XCTAssertNil(V1Command(action: .language, name: "it").problem)
        let store = try await demo()
        XCTAssertEqual(store.agentLanguage, "system")
        store.setAgentLanguage("it")
        XCTAssertEqual(store.savedAgentLanguage, "it")
        XCTAssertTrue(store.languageRefusers.isEmpty)
        let older = try await demo(["older"])
        XCTAssertEqual(older.languageRefusers, ["build.example.com"])
    }
}
