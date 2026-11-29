import XCTest
import LampBoardCore
import LampBoardNodeLink
@testable import LampBoardMobile

/// A machine's link that answers each command as the test says, and counts.
final class FakeActionLink: ActionLink, @unchecked Sendable {
    private let lock = NSLock()
    private var _commands: [String] = []
    private var _uploads: [(String, Int)] = []
    /// The answer to a command, by what it contains.
    var answer: (String) throws -> NodeCommandResult

    init(answer: @escaping (String) throws -> NodeCommandResult) { self.answer = answer }

    var commands: [String] { lock.withLock { _commands } }
    var uploads: [(String, Int)] { lock.withLock { _uploads } }

    func runOnce(_ command: String, limit: Int) async throws -> NodeCommandResult {
        lock.withLock { _commands.append(command) }
        return try answer(command)
    }

    private var _repeatable: [String] = []
    /// The commands asked with `run`, which may be asked again on a fresh connection.
    var repeatable: [String] { lock.withLock { _repeatable } }

    func run(_ command: String, limit: Int) async throws -> NodeCommandResult {
        lock.withLock { _commands.append(command); _repeatable.append(command) }
        return try answer(command)
    }

    func upload(_ bytes: [UInt8], toNewFile path: String) async throws {
        lock.withLock { _uploads.append((path, bytes.count)) }
    }
}

private func ok(_ output: String, _ code: Int = 0) -> NodeCommandResult { NodeCommandResult(output: output, exitCode: code) }

@MainActor
final class ActionsTests: XCTestCase {
    let id = "11111111-2222-4333-8444-555555555555"

    func testWhatOnlyReadsMayBeAskedAgainAndWhatActsNever() async throws {
        let link = FakeActionLink { _ in ok("[]") }
        let actions = MachineActions(machineName: "build", link: link)
        _ = try? await actions.run(.browse(path: "/home"))
        XCTAssertEqual(link.repeatable.count, 1, "Browse goes again on a fresh connection when the old one died")
        _ = try? await actions.run(.message(session: id, text: "hi"))
        XCTAssertEqual(link.repeatable.count, 1, "a message is asked once: it must arrive once")
        XCTAssertEqual(link.commands.count, 2)
        XCTAssertFalse(MachineActions.onlyReads(.end(session: id, tmux: nil)))
        XCTAssertFalse(MachineActions.onlyReads(.projects(.attach("/home/dev/x"))))
        XCTAssertTrue(MachineActions.onlyReads(.projects(.list)))
    }

    func machineSession(_ status: LightStatus = .idle, tmux: String? = "api", entrypoint: String? = "cli") -> LightSession {
        var made = session(id, status, project: "/home/dev/work/api", source: "machine-x")
        made.terminalTarget = tmux
        made.entrypoint = entrypoint
        return made
    }

