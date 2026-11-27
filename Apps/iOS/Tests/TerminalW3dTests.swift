import LampBoardCore
import LampBoardNodeLink
import SwiftTerm
import UIKit
import XCTest
@testable import LampBoardMobile

/// W3d, the terminal: the last four kept (H1.1-5), the looks (H1.8), the
/// vendored SwiftTerm's patches 2 and 3, and the iPad's queue keys (L.I3, D74).
@MainActor
final class TerminalW3dTests: XCTestCase {

    // MARK: - The last four

    func testAFifthTerminalClosesTheOneUsedLongestAgo() {
        let pool = TerminalPool()
        var made: [String: PoolTransport] = [:]
        for id in ["a", "b", "c", "d"] {
            _ = pool.checkout(id) { let t = PoolTransport(); made[id] = t; return t }
            pool.park(id)
        }
        XCTAssertEqual(pool.order, ["a", "b", "c", "d"])
        _ = pool.checkout("a") { XCTFail("a is kept"); return nil }
        _ = pool.checkout("e") { let t = PoolTransport(); made["e"] = t; return t }
        XCTAssertEqual(pool.order, ["c", "d", "a", "e"], "b was used longest ago")
        XCTAssertTrue(made["b"]!.closed, "and its connection is given back")
        XCTAssertFalse(made["a"]!.closed)
        XCTAssertEqual(TerminalPool.capacity, 4)
    }

    func testAKeptTerminalComesBackTheSameAndAttachesAgain() {
        let pool = TerminalPool()
        let transport = PoolTransport()
        let first = pool.checkout("api") { transport }
        first?.mounted(cols: 52, rows: 30)
        first?.press(.esc)
        pool.park("api")
        XCTAssertEqual(transport.calls, ["open 52x30", "park"], "off screen it gives its client back")
        let again = pool.checkout("api") { XCTFail("kept, not made again"); return nil }
        XCTAssertTrue(again === first, "the same terminal, screen and all")
        XCTAssertEqual(again?.lastSent, [0x1b], "what was typed in it is still there")
        XCTAssertEqual(transport.calls, ["open 52x30", "park", "unpark"])
    }

    func testATerminalThatEndedIsMadeAgain() {
        let pool = TerminalPool()
        let ended = PoolTransport()
        let first = pool.checkout("api") { ended }
        ended.onClose?("tmux has no session")
        let fresh = PoolTransport()
        let second = pool.checkout("api") { fresh }
        XCTAssertFalse(first === second)
        XCTAssertTrue(ended.closed)
    }

    /// The transport: parked, its tmux client lets go of the size and detaches;
    /// the foreground does not attach a parked terminal; shown again, it attaches.
    func testAParkedTerminalHoldsNoClientUntilItIsShown() async throws {
        let link = CountingLink()
        let transport = NodeTerminalTransport(link: link, session: "api", name: "Fake node")
        transport.open(cols: 52, rows: 30)
        try await eventually("attached") { link.attaches == 1 }
        try await eventually("its client known") { link.lastTerminal?.pidAsked == true }
        transport.park()
        try await eventually("released") { link.released == [[4242]] }
        try await eventually("its channel closed") { link.lastTerminal?.closed == true }
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(link.attaches, 1, "back in front, a parked terminal stays given back")
        transport.unpark()
        try await eventually("shown again, it attaches") { link.attaches == 2 }
        transport.close()
    }

    // MARK: - The looks

    func testALookIsAppliedAsTheMacAppliesIt() {
        let session = TerminalSession(transport: PoolTransport())
        var look = TerminalLook()
        look.themeId = "lagoon"
        session.apply(look.appearance(pad: false))
        XCTAssertEqual(RGBA(uiColor: session.terminalView.nativeBackgroundColor).hex, "#0F1A1F", "Lagoon's card")
        XCTAssertEqual(RGBA(uiColor: session.terminalView.nativeForegroundColor).hex, "#E0F0EE", "Lagoon's text")
        look.themeId = "vscode-dark"
        look.fontSize = 17
        session.apply(look.appearance(pad: false))
        XCTAssertEqual(session.terminalView.font.pointSize, 17)
        XCTAssertEqual(look.ansi?.count, 16, "VS Code's sixteen come with it")
    }

