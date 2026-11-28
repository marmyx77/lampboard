import XCTest
import UIKit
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

    /// On an iPhone at the default text size, the second line of an idle row read from its
    /// file is whole: «@Studio · idle by its file · an answer to read would not sh…» was cut
    /// on an iPhone 15 Pro Max (17/10). Measured at 393 points (an iPhone 15 or 16) with the
    /// column's own fonts and margins; the old line did not fit even the Pro Max's 430.
    func testTheIdleLineFromAFileFitsOnAPhone() {
        let m = RowMetrics(scale: RowMetrics.phone)
        let width = 393 - 16 - 2 * m.horizontalPadding - m.dot - m.dotToRing - m.ring - m.spacing
        func rounded(_ weight: UIFont.Weight) -> UIFont {
            let font = UIFont.systemFont(ofSize: m.activity, weight: weight)
            return font.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: m.activity) } ?? font
        }
        func measured(_ activity: String) -> CGFloat {
            let line = NSMutableAttributedString(string: "@" + RowText.machineShort("Studio"),
                                                 attributes: [.font: rounded(.semibold)])
            line.append(NSAttributedString(string: " · " + activity, attributes: [.font: rounded(.regular)]))
            return ceil(line.size().width)
        }
        XCTAssertLessThanOrEqual(measured(RowText.idleFromFile), width, RowText.idleFromFile)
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
        XCTAssertEqual(summary.detail, "1 read from session files, where an answer to read would not show")
    }

    // MARK: - The time of a row read over ssh

    /// Reported from the first build on an iPhone: the Mac showed sixteen sessions
    /// resting for over twelve hours, the phone showed them «13m», «27m», and three
    /// in Resting. The probe's file dates move with every conversation in a folder;
    /// when a session last spoke is in its own tail, and that is the Mac's time.
    func testASessionQuietForHalfADayRestsAsOnTheMacAndSaysTheMacsTime() throws {
        let iso = ISO8601DateFormatter()
        func record(_ id: String, cwd: String, spoke: Date) -> [String: Any] {
            let tail = #"{"type": "assistant", "timestamp": "\#(iso.string(from: spoke))"}"# + "\n" + #"{"type": "last-prompt", "timestamp": null}"#
            return ["pid": 10, "sessionId": id, "cwd": cwd, "entrypoint": "cli", "kind": "interactive", "status": "idle",
                    "activityEpoch": t0.addingTimeInterval(-60).timeIntervalSince1970, "contextTail": tail,
                    "tmux": ["session": "api", "window": 0, "pane": 0, "launch": ""]]
        }
        let answer = ["sessions": [record("quiet", cwd: "/home/dev/api", spoke: t0.addingTimeInterval(-14 * 3_600)),
                                   record("recent", cwd: "/home/dev/web", spoke: t0.addingTimeInterval(-20 * 60))],
                      "windows": [] as [Any]] as [String: Any]
        let report = try RemoteSessionsDecoder.report(from: JSONSerialization.data(withJSONObject: answer), host: "build", at: t0)
        let sessions = V1ProbeSource.rows(from: report, identity: V1SourceIdentity(kind: .node, name: "build"), at: t0).map { LightSession(row: $0, sourceId: "machine-1") }
        let rendering = LightLayout.render(sessions, options: LayoutOptions(), now: t0)

        XCTAssertEqual(rendering.resting?.rows.map(\.primary.id), ["quiet"], "half a day quiet folds, as on the Mac")
        XCTAssertEqual(rendering.rows.map(\.primary.id), ["recent"])
        XCTAssertEqual(rendering.resting.map { RowText.timeLabel(for: $0.rows[0], now: t0) }, "14h", "the Mac's time, not the folder's")
        XCTAssertEqual(rendering.rows.first.map { RowText.timeLabel(for: $0, now: t0) }, "20m")
    }

    /// Reported from builds 1 and 2: a session blue on the Mac, its turn ended and
    /// its agents at work, was yellow on the phone (build 1: Claude Code's file
    /// still said busy) and then neutral (build 2 read the turn and threw the
    /// answer away). Busy in the file with the turn closed is background work
    /// registered: blue, paused, as the Mac draws it, and a tap opens its terminal.
    @MainActor
    func testBusyInTheFileWithItsTurnEndedIsABlueRowAsOnTheMac() throws {
        let tail = #"{"type": "assistant", "timestamp": "2026-10-16T06:49:04Z", "message": {"model": "claude-opus-5-5", "stop_reason": "end_turn", "usage": {"input_tokens": 1}}}"#
            + "\n" + #"{"type": "system", "subtype": "turn_duration", "timestamp": "2026-10-16T06:49:04Z"}"#
            + "\n" + #"{"type": "queue-operation", "timestamp": "2026-10-16T06:51:03Z"}"#
        let record: [String: Any] = ["pid": 10, "sessionId": "coordinator", "cwd": "/home/dev/api", "entrypoint": "cli",
                                     "kind": "interactive", "status": "busy", "activityEpoch": 1, "contextTail": tail,
                                     "tmux": ["session": "api", "window": 0, "pane": 0, "launch": ""]]
        let data = try JSONSerialization.data(withJSONObject: ["sessions": [record], "windows": [] as [Any]])
        let report = try RemoteSessionsDecoder.report(from: data, host: "build", at: t0)
        let session = try XCTUnwrap(V1ProbeSource.rows(from: report, identity: V1SourceIdentity(kind: .node, name: "build"), at: t0)
            .map { LightSession(row: $0, sourceId: "machine-1") }.first)
        XCTAssertEqual(session.status, .waiting, "blue, as on the Mac: never yellow, never resting")
        XCTAssertEqual(LightPalette.lamp(session.status), RGBA(red: 0.42, green: 0.66, blue: 0.98), "the Mac's soft blue")
        let row = LightRow(id: session.projectKey, sessions: [session])
        XCTAssertEqual(RowText.activity(for: row, now: t0), LightStatus.waiting.label, "the Mac's word for it: paused")
        XCTAssertTrue(RowText.accessibilitySentence(for: row, machine: "build", now: t0).contains(", paused,"))
        let terminal = MachineSource.terminalAvailability(for: session, machine: .available)
        XCTAssertEqual(TapRoute.action(for: row, terminal: terminal), .open(.terminal("coordinator")),
                       "a paused session in tmux opens its terminal, as a working one does")
    }

    /// A row made the way the probe makes it: Claude Code's file word and a tail.
    private func probed(_ status: String, tail: String) throws -> LightSession {
        let record: [String: Any] = ["pid": 10, "sessionId": "coordinator", "cwd": "/home/dev/api", "entrypoint": "cli",
                                     "kind": "interactive", "status": status, "activityEpoch": 1, "contextTail": tail,
                                     "tmux": ["session": "api", "window": 0, "pane": 0, "launch": ""]]
        let data = try JSONSerialization.data(withJSONObject: ["sessions": [record], "windows": [] as [Any]])
        let report = try RemoteSessionsDecoder.report(from: data, host: "build", at: t0)
        return try XCTUnwrap(V1ProbeSource.rows(from: report, identity: V1SourceIdentity(kind: .node, name: "build"), at: t0)
            .map { LightSession(row: $0, sourceId: "machine-1") }.first)
    }

    /// Measured with build 3: a session whose turn ended with only a background shell
    /// running read `shell` in Claude Code's file for five minutes; blue on the Mac,
    /// it was resting on the phone, which knew only `busy`.
    @MainActor
    func testShellInTheFileIsABlueRowAsOnTheMac() throws {
        let ended = #"{"type": "assistant", "timestamp": "2026-10-16T09:46:20Z", "message": {"model": "claude-opus-5-5", "stop_reason": "end_turn", "usage": {"input_tokens": 1}}}"#
            + "\n" + #"{"type": "system", "subtype": "turn_duration", "timestamp": "2026-10-16T09:46:21Z"}"#
        let session = try probed("shell", tail: ended)
        XCTAssertEqual(session.status, .waiting, "a background shell after the turn: blue, never resting")
        XCTAssertEqual(LightPalette.lamp(session.status), RGBA(red: 0.42, green: 0.66, blue: 0.98), "the Mac's soft blue")
        let row = LightRow(id: session.projectKey, sessions: [session])
        XCTAssertEqual(RowText.activity(for: row, now: t0), LightStatus.waiting.label, "paused, as the Mac says it")
        XCTAssertEqual(TapRoute.action(for: row, terminal: MachineSource.terminalAvailability(for: session, machine: .available)),
                       .open(.terminal("coordinator")), "a tap opens its terminal")
    }

    /// `waiting` in Claude Code's file: something waits for the person (a permission
    /// prompt, a question, a dialog). The row is amber, says it was read from the file,
    /// carries no question, and a tap opens the terminal where the person answers.
    @MainActor
    func testWaitingInTheFileIsAnAmberRowThatOpensItsTerminalAndAsksNothingItCannotShow() throws {
        let onTool = #"{"type": "assistant", "timestamp": "2026-10-16T09:50:20Z", "message": {"model": "claude-opus-5-5", "stop_reason": "tool_use", "usage": {"input_tokens": 1}}}"#
        let session = try probed("waiting", tail: onTool)
        XCTAssertEqual(session.status, .awaiting, "something waits for the person: amber")
        XCTAssertEqual(LightPalette.lamp(session.status), RGBA(red: 1.00, green: 0.45, blue: 0.10), "the Mac's amber")
        XCTAssertNil(session.pendingAsk, "the file says one waits, never the question")
        XCTAssertEqual(session.stateBasis, .sessionFile)
        let row = LightRow(id: session.projectKey, sessions: [session])
        XCTAssertEqual(RowText.activity(for: row, now: t0), RowText.awaitingFromFile, "how to answer it: the lamp says it needs you")
        XCTAssertEqual(RowText.ask(for: session), RowText.awaitingFromFile, "the jump bar and the card say the same")
        let sentence = RowText.accessibilitySentence(for: row, machine: "build", now: t0)
        XCTAssertTrue(sentence.contains(", needs you, open it to answer"), sentence)
        XCTAssertFalse(sentence.contains("a question for you"), "amber shows from the file now: \(sentence)")
        XCTAssertFalse(RowText.card(for: row, machine: "build", now: t0).contains { $0.contains("a question waiting for you") },
                       "nor does the card deny it")
        XCTAssertEqual(TapRoute.action(for: row, terminal: MachineSource.terminalAvailability(for: session, machine: .available)),
                       .open(.terminal("coordinator")), "a tap opens its terminal, where the person answers")
    }
}
