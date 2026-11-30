import Foundation
import LampBoardCore
import LampBoardNodeLink

/// What the actions need of a machine's link: a command run once, a new file.
/// `MachineLink` in the app, a fake in the unit tests.
protocol ActionLink: Sendable {
    func runOnce(_ command: String, limit: Int) async throws -> NodeCommandResult
    /// A command that only reads: tried once more on a fresh connection when
    /// the one under it had died (the phone moved from the tailnet to home).
    func run(_ command: String, limit: Int) async throws -> NodeCommandResult
    func upload(_ bytes: [UInt8], toNewFile path: String) async throws
}

extension MachineLink: ActionLink {}

/// An action that did not happen, in words for the person.
struct ActionFailure: LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Why something said on an item did not happen, and whether it may have (D203):
/// only what is known not to have happened is ever offered to be sent again as new.
struct ItemFailure: LocalizedError, Equatable {
    enum Kind: Equatable {
        /// The machine's own answer: no.
        case refused
        /// It never left: no link, no Face ID.
        case notSent
        /// The link went while it left: it may have arrived.
        case unknown
    }
    let kind: Kind
    let message: String
    init(_ kind: Kind, _ message: String) {
        self.kind = kind
        self.message = message
    }
    var errorDescription: String? { message }
}

/// A machine's actions (W3, D179), asked with the phone's action key: each
/// command is the Core's (`NodeAction`), run once, its answer read by the Core.
/// Nothing here builds a command or decides what an answer means: the app says
/// it, and draws it.
@MainActor
final class MachineActions {
    let machineName: String
    private let link: ActionLink
    /// A Mac (W5, §2.6): the action goes as its name and arguments
    /// (`MacRequest.action`) and the Mac builds the command from the same
    /// `NodeAction`; no command string of the phone's reaches it.
    let isMac: Bool
    /// The Mac's settings for this source (`hello.settings`): Bypass from the
    /// start, *Send messages*. Read when asked, so a change on the Mac counts.
    private let settings: @MainActor () -> MacNodeSettings?
    /// Told when a Mac refused because its switch is off (Q17).
    var onMacOff: (@MainActor () -> Void)?

    init(machineName: String, link: ActionLink, isMac: Bool = false,
         settings: @escaping @MainActor () -> MacNodeSettings? = { nil }) {
        self.machineName = machineName
        self.link = link
        self.isMac = isMac
        self.settings = settings
    }

    /// Whether a session may start in Bypass here: only where the Mac's own mode
    /// is Bypass, as it wrote it (W5); unwritten is off, as before W5.
    var bypassAllowed: Bool { settings()?.bypassAllowed ?? false }

    /// The mode a session started from the phone begins in when nobody chose
    /// one here (D202): the Mac's own, Auto where it is not known.
    var startMode: NewSession.Permissions { (settings() ?? MacNodeSettings()).startMode }

    /// Whether `@name` and «Mention in…» are offered: off only where the Mac
    /// turned *Send messages* off; a source that says nothing keeps W3's way.
    var sendsMessages: Bool { settings()?.sendMessages ?? true }

    // MARK: - Running

    /// The command of `action`, run once. A refusal of the Core (an argument that
    /// is not one, Bypass while it is off) never reaches the machine.
    func run(_ action: NodeAction) async throws -> NodeCommandResult {
        var command: String
        switch action.command(bypassAllowed: bypassAllowed) {
        case .success(let built): command = built
        case .failure(.bypassOff):
            throw ActionFailure("Starting in Bypass is turned on from the Mac: LampBoard › Settings, the permission mode of new sessions. Until then, start in Auto or Ask.")
        case .failure(.invalid(let why)):
            throw ActionFailure("LampBoard cannot ask that of \(machineName): \(why).")
        }
        if isMac {
            guard let line = MacRequest.action(action).line else {
                throw ActionFailure("\(machineName) does not take that from a phone.")
            }
            command = line
        }
        if case .message = action, !sendsMessages {
            throw ActionFailure("Sending messages to sessions is turned off on the Mac: LampBoard › Settings › Send messages.")
        }
        do {
            // 18/10: Browse after the phone came home failed on the connection
            // opened on the tailnet, dead since; an action that only reads is
            // asked again on a fresh one, one that does something never is.
            if Self.onlyReads(action) { return try await link.run(command, limit: 8 << 20) }
            return try await link.runOnce(command, limit: 8 << 20)
        } catch let failure as ActionFailure {
            throw failure
        } catch {
            if isMac, Self.isMacSwitchOff(error) {
                onMacOff?()
                throw ActionFailure(TerminalAvailability.offOnThisMac.explanation ?? "Terminal and actions are off on this Mac.")
            }
            throw ActionFailure(Self.words(error, machine: machineName))
        }
    }