    func testASavedLookIsHeldToTheMacsRanges() throws {
        let json = ##"{"themeId":"nope","fontSize":99,"lineSpacing":3,"letterSpacing":0.2,"customBackground":"red","customAnsi":["#000000"]}"##
        let look = try JSONDecoder().decode(TerminalLook.self, from: Data(json.utf8))
        XCTAssertEqual(look.themeId, LiveTheme.defaultId)
        XCTAssertEqual(look.fontSize, LiveTheme.fontSizes.upperBound)
        XCTAssertEqual(look.lineSpacing, LiveTheme.lineSpacings.upperBound)
        XCTAssertEqual(look.letterSpacing, LiveTheme.letterSpacings.lowerBound)
        XCTAssertEqual(look.customBackground, "#13151f", "not a colour: the default kept")
        XCTAssertNil(look.customAnsi, "fifteen short of sixteen")
        XCTAssertEqual(TerminalLook.themes.map(\.name),
                       ["Night", "Lagoon", "Ember", "Paper", "VS Code Light", "VS Code Dark", "Custom"])
    }

    /// Patch 2: letters set tighter fit more columns in the same width.
    func testTighterLettersFitMoreColumns() {
        func columns(_ spacing: Double) -> Int {
            var look = TerminalLook()
            look.letterSpacing = spacing
            let controller = TerminalController(session: TerminalSession(transport: PoolTransport()),
                                                appearance: look.appearance(pad: false))
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
            window.rootViewController = controller
            window.isHidden = false
            window.layoutIfNeeded()
            defer { window.isHidden = true }
            return controller.drawnSize.cols
        }
        let normal = columns(1), tight = columns(0.85)
        XCTAssertGreaterThan(tight, normal, "0.85 of the advance: more columns than \(normal), got \(tight)")
    }

    // MARK: - Patch 3

    func testTheMacsTextKeysOnAnIPadKeyboard() {
        XCTAssertEqual(MacTextKeys.bytes(keyCode: .keyboardLeftArrow, modifiers: .command), [0x01], "⌘← start of line")
        XCTAssertEqual(MacTextKeys.bytes(keyCode: .keyboardRightArrow, modifiers: .command), [0x05], "⌘→ end of line")
        XCTAssertEqual(MacTextKeys.bytes(keyCode: .keyboardDeleteOrBackspace, modifiers: .command), [0x15], "⌘⌫ the line")
        XCTAssertEqual(MacTextKeys.bytes(keyCode: .keyboardDeleteOrBackspace, modifiers: .alternate), [0x1b, 0x7f], "⌥⌫ a word")
        XCTAssertNil(MacTextKeys.bytes(keyCode: .keyboardLeftArrow, modifiers: .alternate), "⌥← is upstream's ESC b")
        XCTAssertNil(MacTextKeys.bytes(keyCode: .keyboardLeftArrow, modifiers: [.command, .alternate]))
        XCTAssertNil(MacTextKeys.bytes(keyCode: .keyboardDeleteOrBackspace, modifiers: []), "a plain Delete is DEL")
        XCTAssertNil(MacTextKeys.bytes(keyCode: .keyboardA, modifiers: .command), "⌘A is not a text key")
    }

    // MARK: - Patch 4

