import XCTest
import LampBoardCore
@testable import LampBoardMobile

/// The tabs at the foot (28/11/2026) and the Inbox's answers under its rows:
/// the tab list, the badge, the order of the buttons, and what a row says
/// between the tap and the next read.
@MainActor
final class InboxTabTests: XCTestCase {

    private func payload(_ json: String) throws -> RegistroInboxJSON.Payload {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(RegistroInboxJSON.Payload.self, from: Data(json.utf8))
    }

    private func row(_ id: String, _ section: String, phase: String? = nil, options: String? = nil,
                     kind: String = "question", verified: Bool? = nil) -> String {
        var fields = [#""id":"m/\#(id)""#, #""section":"\#(section)""#, #""mark":"amber""#, #""title":"\#(id)""#,
                      #""project":"p""#, #""account":"a""#, #""count":1"#, #""time":"2027-01-15T08:00:00Z""#,
                      #""maybeAnswered":false"#, #""directorUnseen":false"#, #""kind":"\#(kind)""#]
        if let phase { fields.append(#""phase":"\#(phase)""#) }
        if let options { fields.append(#""options":\#(options)"#) }
        if let verified { fields.append(#""verified":\#(verified)"#) }
        return "{" + fields.joined(separator: ",") + "}"
    }

    private func inbox(_ rows: [String], needsYou: Int = 0, broken: Int = 0) throws -> RegistroInboxJSON.Payload {
        try payload(#"{"headline":"h","needsYou":\#(needsYou),"broken":\#(broken),"cantCheck":false,"heartbeat":"2027-01-15T08:00:00Z","rows":[\#(rows.joined(separator: ","))]}"#)
    }

    // MARK: - The tabs

    func testTheTabsAreOneListInOrder() {
        XCTAssertEqual(AppTab.allCases, [.sessions, .inbox, .today])
        XCTAssertEqual(AppTab.allCases.map(\.title), ["Sessions", "Inbox", "Today"])
        XCTAssertEqual(Set(AppTab.allCases.map(\.systemImage)).count, AppTab.allCases.count, "one icon each")
        XCTAssertEqual(AppTab.allCases.map(\.accessibilityIdentifier), ["tab.sessions", "tab.inbox", "tab.today"])
    }

    func testATabHasALinkAndAnInboxPushOpensIt() {
        for tab in AppTab.allCases {
            XCTAssertEqual(DeepLink.tab(of: DeepLink.url(for: tab)), tab)
        }
        XCTAssertNil(DeepLink.tab(of: URL(string: "lampboard://session/abc")!), "a session is not a tab")
        XCTAssertNil(DeepLink.tab(of: URL(string: "https://inbox")!))
        // `lampd` sends each new Inbox item as a summary that names no session.
        XCTAssertEqual(PushLink.url(sourceId: "m", session: nil, event: "summary", about: "inbox"), PushLink.inbox)
        // The Mac going to sleep, what waited meanwhile: what waits is in Sessions (P1).
        XCTAssertEqual(PushLink.url(sourceId: "m", session: nil, event: "summary", about: "sessions"), PushLink.sessions)
        XCTAssertEqual(DeepLink.tab(of: PushLink.sessions), .sessions)
        func about(_ title: String, _ said: PushAbout? = nil) -> PushAbout? {
            PushContent(source: "m", journal: "j", seq: 1, at: Date(), title: title, body: "", session: nil, event: .summary, about: said).subject
        }
        XCTAssertEqual(about("studio"), .sessions, "a Mac that does not say")
        XCTAssertEqual(about("Needs you · shop"), .inbox, "a lampd that does not say")
        XCTAssertEqual(about("Broken · shop · ×2"), .inbox)
        XCTAssertEqual(about("studio", .inbox), .inbox, "what it says wins")
        XCTAssertNil(PushLink.url(sourceId: "m", session: nil, event: "waiting"), "a waiting push names its session")
        let router = SceneRouter()
        router.handle(PushLink.inbox, store: LightsStore(defaults: UserDefaults(suiteName: "tabs.\(UUID())")!,
                                                         launch: LaunchOptions(forceNoDemo: true)), compact: true)
        XCTAssertEqual(router.tab, .inbox)
        router.open(.reading("s1"), compact: true)
        XCTAssertEqual(router.tab, .sessions, "a session opens on the Sessions tab")
        XCTAssertTrue(router.queueKeysApply(compact: false))
        router.tab = .inbox
        XCTAssertFalse(router.queueKeysApply(compact: false), "J K O A D belong to the Sessions tab")
    }

    // MARK: - The badge

    func testTheBadgeCountsNeedsYouAndBrokenRedOnlyWhenBroken() throws {
        let calm = try inbox([row("q1", "needsYou"), row("q2", "needsYou"), row("f1", "fyi"), row("h1", "history")])
        XCTAssertEqual(InboxBadge.of(calm), InboxBadge(count: 2, red: false))
        let broken = try inbox([row("b1", "broken", phase: "broken"), row("b2", "broken", phase: "back"), row("q1", "needsYou")])
        XCTAssertEqual(InboxBadge.of(broken), InboxBadge(count: 2, red: true), "a problem that is back is not broken")
        XCTAssertNil(InboxBadge.of(try inbox([row("f1", "fyi")])), "nothing waits: no badge")
        XCTAssertNil(InboxBadge.of(nil))
    }

    // MARK: - The buttons

    func testTheDefaultIsFirstAndAnOnlyYouOptionNeverIs() throws {
        let options = #"[{"id":"pay","label":"Pay","recommended":true,"onlyYou":true},{"id":"no","label":"No","recommended":false,"onlyYou":false},{"id":"yes","label":"Yes","recommended":true,"onlyYou":false}]"#
        let buttons = InboxButton.buttons(for: try inbox([row("q", "needsYou", options: options)]).rows[0])
        XCTAssertEqual(buttons.map(\.title), ["Yes (default)", "No", "Pay · only you", "Tomorrow 9:00"])
        XCTAssertEqual(buttons.filter(\.prominent).map(\.label), ["Yes"], "only the true default is the prominent one")
        XCTAssertEqual(buttons[0].verb, .answer)
        XCTAssertEqual(buttons[0].option, "yes")
        XCTAssertEqual(buttons[0].doneText, "Answered: Yes")

        let alone = #"[{"id":"sign","label":"Sign","recommended":true,"onlyYou":true}]"#
        let lone = InboxButton.buttons(for: try inbox([row("q", "needsYou", options: alone)]).rows[0])
        XCTAssertEqual(lone.map(\.title), ["Tomorrow 9:00", "Sign · only you"], "only-you alone: still never first")
        XCTAssertFalse(lone.contains(where: \.prominent))
    }

    func testARowWithNoOptionsShowsDoneAndOtherSectionsTheirOwn() throws {
        let page = try inbox([row("q", "needsYou"), row("b", "broken", phase: "broken"),
                              row("d", "fyi", kind: "delivered", verified: false), row("c", "fyi", kind: "decided"),
                              row("h", "history")])
        XCTAssertEqual(InboxButton.buttons(for: page.rows[0]).map(\.label), ["Tomorrow 9:00", "Done"])
        XCTAssertEqual(InboxButton.buttons(for: page.rows[1]).map(\.label), [], "never only a way to put it off")
        XCTAssertEqual(InboxButton.buttons(for: page.rows[2]).map(\.label), ["Accept unverified"])
        XCTAssertEqual(InboxButton.buttons(for: page.rows[3]).map(\.label), ["Clear"])
        XCTAssertEqual(InboxButton.buttons(for: page.rows[4]), [], "History takes no answer")
    }

    // MARK: - Between the tap and the next read

    func testAnAnswerShowsSendingThenTakenThenLeavesForHistory() throws {
        var board = InboxBoard()
        board.loaded(try inbox([row("b", "broken", phase: "broken"), row("q", "needsYou"), row("q2", "needsYou")],
                           needsYou: 2, broken: 1), askedAt: board.moves)
        XCTAssertEqual(board.badge, InboxBadge(count: 3, red: true))
        board.sending("m/q")
        XCTAssertEqual(board.state("m/q"), .sending)
        board.taken("m/q", "Answered: Yes")
        XCTAssertEqual(board.state("m/q"), .taken("Answered: Yes"))
        board.leave("m/q", toHistory: true, now: t0)
        XCTAssertNil(board.state("m/q"))
        XCTAssertEqual(board.payload?.rows.first { $0.id == "m/q" }?.section, "history")
        XCTAssertEqual(board.badge, InboxBadge(count: 2, red: true), "the badge drops at once")
        XCTAssertEqual(board.payload?.headline, "1 needs you · 1 broken")
        board.leave("m/b", toHistory: false, now: t0)
        XCTAssertNil(board.payload?.rows.first { $0.id == "m/b" }, "put off until tomorrow: out of sight")
        XCTAssertEqual(board.badge, InboxBadge(count: 1, red: false), "nothing broken: no longer red")
    }

    func testAReadAskedBeforeTheAnswerDoesNotBringTheRowBack() throws {
        var board = InboxBoard()
        let before = try inbox([row("q", "needsYou"), row("q2", "needsYou")], needsYou: 2)
        board.loaded(before, askedAt: board.moves)
        let asked = board.moves
        board.leave("m/q", toHistory: true, now: t0)
        board.loaded(before, askedAt: asked)
        XCTAssertEqual(board.payload?.rows.first { $0.id == "m/q" }?.section, "history", "a stale read keeps it gone")
        XCTAssertEqual(board.badge?.count, 1)
        // A read asked after it is the machine's word.
        board.loaded(before, askedAt: board.moves)
        XCTAssertEqual(board.payload?.rows.first { $0.id == "m/q" }?.section, "needsYou")
    }

    func testARefusalStaysUnderTheRowAndASendingRowKeepsSayingSo() throws {
        var board = InboxBoard()
        let page = try inbox([row("q", "needsYou"), row("q2", "needsYou")], needsYou: 2)
        board.loaded(page, askedAt: board.moves)
        board.failed("m/q", "the machine did not take it")
        board.sending("m/q2")
        board.loaded(page, askedAt: board.moves)
        XCTAssertEqual(board.state("m/q"), .failed("the machine did not take it"))
        XCTAssertEqual(board.state("m/q2"), .sending)
        board.loaded(try inbox([row("q2", "needsYou")], needsYou: 1), askedAt: board.moves)
        XCTAssertNil(board.state("m/q"), "gone from the machine: its refusal goes with it")
    }

    // MARK: - Through the store

    func testTheDemoInboxTakesAnAnswerAndTheRowLeaves() async throws {
        let store = LightsStore(defaults: UserDefaults(suiteName: "tabs.\(UUID())")!,
                                launch: LaunchOptions(frozenAt: 30, forceDemo: true))
        store.start()
        await store.loadInbox()
        let board = store.inboxBoard
        let merge = try XCTUnwrap(board.payload?.rows.first { $0.id.hasSuffix("/merge") })
        XCTAssertTrue(store.takesActions(onItem: merge.id))
        let before = try XCTUnwrap(board.badge)
        XCTAssertTrue(before.red, "the demo has a broken row")
        let yes = try XCTUnwrap(InboxButton.buttons(for: merge).first)
        XCTAssertEqual(yes.label, "Merge")
        XCTAssertTrue(yes.prominent)
        await store.press(yes, on: merge, beat: 0)
        XCTAssertEqual(store.inboxBoard.payload?.rows.first { $0.id == merge.id }?.section, "history")
        XCTAssertEqual(store.inboxBoard.badge?.count, before.count - 1)
        let renew = try XCTUnwrap(store.inboxBoard.payload?.rows.first { $0.id.hasSuffix("/renew") })
        XCTAssertEqual(InboxButton.buttons(for: renew).first?.label, "Let it lapse", "the only-you option is not first")
    }

    func testARefusedAnswerComesBackWithTheMachinesWords() async throws {
        let source = RefusingSource()
        let store = LightsStore(defaults: UserDefaults(suiteName: "tabs.\(UUID())")!,
                                launch: LaunchOptions(frozenAt: 30, forceNoDemo: true), extraSources: [source])
        store.start()
        source.answer = try inbox([row("q", "needsYou")], needsYou: 1)
        await store.loadInbox()
        let row = try XCTUnwrap(store.inboxBoard.payload?.rows.first)
        XCTAssertEqual(row.id, "refusing/m/q")
        await store.press(InboxButton.buttons(for: row)[0], on: row, beat: 0)
        XCTAssertEqual(store.inboxBoard.state(row.id), .failed("no such item"))
        XCTAssertEqual(store.inboxBoard.payload?.rows.first?.section, "needsYou", "the row comes back")
        XCTAssertEqual(source.asked.map(\.verb), [.snooze])
        XCTAssertEqual(source.asked.first?.item, "m/q", "the item's own id, without its machine")
    }
}

/// A machine whose Registro refuses every answer.
@MainActor
private final class RefusingSource: LightsSource {
    let id = "refusing"
    let displayName = "build.example.com"
    let kind = SourceKind.node
    var terminal: TerminalAvailability { .available }
    var answer: RegistroInboxJSON.Payload?
    private(set) var asked: [RegistroAction] = []

    func hello() async throws -> SourceHello { SourceHello(protocolVersion: 1, minClient: 1, serverVersion: "test", stateAge: 0) }
    func snapshot() async throws -> LightsSnapshot {
        LightsSnapshot(seq: 0, sessions: [], stateAt: t0, reachable: true, unreachableSince: nil)
    }
    func events(since seq: UInt64) -> AsyncThrowingStream<LightsEvent, Error> { AsyncThrowingStream { _ in } }
    func transcript(_ sessionId: String, last: Int) async throws -> TranscriptSlice { TranscriptSlice(messages: [], omitted: 0) }
    func send(_ command: LightsCommand) async throws {}
    func makeTerminal(for sessionId: String) -> TerminalTransport? { nil }
    func inbox() async -> RegistroInboxJSON.Payload? { answer }
    var takesItemActions: Bool { true }
    func act(onItem action: RegistroAction) async throws {
        asked.append(action)
        throw ActionFailure("no such item")
    }
}
