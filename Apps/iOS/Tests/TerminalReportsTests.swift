import XCTest
@testable import LampBoardMobile

/// The view's answers to tmux's questions never reach the session as keys.
final class TerminalReportsTests: XCTestCase {

    private func bytes(_ text: String) -> [UInt8] { Array(text.utf8) }

    /// The exact bytes seen typed into the fake node's prompt.
    func testTheReportsSeenOnTheFakeNodeAreHeldBack() {
        XCTAssertTrue(TerminalReports.isOnlyReports(bytes("\u{1B}[?65;4;1;2;6;21;22;17;28c")))
        XCTAssertTrue(TerminalReports.isOnlyReports(bytes("\u{1B}[>65;20;1c")))
        XCTAssertTrue(TerminalReports.isOnlyReports(bytes("\u{1B}P>|SwiftTerm 1.99.0+v1.99.0:\u{1B}\\")))
        XCTAssertTrue(TerminalReports.isOnlyReports(
            bytes("\u{1B}[?65;4;1;2;6;21;22;17;28c\u{1B}[>65;20;1c\u{1B}P>|SwiftTerm 1.99.0+v1.99.0:\u{1B}\\")))
    }

    /// What the person types always goes through, Esc and arrows included.
    func testWhatThePersonTypesGoesThrough() {
        XCTAssertFalse(TerminalReports.isOnlyReports(bytes("\u{1B}")), "Esc")
        XCTAssertFalse(TerminalReports.isOnlyReports(bytes("\u{1B}[A")), "up")
        XCTAssertFalse(TerminalReports.isOnlyReports(bytes("\u{1B}[Z")), "shift-tab")
        XCTAssertFalse(TerminalReports.isOnlyReports(bytes("1")), "a dialog's first option")
        XCTAssertFalse(TerminalReports.isOnlyReports(bytes("c")))
        XCTAssertFalse(TerminalReports.isOnlyReports(bytes("\r")))
        XCTAssertFalse(TerminalReports.isOnlyReports([]))
        XCTAssertFalse(TerminalReports.isOnlyReports(bytes("\u{1B}[?c")), "no attributes: not a report")
        XCTAssertFalse(TerminalReports.isOnlyReports(bytes("\u{1B}[?1;2c" + "y")), "a report with a key after it")
        XCTAssertFalse(TerminalReports.isOnlyReports(bytes("\u{1B}[200~paste\u{1B}[201~")), "a paste")
    }

    /// The answers the view gives on its own that tmux and Claude Code do read:
    /// sent, but never taken for the person typing (build 8: the OSC 11 answer at
    /// attach went through `typed()` and disarmed an armed Control).
    func testTheViewsOwnAnswersAreRepliesNotTyping() {
        let replies = [
            "\u{1B}]11;rgb:1313/1515/1f1f\u{1B}\\", "\u{1B}]10;rgb:e4e4/e6e6/efef\u{07}", "\u{1B}]4;1;rgb:cdcd/3131/3131\u{1B}\\",
            "\u{1B}[I", "\u{1B}[O", "\u{1B}[24;80R", "\u{1B}[?2004;1$y", "\u{1B}[?0u",
            "\u{1B}P1+r6B63757531=1B4F41\u{1B}\\", "\u{1B}P1$r0m\u{1B}\\",
        ]
        for reply in replies {
            XCTAssertEqual(TerminalReports.kind(of: bytes(reply)), .reply(bytes(reply)), reply.debugDescription)
        }
        // Attributes and a colour in one write: the colour goes, the attributes do not.
        XCTAssertEqual(TerminalReports.kind(of: bytes("\u{1B}[?65;1c\u{1B}]11;rgb:0/0/0\u{07}")),
                       .reply(bytes("\u{1B}]11;rgb:0/0/0\u{07}")))
        XCTAssertEqual(TerminalReports.kind(of: bytes("\u{1B}]11;rgb:0/0/0\u{07}x")), .typed, "a key after it")
        XCTAssertEqual(TerminalReports.kind(of: bytes("\u{1B}]2;title\u{07}")), .typed, "not an answer the view gives")
        XCTAssertEqual(TerminalReports.kind(of: bytes("\u{1B}[1;5A")), .typed, "Control-Up is the person")
    }

    /// An armed Control waits for the person's next key, whatever the view answers meanwhile.
    @MainActor
    func testAnAnswerOfTheViewLeavesControlArmed() {
        let transport = RecordingTransport()
        let session = TerminalSession(transport: transport)
        session.press(.ctrl)
        XCTAssertTrue(session.controlArmed)
        session.typed(bytes("\u{1B}]11;rgb:1313/1515/1f1f\u{1B}\\"))
        session.typed(bytes("\u{1B}[I"))
        XCTAssertTrue(session.controlArmed, "the OSC 11 answer and a focus-in are not the person's key")
        XCTAssertEqual(transport.sent, [bytes("\u{1B}]11;rgb:1313/1515/1f1f\u{1B}\\"), bytes("\u{1B}[I")],
                       "both still reach tmux")
        session.typed([0x03])
        XCTAssertFalse(session.controlArmed, "a key disarms it")
    }

    /// The bite: without the filter, the session would get those bytes as typed.
    @MainActor
    func testTheTerminalSendsNoReportButSendsEsc() {
        let transport = RecordingTransport()
        let session = TerminalSession(transport: transport)
        session.typed(bytes("\u{1B}[?65;4;1;2;6;21;22;17;28c"))
        XCTAssertEqual(transport.sent, [])
        session.typed(bytes("\u{1B}"))
        XCTAssertEqual(transport.sent, [[0x1B]])
    }
}

@MainActor
private final class RecordingTransport: TerminalTransport {
    var onOutput: (([UInt8]) -> Void)?
    var onClose: ((String?) -> Void)?
    var onNotice: ((String?) -> Void)?
    var sentLog: [[UInt8]] { sent }
    var reportsTmuxSize = false
    private(set) var sent: [[UInt8]] = []
    func open(cols: Int, rows: Int) {}
    func send(_ bytes: [UInt8]) { sent.append(bytes) }
    func resize(cols: Int, rows: Int) {}
    func close() {}
}
