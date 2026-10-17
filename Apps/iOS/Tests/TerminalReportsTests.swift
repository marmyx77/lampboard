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
