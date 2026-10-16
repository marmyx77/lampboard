import XCTest
import LampBoardCore
@testable import LampBoardMobile

/// A `V1Row` of the Core as the phone's row: what the source says, and nothing it does not.
final class V1RowMappingTests: XCTestCase {

    private let identity = V1SourceIdentity(kind: .node, name: "build")

    private func snapshot(_ status: String, ask: String? = nil, failure: String? = nil, tokens: Int? = nil,
                          model: String? = nil, window: Int? = nil, confidence: String? = nil,
                          waitingOn: [String] = [], entrypoint: String? = nil, origin: String = "terminal") -> SessionSnapshot {
        SessionSnapshot(id: "s-1", status: status, workspace: "api", path: "/home/dev/api",
                        updatedAt: t0.addingTimeInterval(-30), statusSince: t0.addingTimeInterval(-60),
                        activeSubagents: 2, pendingAsk: ask, waitingOn: waitingOn, contextTokens: tokens,
                        contextWindow: window, contextModel: model, contextConfidence: confidence,
                        failureReason: failure, lastMessage: "Done: 3 files", entrypoint: entrypoint,
                        origin: origin, title: "fix the build", unreadAnswers: 3, label: "api")
    }

    func testARowFromASourceThatHearsTheSession() {
        let row = V1Row(session: snapshot("awaiting", ask: "Bash: rm -rf build", tokens: 64_000, model: "claude-opus-5-5",
                                          window: 100_000, confidence: "exact", entrypoint: "cli"),
                        source: identity,
                        extras: V1RowExtras(cacheMinutes: 4, fileConflict: "src/a.ts", terminal: "tmux:api",
                                            permissionMode: "default"))
        let session = LightSession(row: row, sourceId: "machine-1")
        XCTAssertEqual(session.id, "s-1")
        XCTAssertEqual(session.sourceId, "machine-1", "the pairing's id, never the host")
        XCTAssertEqual(session.project, "/home/dev/api")
        XCTAssertEqual(session.projectKey, "machine-1:/home/dev/api")
        XCTAssertEqual(session.status, .awaiting)
        XCTAssertEqual(session.pendingAsk, "Bash: rm -rf build")
        XCTAssertEqual(session.context?.percent, 64)
        XCTAssertEqual(session.context?.modelInitial, "O")
        XCTAssertEqual(session.terminalTarget, "api")
        XCTAssertEqual(session.surface, "terminal")
        XCTAssertEqual(session.cacheMinutes, 4)
        XCTAssertEqual(session.fileConflict, "src/a.ts")
        XCTAssertEqual(session.unreadAnswers, 3)
        XCTAssertEqual(session.activeSubagents, 2)
        XCTAssertNil(session.stateBasis)
        XCTAssertNil(session.failureReason, "a reason only on a row that failed")
    }

    func testARowReadFromTheSessionsFile() {
        let row = V1Row(session: snapshot("idle"), source: identity,
                        extras: V1RowExtras(hostReachable: true, terminal: "tmux:web", stateBasis: .sessionFile))
        let session = LightSession(row: row, sourceId: "machine-1")
        XCTAssertEqual(session.stateBasis, .sessionFile)
        XCTAssertEqual(session.status, .idle)
        let drawn = LightRow(id: session.projectKey, sessions: [session])
        XCTAssertEqual(drawn.lampStyle(now: t0), .hollow, "base data, not heard: the Mac's hollow lamp")
        XCTAssertEqual(RowText.activity(for: drawn, now: t0), RowText.idleFromFile,
                       "idle from a file is never passed off as calm")
        XCTAssertTrue(RowText.card(for: drawn, machine: "build", now: t0).contains { $0.hasPrefix("Read from the session's own file") })
        XCTAssertTrue(RowText.accessibilitySentence(for: drawn, machine: "build", now: t0).contains("would not show"))
    }

    func testWhatTheSourceDoesNotSayStaysUnsaid() {
        let failed = LightSession(row: V1Row(session: snapshot("failed", failure: "rate_limit"), source: identity),
                                  sourceId: "m")
        XCTAssertEqual(failed.failureReason, .rateLimit)
        XCTAssertNil(failed.context, "no count, no ring")
        XCTAssertNil(failed.terminalTarget, "no tmux, no terminal")

        let odd = LightSession(row: V1Row(session: snapshot("something-new", failure: "rate_limit"), source: identity),
                               sourceId: "m")
        XCTAssertEqual(odd.status, .idle, "a state from a newer source reads as resting, not as a crash")
        XCTAssertNil(odd.failureReason)

        XCTAssertNil(LightSession.tmuxSession("tmux:a:b"), "a name tmux would rewrite is not attached to")
        XCTAssertNil(LightSession.tmuxSession("screen:api"))
        XCTAssertEqual(LightSession.tmuxSession("tmux:api"), "api")
    }

    func testListenersAndBackground() {
        let paused = LightSession(row: V1Row(session: snapshot("waiting", waitingOn: ["shell", "monitor", "monitor"],
                                                                origin: "background"), source: identity),
                                  sourceId: "m")
        XCTAssertEqual(paused.listeners, 2, "monitors only listen")
        XCTAssertEqual(paused.surface, "background")
        XCTAssertEqual(paused.waitingOn, ["shell", "monitor", "monitor"])
    }

    /// The row's menu is the Mac's (`Menus.row`), kept to what a phone does.
    func testTheMenuComesFromTheCore() {
        let amber = LightRow(id: "m:/a", sessions: [session("a", .awaiting, project: "/a", source: "m")])
        let menu = RowMenu.of(amber, muted: false, calm: false, focused: false, canMoveUp: false, canMoveDown: true)
        XCTAssertEqual(menu.open, [.open])
        XCTAssertEqual(menu.main, [.rename(folder: nil), .hide])
        XCTAssertEqual(menu.quiet, [.dontAlert(on: false), .dontBlink(on: false), .focus(on: false)])
        XCTAssertEqual(menu.more, [.openWithoutMarkingRead, .moveDown])
    }
}

/// The headline never claims what a row read from a file cannot know.
final class UnheardSummaryTests: XCTestCase {
    func testNothingSeenWaitingIsNotNothingNeedsYou() {
        var fromFile = session("f", .idle, project: "/a", source: "m")
        fromFile.stateBasis = .sessionFile
        let heard = session("h", .idle, project: "/b", source: "n")
        XCTAssertEqual(WaitingSummary.of([heard]).headline, "Nothing needs you")
        let summary = WaitingSummary.of([heard, fromFile])
        XCTAssertEqual(summary.headline, "Nothing seen waiting")
        XCTAssertEqual(summary.detail, "1 read from session files, where a question would not show")
    }
}
