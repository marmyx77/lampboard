import XCTest
@testable import LampBoardMobile

/// The way in: from «something is amber» to «I answered it». The keys an answer sends,
/// the queue the jump follows, the words of the headline, the order Edit mode makes.
final class WayInTests: XCTestCase {

    // MARK: - The answer's keys

    func testAnAnswerSendsTheDialogsOwnKeys() {
        XCTAssertEqual(PermissionAnswer.yes.bytes, [0x31], "1 picks Yes whatever is highlighted")
        XCTAssertEqual(PermissionAnswer.no.bytes, [0x1b], "Esc is «No, and tell Claude what to do differently»")
        XCTAssertFalse(PermissionAnswer.allCases.contains { $0.bytes == [0x32] },
                       "never 2: in Claude Code's dialogs the second choice is a kind of yes")
    }

    // MARK: - The jump's queue

    func testTheQueueFollowsTheColumnNotTheClock() {
        // The later amber is first in the person's order: it is first in the queue.
        let early = session("early", .awaiting, project: "~/work/a", since: 0)
        let late = session("late", .awaiting, project: "~/work/b", since: 600)
        let reading = session("read", .ready, project: "~/work/c")
        let rows = [row([late]), row([reading]), row([early])]
        XCTAssertEqual(WaitingQueue.needingYou(rows: rows).map(\.id), ["late", "early"])
    }

    func testHiddenRowsComeLastAndOnlyOnce() {
        let shown = session("shown", .awaiting, project: "~/work/a")
        let hidden = session("hidden", .awaiting, project: "~/work/h")
        let queue = WaitingQueue.needingYou(rows: [row([shown])], hidden: [hidden, shown])
        XCTAssertEqual(queue.map(\.id), ["shown", "hidden"])
    }

    func testABlocksConversationsJoinInTheirOrder() {
        let one = session("one", .awaiting, project: "~/work/a", since: 0)
        let two = session("two", .awaiting, project: "~/work/a", since: 5)
        let block = LightRow(id: one.projectKey, sessions: [one, two], conversationOrder: ["two", "one"])
        XCTAssertEqual(WaitingQueue.needingYou(rows: [block]).map(\.id), ["two", "one"])
    }

    func testNextWraps() {
        let queue = [session("a", .awaiting), session("b", .awaiting, project: "~/work/b")]
        XCTAssertEqual(WaitingQueue.next(after: nil, in: queue)?.id, "a")
        XCTAssertEqual(WaitingQueue.next(after: "a", in: queue)?.id, "b")
        XCTAssertEqual(WaitingQueue.next(after: "b", in: queue)?.id, "a")
        XCTAssertEqual(WaitingQueue.next(after: "elsewhere", in: queue)?.id, "a")
        XCTAssertNil(WaitingQueue.next(after: nil, in: []))
    }

    func testTheJumpPointsPastWhatIsOnScreen() {
        let a = session("a", .awaiting), b = session("b", .awaiting, project: "~/work/b")
        let c = session("c", .awaiting, project: "~/work/c")
        let queue = [a, b, c]
        XCTAssertEqual(WaitingQueue.jumpTarget(in: queue, onScreen: []), JumpTarget(session: a, more: 2))
        XCTAssertEqual(WaitingQueue.jumpTarget(in: queue, onScreen: ["a"]), JumpTarget(session: b, more: 1),
                       "the row in view carries its own Allow and Deny: the bar points past it")
        XCTAssertEqual(WaitingQueue.jumpTarget(in: queue, onScreen: ["b"]), JumpTarget(session: a, more: 1),
                       "still the person's order, not the scroll's")
        XCTAssertNil(WaitingQueue.jumpTarget(in: queue, onScreen: ["a", "b", "c"]), "nothing to repeat")
        XCTAssertNil(WaitingQueue.jumpTarget(in: [], onScreen: []))
    }

    // MARK: - The headline

    func testTheHeadlineIsTheMostPressingCount() {
        let all = [session("a", .awaiting), session("b", .ready), session("c", .ready), session("d", .failed),
                   session("e", .working)]
        XCTAssertEqual(WaitingSummary.of(all),
                       WaitingSummary(headline: "1 needs you", detail: "2 to read · 1 stopped", status: .awaiting))
        XCTAssertEqual(WaitingSummary.of([session("a", .ready)]),
                       WaitingSummary(headline: "1 to read", detail: nil, status: .ready))
        XCTAssertEqual(WaitingSummary.of([session("a", .awaiting), session("b", .awaiting)]).headline, "2 need you")
        XCTAssertEqual(WaitingSummary.of([session("e", .working), session("f", .idle)]),
                       WaitingSummary(headline: "Nothing needs you", detail: "1 working", status: nil))
    }