    /// Text dropped on the terminal (a row's mention, a file's `@path`) is put in
    /// as a paste: it reaches the session, and nothing runs until Return.
    func testTextDroppedOnTheTerminalIsPastedNotRun() async throws {
        let transport = PoolTransport()
        let session = TerminalSession(transport: transport)
        let controller = TerminalController(session: session)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 820, height: 1180))
        window.rootViewController = controller
        window.isHidden = false
        window.layoutIfNeeded()
        defer { window.isHidden = true }
        session.terminalView.insertDroppedText("[session «api» 1234]")
        var sent = ""
        try await eventually("the drop reached the session") {
            sent = transport.sentLog.map { String(decoding: $0, as: UTF8.self) }.joined()
            return sent.contains("[session «api» 1234]")
        }
        XCTAssertFalse(sent.contains("\r"), "never a Return: \(sent.debugDescription)")
    }

    // MARK: - The iPad's queue keys

    func testTheQueueKeysMoveAndWaitBeforeActing() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        var keys = KeyQueue()
        keys.update(["a", "b", "c"], now: t0)
        XCTAssertEqual(keys.cursor, "a")
        keys.move(1)
        keys.move(1)
        keys.move(1)
        XCTAssertEqual(keys.cursor, "c", "J stops at the end")
        keys.move(-1)
        XCTAssertEqual(keys.cursor, "b")
        XCTAssertEqual(keys.place?.index, 2)
        XCTAssertFalse(keys.armed(now: t0.addingTimeInterval(0.5)), "not before 600 ms")
        XCTAssertTrue(keys.armed(now: t0.addingTimeInterval(0.6)))
        keys.update(["a", "c", "d"], now: t0.addingTimeInterval(5))
        XCTAssertEqual(keys.cursor, "a", "b left the queue: back to the first")
        keys.move(2)
        XCTAssertEqual(keys.cursor, "d")
        XCTAssertFalse(keys.armed(now: t0.addingTimeInterval(5.3)), "d just came in")
        XCTAssertTrue(keys.armed(now: t0.addingTimeInterval(5.6)))
    }

    func testOnIPadOOpensWhatNeedsYouOnlyOnceItIsArmed() async throws {
        let store = await demoStore()
        let router = SceneRouter()
        let now = Date()
        router.keys.update(store.needingYou.map(\.id), now: now)
        let waiting = try XCTUnwrap(router.keys.cursor)
        router.press(.open, store: store, now: now.addingTimeInterval(0.2))
        XCTAssertNil(router.selection, "200 ms after it came: nothing")
        router.press(.open, store: store, now: now.addingTimeInterval(0.7))
        XCTAssertEqual(router.selection, store.destination(for: store.session(waiting)!))
        XCTAssertFalse(router.queueKeysApply(compact: false), "a terminal on the right takes every key")
        XCTAssertFalse(router.queueKeysApply(compact: true), "never on an iPhone")
        router.press(.next, store: store, now: now.addingTimeInterval(1))
        XCTAssertNil(router.selection, "J shows the queue's card again")
        XCTAssertTrue(router.queueKeysApply(compact: false))
    }

    // MARK: - Helpers

    private func demoStore() async -> LightsStore {
        let suite = "lampboard.tests.\(UUID().uuidString)"
        let store = LightsStore(defaults: UserDefaults(suiteName: suite)!, launch: LaunchOptions(frozenAt: 30))
        store.start()
        for _ in 0..<50 where store.allSessions.count < 10 {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return store
    }

    private func eventually(_ what: String, within seconds: Double = 5, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > end { XCTFail("never: \(what)"); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

extension RGBA {
    init(uiColor: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))
    }
}

/// What the pool and the session asked of a transport.
@MainActor
private final class PoolTransport: TerminalTransport {
    var onOutput: (([UInt8]) -> Void)?
    var onClose: ((String?) -> Void)?
    var onNotice: ((String?) -> Void)?
    var sentLog: [[UInt8]] = []
    var reportsTmuxSize = false
    private(set) var calls: [String] = []
    private(set) var closed = false
    func open(cols: Int, rows: Int) { calls.append("open \(cols)x\(rows)") }
    func send(_ bytes: [UInt8]) { sentLog.append(bytes) }
    func resize(cols: Int, rows: Int) {}
    func close() { closed = true }
    func park() { calls.append("park") }
    func unpark() { calls.append("unpark") }
}

/// A machine whose attaches land at once, counted, with the release recorded.
private final class CountingLink: TmuxLink, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var releases: [[Int]] = []
    private var latest: CountedTmux?

    var attaches: Int { lock.withLock { count } }
    var released: [[Int]] { lock.withLock { releases } }
    var lastTerminal: CountedTmux? { lock.withLock { latest } }

    func attachTerminal(session: String, size: TerminalSize) async throws -> any AttachedTmux {
        let terminal = CountedTmux()
        lock.withLock { count += 1; latest = terminal }
        return terminal
    }

    func releaseTmuxSize(clients pids: [Int]) async throws -> TmuxSizeRule.Background {
        lock.withLock { releases.append(pids) }
        return TmuxSizeRule.Background(detached: Dictionary(uniqueKeysWithValues: pids.map { ($0, "/dev/pts/9") }), absent: [])
    }

    func tmuxClients() async throws -> [TmuxClient] { [] }
}

private final class CountedTmux: AttachedTmux, @unchecked Sendable {
    let inbound: AsyncStream<[UInt8]>
    private let feed: AsyncStream<[UInt8]>.Continuation
    private let lock = NSLock()
    private var asked = false
    private var isClosed = false

    init() { (inbound, feed) = AsyncStream.makeStream(of: [UInt8].self) }

    var pidAsked: Bool { lock.withLock { asked } }
    var closed: Bool { lock.withLock { isClosed } }
    var clientPid: Int? { 4242 }
    var exitStatus: Int? { nil }
    func clientPid(within seconds: TimeInterval) async -> Int? { lock.withLock { asked = true }; return 4242 }
    func write(_ bytes: [UInt8]) async throws {}
    func resize(_ size: TerminalSize) async throws {}
    func close() async {
        lock.withLock { isClosed = true }
        feed.finish()
    }
}