    /// `@name` arrives once (W3): a message is never sent again, even when the
    /// link fails under it — it may have been delivered before the link went.
    func testAMessageIsAskedOnceEvenWhenTheLinkFails() async {
        let link = FakeActionLink { _ in throw NodeLinkError.closed }
        let actions = MachineActions(machineName: "build", link: link)
        do {
            try await actions.message("Example", to: machineSession())
            XCTFail("a failed link is a failure said")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("may have arrived"), "said as maybe sent: \(error.localizedDescription)")
        }
        XCTAssertEqual(link.commands.count, 1, "asked once, never again")
        XCTAssertTrue(link.commands[0].contains("python3 -B -c"), "the Core's box script")
    }

    func testAMessageTheBoxDidNotTakeIsSaidWithItsReason() async {
        let link = FakeActionLink { _ in ok(#"{"ok": false, "reason": "no box for that session there"}"#) }
        do {
            try await MachineActions(machineName: "build", link: link).message("Example", to: machineSession())
            XCTFail("not sent")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("no box for that session there"))
        }
    }

    /// Bypass from the start is the Mac's to turn on (W5): never asked of the machine.
    func testBypassNeverReachesTheMachine() async {
        let link = FakeActionLink { _ in ok("api\n") }
        let actions = MachineActions(machineName: "build", link: link)
        do {
            _ = try await actions.start(folder: "/home/dev/work/api", name: nil, start: .new(sessionId: id, permissions: .bypass))
            XCTFail("refused")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("turned on from the Mac"))
        }
        XCTAssertEqual(link.commands.count, 0, "nothing was sent")
        let name = try? await actions.start(folder: "/home/dev/work/api", name: nil, start: .new(sessionId: id, permissions: .allowBypass))
        XCTAssertEqual(name, "api", "Allow Bypass is asked, and the tmux session's name comes back")
        XCTAssertTrue(link.commands.last?.contains("--allow-dangerously-skip-permissions") == true)
    }

    /// What nobody chose on the phone (D202): the Mac's own mode, Auto where none
    /// is known, and never Bypass, which is picked each time.
    func testAStartBeginsInTheMacsModeAndNeverInBypassUnasked() async {
        let link = FakeActionLink { _ in ok("api\n") }
        var settings: MacNodeSettings?
        let actions = MachineActions(machineName: "build", link: link) { settings }
        XCTAssertEqual(actions.startMode, .auto, "nothing said")
        for (stored, mode) in [("ask", NewSession.Permissions.ask), ("auto", .auto), ("allowBypass", .allowBypass), ("bypass", .auto)] {
            settings = MacNodeSettings(permissionMode: stored)
            XCTAssertEqual(actions.startMode, mode, stored)
        }
        _ = try? await actions.start(folder: "/home/dev/work/api", name: nil, start: .resume(sessionId: id, permissions: actions.startMode))
        XCTAssertTrue(link.commands.last?.contains("--permission-mode auto") == true, "said by name")
    }

    func testAResumeOfAHeldConversationIsSaidAsSuch() async {
        let link = FakeActionLink { _ in ok("lampboard:held\n", 4) }
        do {
            _ = try await MachineActions(machineName: "build", link: link)
                .start(folder: "/home/dev/work/api", name: nil, start: .resume(sessionId: id))
            XCTFail("held")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("running on build now"), error.localizedDescription)
        }
    }

    func testEndSaysWhatHappenedAndARefusalIsNotAnEnd() async throws {
        let ended = MachineActions(machineName: "build", link: FakeActionLink { _ in ok("ended\n") })
        let said = try await ended.end(machineSession())
        XCTAssertTrue(said.contains("“api”"), said)
        let reused = MachineActions(machineName: "build", link: FakeActionLink { _ in ok("not-it\n") })
        do {
            _ = try await reused.end(machineSession())
            XCTFail("a reused pid is not ended")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Nothing was ended"))
        }
    }

    /// The Move: a look for the process, the Move under its lock, the take-up in
    /// tmux, the lock let go — in that order; a lock held elsewhere stops it.
    func testAMoveLooksEndsTakesUpAndLetsGo() async throws {
        let look = """
        {"sessions": [{"pid": 4242, "procStart": "123456", "sessionId": "\(id)", "cwd": "/home/dev/work/site",
          "entrypoint": "claude-vscode", "status": "idle", "activityEpoch": 0, "contextTail": ""}], "windows": []}

        \(V1ProbeReading.separator)
        \(V1ProbeReading.noTmux)
        """
        var order: [String] = []
        let link = FakeActionLink { command in
            if command.contains(V1ProbeReading.separator) { order.append("look"); return ok(look) }
            if command.contains("signal.SIGTERM") { order.append("move"); return ok("ended\n") }
            if command.contains("--resume") { order.append("resume"); return ok("site\n") }
            if command.contains("rmdir") { order.append("unlock"); return ok("") }
            return ok("")
        }
        let tmux = try await MachineActions(machineName: "build", link: link)
            .move(machineSession(tmux: nil, entrypoint: "claude-vscode"), name: "site")
        XCTAssertEqual(tmux, "site")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(order, ["look", "move", "resume", "unlock"])

        let locked = FakeActionLink { command in
            command.contains(V1ProbeReading.separator) ? ok(look) : ok("locked\n")
        }
        do {
            _ = try await MachineActions(machineName: "build", link: locked)
                .move(machineSession(tmux: nil, entrypoint: "claude-vscode"), name: "site")
            XCTFail("a second Move is refused")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Another device is moving"))
        }
        XCTAssertFalse(locked.commands.contains { $0.contains("--resume") }, "nothing taken up")
    }

    /// An attachment: the folder made there, a new name in it, the bytes by SFTP,
    /// the citation Claude Code's Read takes (H1.2-9).
    func testAnAttachmentGoesIntoTheProjectsFolderUnderANewName() async throws {
        let link = FakeActionLink { _ in ok("/home/dev/work/api/.lampboard/allegati\nnote.txt\n") }
        let citation = try await MachineActions(machineName: "build", link: link)
            .attach(Array("hello".utf8), named: "note.txt", into: "/home/dev/work/api")
        XCTAssertEqual(link.uploads.map(\.0), ["/home/dev/work/api/.lampboard/allegati/note-2.txt"], "never over the one there")
        XCTAssertEqual(citation, "@.lampboard/allegati/note-2.txt")
    }

    func testAFileTooLargeIsNotCopied() async {
        let link = FakeActionLink { _ in ok("/x/.lampboard/allegati\n") }
        do {
            _ = try await MachineActions(machineName: "build", link: link)
                .attach([UInt8](repeating: 0, count: MachineActions.mostAttached + 1), named: "big.bin", into: "/x")
            XCTFail("refused")
        } catch {}
        XCTAssertEqual(link.commands.count, 0)
        XCTAssertEqual(link.uploads.count, 0)
    }

    /// The low-power choices go to the machine as `cmd`, one per session of the
    /// row: the row is a project on the phone, a session in `lampd`.
    func testAChoiceAboutARowGoesToEachOfItsSessions() {
        let identity = V1SourceIdentity(kind: .node, name: "build")
        func v1(_ id: String, _ path: String) -> V1Row {
            V1Row(session: SessionSnapshot(id: id, status: "idle", workspace: (path as NSString).lastPathComponent, path: path,
                                           updatedAt: t0, statusSince: t0), source: identity)
        }
        let rows = [v1("a1", "/w/api"), v1("a2", "/w/api"), v1("b1", "/w/web")]
        let renamed = MachineSource.commands(.rename(projectKey: "src:/w/api", name: "Payments"), rows: rows, sourceId: "src")
        XCTAssertEqual(renamed.map(\.session), ["a1", "a2"])
        XCTAssertEqual(renamed.map(\.name), ["Payments", "Payments"])
        XCTAssertEqual(MachineSource.commands(.hide(projectKey: "src:/w/web", hidden: true), rows: rows, sourceId: "src")
                        .map(\.action), [.hide])
        XCTAssertEqual(MachineSource.commands(.dismiss(projectKey: "src:/w/web"), rows: rows, sourceId: "src").map(\.session), ["b1"])
        let order = MachineSource.commands(.order(["src:/w/web", "src:/w/api"]), rows: rows, sourceId: "src")
        XCTAssertEqual(order.first?.ids, ["b1", "a1", "a2"])
        XCTAssertEqual(MachineSource.commands(.rename(projectKey: "src:/w/api", name: nil), rows: rows, sourceId: "src").first?.name,
                       "", "the folder's name again: an empty name")
        XCTAssertTrue(MachineSource.commands(.order(["other:/w/api"]), rows: rows, sourceId: "src").isEmpty)
    }

    /// A background session opens with `claude attach`; a session with neither tmux
    /// nor a job still says why there is nothing to open.
    func testABackgroundSessionHasATerminal() {
        var background = session("bg", .working, project: "/w/batch", source: "m")
        background.jobId = "1bd0d072"
        XCTAssertEqual(MachineSource.terminalAvailability(for: background, machine: .available), .available)
        let plain = session("p", .working, project: "/w/x", source: "m")
        XCTAssertEqual(MachineSource.terminalAvailability(for: plain, machine: .available), .notInTmux)
    }

    /// The row's menu on a machine that acts: the Mac's own entries (Move for a
    /// VS Code conversation, a new session in the folder, End), and the phone's.
    func testTheRowMenuOnAMachineThatActs() {
        var editor = session("e", .idle, project: "/w/site", source: "m")
        editor.entrypoint = MoveHere.editorEntrypoint
        let acting = RowMenu.of(row([editor]), muted: false, calm: false, focused: false, canMoveUp: false, canMoveDown: false,
                                acting: RowMenu.Acting(canDismiss: true))
        XCTAssertEqual(acting.open, [.open, .moveHere, .startHere, .endSession])
        XCTAssertEqual(Array(acting.more.suffix(4)), [.files, .message, .mention, .dismiss])
        let demo = RowMenu.of(row([editor]), muted: false, calm: false, focused: false, canMoveUp: false, canMoveDown: false)
        XCTAssertEqual(demo.open, [.open], "the demo takes no actions")
        let terminal = RowMenu.of(row([session("t", .idle, project: "/w/api", source: "m")]), muted: false, calm: false,
                                  focused: false, canMoveUp: false, canMoveDown: false, acting: RowMenu.Acting(canDismiss: false))
        XCTAssertFalse(terminal.open.contains(.moveHere), "a terminal's session does not move")
        XCTAssertFalse(terminal.more.contains(.dismiss), "where nothing keeps it, a row is not taken off")
    }

    /// A conversation's line has that conversation's menu (D193): what acts on the
    /// project is the project's.
    func testAConversationsOwnMenu() {
        var editor = session("e", .idle, project: "/w/site", source: "m")
        editor.entrypoint = MoveHere.editorEntrypoint
        let menu = RowMenu.ofConversation(editor, acting: RowMenu.Acting(canDismiss: false))
        XCTAssertEqual(menu.open, [.open, .moveHere, .endSession])
        XCTAssertEqual(menu.more, [.openWithoutMarkingRead, .markUnread, .files, .message, .mention])
        XCTAssertTrue(menu.main.isEmpty && menu.quiet.isEmpty, "its name, its place and its quiet are kept by project on the phone")
        let demo = RowMenu.ofConversation(session("t", .working, project: "/w/api", source: "m"), acting: nil)
        XCTAssertEqual(demo.open, [.open], "the demo takes no actions")
        XCTAssertEqual(demo.more, [.openWithoutMarkingRead])
        let silent = RowMenu.ofConversation(editor, acting: RowMenu.Acting(canDismiss: false, sendsMessages: false))
        XCTAssertFalse(silent.more.contains(.message), "Send messages is off where the Mac keeps it")
    }

    func testAnAtNameInTheSearchFindsTheSessionAndWhatToSay() {
        let rows = [row([session("a", .idle, project: "/w/api", source: "m", title: "Payments")]),
                    row([session("c", .idle, project: "/w/old", source: "m", title: "Payments old")]),
                    row([session("b", .idle, project: "/w/web", source: "m")])]
        let found = LightsSearch.mention(rows, query: "@payments ship it")
        XCTAssertEqual(found?.sessions.map(\.id), ["a"], "the one called exactly so, as the Mac's bar")
        XCTAssertEqual(LightsSearch.mention(rows, query: "@pay ship it")?.sessions.map(\.id), ["a", "c"], "a part finds all")
        XCTAssertEqual(found?.message, "ship it")
        XCTAssertNil(LightsSearch.mention(rows, query: "@payments"), "a name alone says nothing to send")
        XCTAssertNil(LightsSearch.mention(rows, query: "payments"))
    }

    /// «Mention in…» puts the reference into the other terminal once (H1.6-7).
    func testAMentionWaitsForItsTerminalAndIsHandedOverOnce() {
        let store = LightsStore(defaults: UserDefaults(suiteName: "actions-\(UUID())")!, launch: LaunchOptions())
        store.queuePaste(SessionMention.text(name: "api", sessionId: id), into: "other")
        XCTAssertEqual(store.takePaste(for: "other"), "[session «api» 11111111] ")
        XCTAssertNil(store.takePaste(for: "other"), "once")
    }
}