    /// The ring's letter is drawn, not written: VoiceOver and the long-press card spell it.
    func testTheRingsLetterIsSpelledForVoiceOverAndTheCard() {
        var api = session("api", .awaiting)
        api.context = ContextGauge(tokens: 640_000, model: "claude-opus-5-5", window: 1_000_000, confidence: .exact)
        let sentence = RowText.accessibilitySentence(for: row([api]), machine: "build.example.com", now: Date())
        XCTAssertTrue(sentence.contains("context Opus 64%"), sentence)
        let card = RowText.card(for: row([api]), machine: "build.example.com", now: Date())
        XCTAssertTrue(card.contains { $0.hasPrefix("Context 64% · Opus") }, "\(card)")
    }

    // MARK: - The line under a session's name

    func testTheMetaLineSaysWhereAndHowFull() {
        var api = session("a", .awaiting)
        api.context = ContextGauge(tokens: 640_000, model: "claude-opus-5-5", window: 1_000_000, confidence: .exact)
        api.permissionMode = "default"
        api.surface = "terminal"
        XCTAssertEqual(SessionMeta.line(for: api, machine: "build.example.com"), "build.example.com · Opus 64%",
                       "no surface, no default mode, no lone letter")
        api.permissionMode = "plan"
        XCTAssertEqual(SessionMeta.line(for: api, machine: "build.example.com"), "build.example.com · Opus 64% · plan mode")
        var codex = session("c", .idle)
        codex.agent = .codex
        XCTAssertEqual(SessionMeta.line(for: codex, machine: "Desk Mac"), "Desk Mac · Codex")
    }

    func testTheMachineIsNamedAsTheMacDoes() {
        XCTAssertEqual(RowText.machineShort("build.example.com"), "build")
        XCTAssertEqual(RowText.machineShort("Desk Mac"), "Desk Mac")
        XCTAssertEqual(RowText.machineShort("  lab.example.net "), "lab")
        XCTAssertEqual(RowText.machineShort("a-very-long-machine-name"), "a-very-long-mac…")
    }

    // MARK: - Edit mode

    func testADragMovesOnlyWhatWasDragged() {
        let order = ["a", "b", "c", "d"]
        XCTAssertEqual(RowOrder.moving(offsets: [0], to: 3, in: order, visible: order), ["b", "c", "a", "d"])
        XCTAssertEqual(RowOrder.moving(offsets: [3], to: 0, in: order, visible: order), ["d", "a", "b", "c"])
        XCTAssertEqual(RowOrder.moving(offsets: [1], to: 1, in: order, visible: order), order, "dropped where it was")
    }

    func testRowsOffScreenKeepTheirPlaces() {
        // «x» is filtered out or folded: the drag reorders a, b, c around it.
        let order = ["a", "x", "b", "c"]
        XCTAssertEqual(RowOrder.moving(offsets: [2], to: 0, in: order, visible: ["a", "b", "c"]), ["c", "x", "a", "b"])
    }

    func testABadDragChangesNothing() {
        XCTAssertEqual(RowOrder.moving(offsets: [9], to: 0, in: ["a"], visible: ["a"]), ["a"])
        XCTAssertEqual(RowOrder.moving(offsets: [], to: 0, in: ["a"], visible: ["a"]), ["a"])
    }

    // MARK: - Search

    func testSearchFindsByNameFolderMachineAndActivity() {
        var api = session("a", .awaiting, project: "~/work/api", source: "build", title: "Retry policy")
        api.pendingAsk = "Bash: npm publish"
        let docs = session("d", .ready, project: "~/work/docs-site", source: "mac", title: "Docs site build")
        let rows = [row([api]), row([docs])]
        let machine: (String) -> String = { $0 == "build" ? "build.example.com" : "Desk Mac" }
        func find(_ query: String) -> [String] {
            LightsSearch.filter(rows, query: query, machine: machine, now: t0).map(\.primary.id)
        }
        XCTAssertEqual(find("retry"), ["a"])
        XCTAssertEqual(find("DOCS-SITE"), ["d"])
        XCTAssertEqual(find("desk"), ["d"])
        XCTAssertEqual(find("npm publish"), ["a"], "every word, anywhere")
        XCTAssertEqual(find("  "), ["a", "d"], "an empty search hides nothing")
        XCTAssertEqual(find("nothing like this"), [])
    }
}