    /// Whether asking twice changes nothing: a look, a listing, a file read. A
    /// start, an end, a Move, a message or a change of the projects is asked
    /// once, even when the link went under it (W3: `@name` arrives once).
    static func onlyReads(_ action: NodeAction) -> Bool {
        switch action {
        case .browse, .conversations, .files, .read, .gitStatus, .look, .projects(.list), .agents: return true
        case .team(let ask): return ask.isRead
        case .start, .end, .move, .moveDone, .attachments, .message, .projects, .item, .pictureFolder, .pictureKeep: return false
        }
    }

    /// A Mac's server refusing a channel the key may otherwise open: the switch
    /// of Q17 is off (`MacPolicy`: the action key gets `v1` only).
    static func isMacSwitchOff(_ error: Error) -> Bool {
        guard case NodeLinkError.refused(let what) = error else { return false }
        return what.contains("refused the terminal") || what.contains("refused the command") || what.contains("refused the channel")
    }

    // MARK: - Sessions

    /// A new conversation, or a past one taken up, in tmux in `folder`: the tmux
    /// session's name, which a terminal attaches to.
    func start(folder: String, name: String?, start: NewSession.Start) async throws -> String {
        let base = name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? (folder as NSString).lastPathComponent
        let tmux = NewSession.tmuxName(for: "/" + base, taken: [])
        let result = try await run(.start(folder: folder, name: tmux, launch: NewSession.newLaunchTag(), start: start))
        switch NodeAction.started(output: result.output, exitCode: result.exitCode) {
        case .started(let session): return session
        case .held:
            throw ActionFailure("This conversation is running on \(machineName) now: open it from its row. Taking it up a second time would give it two writers.")
        case .failed(let why):
            throw ActionFailure("\(machineName) did not start it: \(why)")
        }
    }

    /// «End session…»: the words to say afterwards.
    func end(_ session: LightSession) async throws -> String {
        let result = try await run(.end(session: session.id, tmux: session.terminalTarget))
        switch RemoteEnd.outcome(result.output) {
        case .ended?:
            return session.terminalTarget.map { "Ended: its tmux session “\($0)” on \(machineName) closed." } ?? "Ended on \(machineName)."
        case .notIt?:
            throw ActionFailure("Nothing was ended: on \(machineName) no process holds this conversation as its file says, or its process id now belongs to another program.")
        case .stillRunning?:
            throw ActionFailure("Asked to end, it is still running on \(machineName) after ten seconds.")
        case nil:
            throw ActionFailure("\(machineName) did not say whether it ended.")
        }
    }

    /// «Move to LampBoard…» (L.H3, H1.5-3): the editor's process found by a look,
    /// ended under the lock, the conversation taken up in tmux, the lock let go.
    /// The tmux session it goes on in.
    func move(_ session: LightSession, name: String?) async throws -> String {
        let look = try await run(.look)
        guard let reading = V1ProbeReading.parse(look.output, host: machineName, at: Date()),
              let record = reading.report.sessions.first(where: {
                  $0.sessionId == session.id && $0.entrypoint == MoveHere.editorEntrypoint
              }),
              let start = record.procStart else {
            throw ActionFailure("Nothing to move: LampBoard cannot find the VS Code process of this conversation on \(machineName), or cannot be sure it is the same one.")
        }
        let ended = try await run(.move(session: session.id, pid: Int32(record.pid), procStart: start))
        switch RemoteMove.outcome(ended.output) {
        case .ended?:
            break
        case .locked?:
            throw ActionFailure("Another device is moving this conversation on \(machineName) now. Nothing was moved.")
        case .notIt?:
            throw ActionFailure("The VS Code process on \(machineName) had already ended, or is another one now. Nothing was moved.")
        case .stillRunning?:
            throw ActionFailure("The VS Code process on \(machineName) is still running after ten seconds. Nothing was started, so the conversation has one writer.")
        case nil:
            throw ActionFailure("\(machineName) did not say whether the VS Code process ended. Look for the conversation before resuming it anywhere.")
        }
        defer { Task { _ = try? await self.run(.moveDone(session: session.id)) } }
        do {
            return try await self.start(folder: record.cwd, name: name, start: .resume(sessionId: session.id, permissions: startMode))
        } catch let failure as ActionFailure {
            throw ActionFailure("The VS Code process ended, but the conversation did not start again: \(failure.message) "
                                + "To go on in a terminal: \(MoveHere.fallback(sessionId: session.id, folder: record.cwd))")
        }
    }

