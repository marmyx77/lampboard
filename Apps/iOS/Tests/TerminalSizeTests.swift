import LampBoardCore
import LampBoardNodeLink
import UIKit
import XCTest
@testable import LampBoardMobile

/// The defect of build 6 on the person's iPhone (17/10): tmux drew for a terminal wider
/// than the one on screen, so every line spilled into the next and scrolling left
/// the first columns behind. The size the view draws at must be the size tmux is
/// given, from the attach on.
@MainActor
final class TerminalSizeTests: XCTestCase {

    // MARK: - The view

    /// The controller opens its terminal at the size SwiftTerm lays out, not at
    /// SwiftTerm's 80×25 from before its first layout.
    func testTheTerminalOpensAtTheSizeItIsDrawnAt() {
        let transport = RecordingTransport()
        let controller = TerminalController(session: TerminalSession(transport: transport))
        // An iPhone 16 Pro Max in portrait, in points.
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 430, height: 932))
        window.rootViewController = controller
        window.isHidden = false
        window.layoutIfNeeded()
        defer { window.isHidden = true }

        let drawn = controller.drawnSize
        XCTAssertLessThan(drawn.cols, 80, "a phone's width at 13 points holds fewer than 80 columns")
        XCTAssertEqual(transport.opened, ["\(drawn.cols)x\(drawn.rows)"],
                       "the attach's size is the drawn one; resizes after it: \(transport.resized)")
    }

    /// A kept terminal's view goes to its next controller on a later turn, never while
    /// that controller is made: that is inside SwiftUI's update, and the keyboard it may
    /// hold would update the same graph again.
    func testAKeptTerminalIsTakenOnALaterTurn() async {
        let session = TerminalSession(transport: RecordingTransport())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 430, height: 932))
        let first = TerminalController(session: session)
        window.rootViewController = first
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        defer { window.isHidden = true }
        XCTAssertTrue(session.terminalView.becomeFirstResponder())
        let next = TerminalController(session: session)
        next.loadViewIfNeeded()
        XCTAssertTrue(session.terminalView.superview === first.view, "not while it is made")
        XCTAssertTrue(session.terminalView.isFirstResponder)
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(session.terminalView.superview === first.view, "nor by one that is not shown")
        window.rootViewController = next
        for _ in 0..<100 where session.terminalView.superview !== next.view { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(session.terminalView.superview === next.view)
        XCTAssertTrue(session.terminalView.terminalDelegate === next)
    }

    /// The controller it was taken from takes it again when it is shown.
    func testAControllerShownAgainTakesItsTerminalBack() async {
        let session = TerminalSession(transport: RecordingTransport())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 430, height: 932))
        let first = TerminalController(session: session)
        window.rootViewController = first
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        defer { window.isHidden = true }
        let next = TerminalController(session: session)
        window.rootViewController = next
        for _ in 0..<100 where session.terminalView.superview !== next.view { try? await Task.sleep(nanoseconds: 10_000_000) }
        window.rootViewController = first
        for _ in 0..<100 where session.terminalView.superview !== first.view { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(session.terminalView.superview === first.view)
    }

    // MARK: - The transport

    /// The view resizes (its first layout, then the keyboard) while the attach is
    /// still on its way, behind ssh and Face ID: tmux ends at the last size.
    func testAResizeWhileTheAttachIsOnItsWayReachesTmux() async throws {
        let link = HeldLink()
        let transport = NodeTerminalTransport(link: link, session: "api", name: "Fake node")
        transport.open(cols: 80, rows: 25)
        try await eventually("the attach started") { link.isWaiting }
        transport.resize(cols: 52, rows: 48)
        transport.resize(cols: 52, rows: 25)
        link.letTheAttachLand()
        try await eventually("tmux at the view's last size, not \(link.tmuxSize)") {
            link.tmuxSize == TerminalSize(columns: 52, rows: 25)
        }
        transport.close()
    }

    /// Nothing changed while attaching: no window change is sent for nothing.
    func testAnAttachAtTheRightSizeSendsNoResize() async throws {
        let link = HeldLink()
        let transport = NodeTerminalTransport(link: link, session: "api", name: "Fake node")
        transport.open(cols: 52, rows: 25)
        try await eventually("the attach started") { link.isWaiting }
        link.letTheAttachLand()
        try await eventually("attached") { link.terminal.attached }
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(link.terminal.resizes, [], "the attach already had the size")
        XCTAssertEqual(link.tmuxSize, TerminalSize(columns: 52, rows: 25))
        transport.resize(cols: 52, rows: 30)
        try await eventually("a resize after the attach goes to tmux") {
            link.tmuxSize == TerminalSize(columns: 52, rows: 30)
        }
        transport.close()
    }

    // MARK: - Helpers

    private func eventually(_ what: String, within seconds: Double = 5,
                            _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > end {
                XCTFail("never: \(what)")
                return
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

/// What the view asked of its transport.
@MainActor
private final class RecordingTransport: TerminalTransport {
    var onOutput: (([UInt8]) -> Void)?
    var onClose: ((String?) -> Void)?
    var onNotice: ((String?) -> Void)?
    var sentLog: [[UInt8]] = []
    var reportsTmuxSize = false
    private(set) var opened: [String] = []
    private(set) var resized: [String] = []

    func open(cols: Int, rows: Int) { opened.append("\(cols)x\(rows)") }
    func send(_ bytes: [UInt8]) { sentLog.append(bytes) }
    func resize(cols: Int, rows: Int) { resized.append("\(cols)x\(rows)") }
    func close() {}
}

/// A machine whose attach waits until the test lets it land.
private final class HeldLink: TmuxLink, @unchecked Sendable {
    let terminal = FakeTmux()
    private let lock = NSLock()
    private var gate: CheckedContinuation<Void, Never>?
    private var landNow = false
    private var attachSize: TerminalSize?

    var isWaiting: Bool { lock.withLock { gate != nil } }

    /// The size tmux gives the client: the attach's, then each window change.
    var tmuxSize: TerminalSize? { terminal.resizes.last ?? lock.withLock { attachSize } }

    func letTheAttachLand() {
        let waiting: CheckedContinuation<Void, Never>? = lock.withLock {
            landNow = true
            defer { gate = nil }
            return gate
        }
        waiting?.resume()
    }

    func attachTerminal(session: String, size: TerminalSize) async throws -> any AttachedTmux {
        lock.withLock { attachSize = size }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let now = lock.withLock {
                if landNow { return true }
                gate = continuation
                return false
            }
            if now { continuation.resume() }
        }
        terminal.markAttached()
        return terminal
    }

    func releaseTmuxSize(clients pids: [Int]) async throws -> TmuxSizeRule.Background {
        TmuxSizeRule.Background(detached: [:], absent: pids)
    }

    func tmuxClients() async throws -> [TmuxClient] { [] }
}

private final class FakeTmux: AttachedTmux, @unchecked Sendable {
    let inbound: AsyncStream<[UInt8]>
    private let feed: AsyncStream<[UInt8]>.Continuation
    private let lock = NSLock()
    private var sizes: [TerminalSize] = []
    private var isAttached = false

    init() {
        (inbound, feed) = AsyncStream.makeStream(of: [UInt8].self)
    }

    var resizes: [TerminalSize] { lock.withLock { sizes } }
    var attached: Bool { lock.withLock { isAttached } }
    func markAttached() { lock.withLock { isAttached = true } }

    var clientPid: Int? { 4242 }
    var exitStatus: Int? { nil }
    func clientPid(within seconds: TimeInterval) async -> Int? { 4242 }
    func write(_ bytes: [UInt8]) async throws {}
    func resize(_ size: TerminalSize) async throws { lock.withLock { sizes.append(size) } }
    func close() async { feed.finish() }
}
