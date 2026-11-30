import XCTest
import LampBoardCore
@testable import LampBoardMobile

/// The tabs at the foot (28/11/2026), their links and the Inbox's badge (D203).
@MainActor
final class InboxTabTests: XCTestCase {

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
        // The item itself, where its machine named it (D203); never an address made of what is not an id.
        let link = PushLink.url(sourceId: "machine-1", session: nil, event: "summary", about: "inbox", item: "shop-7")
        XCTAssertEqual(link?.absoluteString, "lampboard://inbox/machine-1/shop-7")
        XCTAssertEqual(link.flatMap(DeepLink.item), "machine-1/shop-7")
        XCTAssertNil(link.flatMap(DeepLink.tab), "an item is not a tab")
        XCTAssertEqual(PushLink.url(sourceId: "m", session: nil, event: "summary", about: "inbox", item: "../x"), PushLink.inbox)
        XCTAssertNil(DeepLink.item(of: URL(string: "lampboard://inbox/only")!))
        XCTAssertNil(DeepLink.item(of: URL(string: "lampboard://session/a/b")!))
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

    private func badge(_ how: Set<String> = [], _ change: (LightsStore) async -> Void = { _ in }) async -> InboxBadge? {
        var launch = LaunchOptions(frozenAt: 30, forceDemo: true)
        launch.demoInbox = how
        let store = LightsStore(defaults: UserDefaults(suiteName: "tabs.\(UUID())")!, launch: launch, inboxStore: .scratch())
        store.start()
        await store.loadInbox()
        await change(store)
        return store.inboxDesk.badge
    }

    /// All of To do, not only questions; red for what is broken with nobody on it.
    func testTheBadgeIsAllOfToDo() async throws {
        let all = await badge()
        XCTAssertEqual(all, InboxBadge(count: 15, red: true))
        let held = await badge(["quiet"]) { store in
            guard let row = store.inboxDesk.rows.first(where: { $0.id.hasSuffix("/spend") }) else { return }
            store.inboxDesk.say(row, .option, "Cap at 60 $", choice: "cap")
        }
        XCTAssertEqual(held?.count, 14, "what is said and travels has left To do at once")
        XCTAssertNil(InboxBadge.of(InboxList(rows: [], looking: .init(), now: t0)), "nothing waits: no badge")
    }

    /// Opened from a notification: the tab, the item, its own view; a filter hides nothing.
    func testALinkOpensAnItem() async throws {
        let store = LightsStore(defaults: UserDefaults(suiteName: "tabs.\(UUID())")!, launch: LaunchOptions(frozenAt: 30, forceDemo: true), inboxStore: .scratch())
        store.start()
        await store.loadInbox()
        let router = SceneRouter()
        router.inbox.project = "blog"
        router.handle(URL(string: "lampboard://inbox/demo-build/feed")!, store: store, compact: true)
        XCTAssertEqual(router.tab, .inbox)
        XCTAssertEqual(router.inbox.chosen, "demo-build/feed")
        XCTAssertEqual(router.inbox.view, .waiting, "an answer that did not arrive waits")
        let spend = try XCTUnwrap(store.inboxDesk.find("demo-build/spend"))
        router.choose(spend, in: store.inboxDesk)
        XCTAssertNil(router.inbox.project)
        // The way back to it, while its conversation is the one on screen.
        router.from = InboxFrom(id: spend.id, title: spend.title, session: "demo-api-00002")
        router.open(.terminal("demo-api-00002"), compact: true)
        XCTAssertEqual(router.strip(over: .terminal("demo-api-00002"))?.id, spend.id)
        XCTAssertNil(router.strip(over: .terminal("another")))
        router.backToInbox()
        XCTAssertEqual(router.tab, .inbox)
        XCTAssertEqual(router.inbox.chosen, spend.id)
        XCTAssertNil(router.from, "back in the Inbox, nothing typed elsewhere is said of it")
    }
}