    /// `@name message` (H1.6-4): into the conversation's box there, once.
    func message(_ text: String, to session: LightSession) async throws {
        let result: NodeCommandResult
        do {
            result = try await run(.message(session: session.id, text: text))
        } catch let failure as ActionFailure where failure.message.contains("did not answer") || failure.message.contains("closed") {
            // Cut off after it was asked: it may have arrived, and a second one would be read twice.
            throw ActionFailure("The connection to \(machineName) was cut while sending: the message may have arrived. "
                                + "Look in \(session.displayName)'s conversation before sending it again.")
        }
        if let why = NodeAction.notSent(result.output) {
            throw ActionFailure("Not sent to \(session.displayName): \(why).")
        }
    }

    // MARK: - Projects and folders

    /// The connection looked at, and Face ID asked if it has to be, while the person
    /// is there (D203): what leaves six seconds later goes on a link known to be up.
    func prepare() async throws {
        guard !isMac else { throw ItemFailure(.notSent, "\(machineName) keeps no Inbox") }
        do {
            _ = try await link.run("true", limit: 1024)
        } catch {
            throw ItemFailure(.notSent, Self.words(error, machine: machineName))
        }
    }

    /// What the person did to an item of the machine's Registro (D191), asked once.
    /// What is thrown says whether it may have happened all the same (`ItemFailure`).
    func item(_ action: RegistroAction) async throws {
        let command: String
        switch NodeAction.item(action).command(bypassAllowed: false) {
        case .success(let built): command = built
        case .failure(.invalid(let why)): throw ItemFailure(.refused, why)
        case .failure(.bypassOff): throw ItemFailure(.refused, "not an item's action")
        }
        let result: NodeCommandResult
        do {
            result = try await link.runOnce(command, limit: 1 << 20)
        } catch {
            let went = MachineLink.isLinkFailure(error)
            throw ItemFailure(went ? .unknown : .notSent, Self.words(error, machine: machineName))
        }
        guard result.exitCode == 0 else { throw ItemFailure(.refused, Self.refusal(result.output)) }
    }

    /// A team page's ask, by the action key: its answer, or why there is none.
    func team(_ ask: TeamAsk) async throws -> TeamAnswer {
        let result = try await run(.team(ask))
        let last = result.output.split(separator: "\n").last.map(String.init) ?? ""
        if let answer = TeamWire.read(TeamAnswer.self, Data(last.utf8)) { return answer }
        throw PocketRefusal(words: Self.refusal(result.output))
    }

    /// Why `lampd` did not take it, in its own words.
    static func refusal(_ output: String) -> String {
        let lines = output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let said = lines.last { $0.hasPrefix("lampd: ") }.map { String($0.dropFirst("lampd: ".count)) } ?? lines.last
        return said ?? "the machine did not take it"
    }

    /// A picture put beside an item (docs/10): copied by SFTP into a folder of its
    /// own, given to `lampd`, which checks what it is and names it by what it holds.
    func picture(_ bytes: [UInt8], named name: String, item: String) async throws -> String {
        guard bytes.count <= ItemFile.maxBytes else { throw ItemFailure(.refused, "a picture is at most \(ItemFile.maxBytes / 1024 / 1024) MB") }
        do {
            let made = try await run(.pictureFolder)
            let folder = made.output.trimmingCharacters(in: .whitespacesAndNewlines)
            guard made.exitCode == 0, NodeAction.isPictureFolder(folder) else { throw ItemFailure(.notSent, "no place for it could be made there") }
            try await link.upload(bytes, toNewFile: folder + "/" + NodeAction.pictureFile)
            let kept = try await run(.pictureKeep(item: item, name: name, folder: folder))
            guard kept.exitCode == 0 else { throw ItemFailure(.refused, Self.refusal(kept.output)) }
            guard let id = kept.output.split(separator: "\n").last.map(String.init), ItemFile.isId(id) else {
                throw ItemFailure(.refused, "\(machineName) did not say that it kept it")
            }
            return id
        } catch let failure as ItemFailure {
            throw failure
        } catch let failure as ActionFailure {
            throw ItemFailure(.notSent, failure.message)
        } catch {
            throw ItemFailure(.notSent, Self.words(error, machine: machineName))
        }
    }