/// Answering from the list and from the terminal, on the frozen demo.
@MainActor
final class AnsweringTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        suite = "lampboard.answer.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func store() async -> LightsStore {
        let store = LightsStore(defaults: defaults, launch: LaunchOptions(frozenAt: 30))
        store.start()
        for _ in 0..<50 where store.allSessions.count < 10 {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return store
    }

    private func wait(_ store: LightsStore, until condition: () -> Bool) async {
        for _ in 0..<50 where !condition() {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testTheStoreKnowsWhatWaitsAndSaysItAsAHeadline() async {
        let store = await store()
        XCTAssertEqual(store.needingYou.map(\.id), ["demo-api-00002"])
        XCTAssertEqual(store.summary.headline, "1 needs you")
        XCTAssertEqual(store.summary.detail, "2 to read · 1 stopped")
    }

    func testAllowFromTheListLetsTheWorkGoOnWithoutMovingARow() async {
        let store = await store()
        let before = store.rendering.rows.map(\.id)
        XCTAssertTrue(store.canAnswer(store.session("demo-api-00002")!))
        store.answer("demo-api-00002", .yes)
        await wait(store) { store.session("demo-api-00002")?.status == .working }
        XCTAssertEqual(store.session("demo-api-00002")?.status, .working, "allowed: it runs the command")
        XCTAssertEqual(store.rendering.rows.map(\.id), before, "and no row moved (D23)")
        XCTAssertTrue(store.needingYou.isEmpty)
    }

    func testDenyFromTheListStopsIt() async {
        let store = await store()
        store.answer("demo-api-00002", .no)
        await wait(store) { store.session("demo-api-00002")?.status == .ready }
        XCTAssertEqual(store.session("demo-api-00002")?.lastMessage, DemoTimeline.declinedAnswer)
    }

    func testNothingIsAnsweredWhereActionsAreOff() async {
        let store = await store()
        var asking = store.session("demo-docs-0001")!
        asking.status = .awaiting
        asking.pendingAsk = "Bash: rm -rf build"
        XCTAssertFalse(store.canAnswer(asking), "the demo Mac keeps terminal and actions off (Q17)")
        XCTAssertFalse(store.canAnswer(store.session("demo-checkout8")!), "a silent machine cannot be answered")
        XCTAssertFalse(store.canAnswer(store.session("demo-docs-0001")!), "green is read, not answered")
    }

    func testEditModesDragKeepsTheOrder() async {
        let store = await store()
        let before = store.rendering.rows.map(\.id)
        store.moveRows(from: [0], to: 2)
        XCTAssertEqual(store.rendering.rows.map(\.id), [before[1], before[0]] + before[2...])
        XCTAssertEqual(store.prefs.order.prefix(2), [before[1], before[0]])
    }

    func testTheTerminalsYesAndNoSendTheKeys() async {
        let world = DemoWorld(start: t0, frozenElapsed: 30)
        let asking = world.session("demo-api-00002")!
        let transport = DemoTerminalTransport(session: asking, world: world)
        transport.open(cols: 60, rows: 30)
        let terminal = TerminalSession(transport: transport)
        terminal.answer(.yes, askedAt: asking.statusSince)
        XCTAssertEqual(terminal.lastSent, [0x31])
        XCTAssertEqual(transport.sentLog.last, [0x31])
        XCTAssertEqual(terminal.answeredAsk, asking.statusSince, "the bar steps aside for this question")
        XCTAssertEqual(world.marks.answered["demo-api-00002"]?.allowed, true)

        let other = DemoWorld(start: t0, frozenElapsed: 30)
        let declining = DemoTerminalTransport(session: other.session("demo-api-00002")!, world: other)
        declining.open(cols: 60, rows: 30)
        TerminalSession(transport: declining).answer(.no, askedAt: asking.statusSince)
        XCTAssertEqual(declining.sentLog.last, [0x1b])
        XCTAssertEqual(other.marks.answered["demo-api-00002"]?.allowed, false)
    }
}