    func browse(_ path: String?) async throws -> RemoteFolders.Listing {
        let result = try await run(.browse(path: path))
        guard let listing = RemoteFolders.parse(result.output) else {
            throw ActionFailure("That folder is not there on \(machineName), or cannot be read.")
        }
        return listing
    }

    /// The machine's projects kept by `lampd`.
    func projects(_ change: NodeAction.ProjectsChange = .list) async throws -> [AttachedProject] {
        if isMac { throw ActionFailure("A Mac keeps its projects in its own panel: open them on the Mac.") }
        let result = try await run(.projects(change))
        guard result.exitCode == 0 else {
            throw ActionFailure(result.exitCode == 127
                                ? "\(machineName) has no LampBoard service (lampd) to keep its projects."
                                : "\(machineName) did not keep it: \(result.output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return ProjectList.decode(Data(result.output.utf8))
    }

    /// A project's past conversations, the ones a process holds first (H1.4-7).
    func conversations(in folder: String, live: Set<String>) async throws -> [PastConversations.Item] {
        let result = try await run(.conversations(folder: folder))
        return PastConversations.pick(PastConversations.remote(RemoteTranscripts.parse(result.output), folder: folder), live: live)
    }

    // MARK: - Files

    struct Entry: Identifiable, Hashable, Sendable {
        let name: String
        let isFolder: Bool
        var id: String { name }
    }

    func files(root: String, relative: String?) async throws -> [Entry] {
        let result = try await run(.files(root: root, relative: relative))
        guard result.exitCode == 0 else { throw ActionFailure("That folder cannot be read, or it leads out of the project.") }
        return ProjectFiles.sorted(RemoteProject.entries(result.output)).map { Entry(name: $0.name, isFolder: $0.isFolder) }
    }

    func read(root: String, relative: String) async throws -> Data {
        let result = try await run(.read(root: root, relative: relative))
        guard result.exitCode == 0 else { throw ActionFailure("That file cannot be read, or it leads out of the project.") }
        return Data(result.output.utf8)
    }

    /// A file put into the project's attachments by SFTP (H1.2-9): the citation
    /// the session's Read takes, `@.lampboard/allegati/<name>`.
    func attach(_ bytes: [UInt8], named original: String, into root: String) async throws -> String {
        if isMac { throw ActionFailure("Files are attached to sessions on your machines; a Mac's sessions take them on the Mac.") }
        guard bytes.count <= Self.mostAttached else {
            throw ActionFailure("That file is larger than \(Self.mostAttached / 1_048_576) MB: attach a smaller one.")
        }
        let prepared = try await run(.attachments(root: root))
        guard prepared.exitCode == 0, let listing = RemoteProject.attachmentsListing(prepared.output) else {
            throw ActionFailure("The project's attachments folder cannot be made on \(machineName), or it leads out of the project.")
        }
        let name = ProjectAttachments.attachmentName(original, taken: listing.taken)
        do {
            try await link.upload(bytes, toNewFile: listing.folder + "/" + name)
        } catch {
            throw ActionFailure("Not copied to \(machineName): \(Self.words(error, machine: machineName)).")
        }
        return ProjectAttachments.citation(of: name)
    }

    /// The largest file attached, as on the Mac: a picture or a log, not a disk image.
    static let mostAttached = 20 * 1024 * 1024

    // MARK: - Words

    static func words(_ error: Error, machine: String) -> String {
        switch MachineFailure.condition(of: error) {
        case .hostKeyChanged: return "\(machine) presented another host key: nothing was sent"
        case .keyRefused: return "\(machine) refused this phone's key"
        case .unreachable(let why): return why
        default: return "the connection failed"
        }
    }
}
