import AppKit
import LampBoardCore

/// The panel's side of the live view (D130): what a row asks of it.
extension PanelController {

    /// «Open here» on a row the live view can open.
    func openHere(_ target: LiveTarget) {
        guard live?.show(target) != true else { return }
        switch target {
        case .job: liveRefused("LampBoard could not open this session: Claude Code was not found on this Mac.")
        case .tmux(nil, _, _): liveRefused("LampBoard could not open this session: tmux was not found on this Mac.")
        case .tmux, .newTmux: liveRefused("LampBoard could not open this session: that machine's name is not one ssh can be given.")
        case .direct: liveRefused("LampBoard could not open this session: Claude Code was not found, or that folder is not there.")
        }
    }

    /// A start in the row's folder, as its menu chose it (D188): in the Hub, or
    /// a background session on this Mac, or a tmux session on the row's machine (D133).
    func startHere(_ row: ColumnRow, _ plan: StartPlan) {
        startSession(host: row.workspace.host, folder: row.workspace.path, name: row.alias ?? row.workspace.name,
                     keepsRunning: plan.keepsRunning, permissions: plan.permissions, account: plan.account)
    }

    /// A Claude Code conversation, the only kind Claude Code forks: not one the
    /// Claude app holds, which takes it up in its own window (D186).
    static func canFork(_ session: SessionState) -> Bool {
        session.harness == .claudeCode && !ClaudeDesktop.isEntrypoint(session.entrypoint)
    }

    /// «Fork this conversation» (D186): a new conversation that starts as a
    /// copy of `session`, in tmux, in the Hub, in the folder its transcript is
    /// filed under; `session` stays as it was, running or not.
    func fork(_ session: SessionState, _ plan: StartPlan) {
        let host = session.workspace.host
        let folder = host.flatMap { host in store.remoteSessions[host]?.first { $0.sessionId == session.id }?.cwd }
            ?? session.workspace.path
        guard let forkInHub, forkInHub(session.id, host, folder, session.displayName, plan.permissions, plan.account) else {
            return liveRefused("LampBoard could not fork this conversation: it starts in the Hub, in tmux, and tmux was not found on this Mac.", title: Self.notStarted)
        }
    }

    /// Starts a session and opens it: what «New session…» and a row both do.
    /// In tmux, in the Hub, when the Hub takes it (hub-terminale R4); else in
    /// the background here, or in tmux on the row's machine (D133).
    /// `permissions` is the mode chosen for this start (D185); Settings' when `nil`.
    /// `account` is the one it signs in with (D187); the default when `nil`.
    /// One that ends when closed lives in the Hub's terminal only (D168).
    /// `agent` is another agent than Claude Code (r5.3 §21): in tmux, always.
    func startSession(host: String?, folder: String, name: String?, keepsRunning: Bool = true,
                      permissions: NewSession.Permissions? = nil, account: NewSession.Account? = nil,
                      agent: SessionAgent? = nil) {
        if startInHub?(host, folder, name, keepsRunning, permissions, account, agent) == true { return }
        if let agent {
            // No background supervisor runs another agent: tmux, here or there.
            let start = NewSession.Start.agent(agent, sessionId: SessionLauncher.newSessionId())
            guard let host,
                  let target = LiveTarget.starting(host: host, folder: folder,
                                                   name: NewSession.tmuxName(for: "/" + (name ?? (folder as NSString).lastPathComponent), taken: []),
                                                   start: start),
                  live?.show(target) == true else {
                return liveRefused("\(agent.name) starts in tmux, in the Hub, and tmux was not found on this Mac. Install it (brew install tmux).", title: Self.notStarted)
            }
            return
        }
        if !keepsRunning {
            return liveRefused("A session that ends when closed opens in the Hub's own terminal, and the Hub could not take it.", title: Self.notStarted)
        }
        guard let host else {
            // A background job's supervisor lives in the default account's folder:
            // another account starts in tmux only, never quietly in the default.
            if account != nil {
                return liveRefused("A session in another account starts in tmux, and tmux was not found on this Mac. Install it (brew install tmux).", title: Self.notStarted)
            }
            return startInBackground(folder: folder, name: name, permissions: permissions)
        }
        // Free names are the other machine's to pick: it knows all of its own.
        let tmuxName = NewSession.tmuxName(for: "/" + (name ?? (folder as NSString).lastPathComponent), taken: [])
        let start = (permissions != nil || account != nil)
            ? NewSession.Start.new(sessionId: SessionLauncher.newSessionId(), permissions: permissions ?? preferences.sessionPermissions,
                                   account: account)
            : nil
        guard let target = LiveTarget.starting(host: host, folder: folder, name: tmuxName, start: start),
              live?.show(target) == true else {
            liveRefused("LampBoard could not start a session on \(host): its name, or that folder, is not one ssh can be given.", title: Self.notStarted)
            return
        }
    }

    /// The Hub's way to `target`: the session it reaches, chosen there. A
    /// background job just started is not a row yet: its session is waited
    /// for, a few seconds, as its hooks arrive.
    func showInHub(_ target: LiveTarget) -> Bool {
        // A terminal in a window of its own stays there: its window comes forward.
        guard let openHub, live?.isInWindow(target) != true else { return false }
        switch target {
        case .tmux(_, _, let id):
            openHub(id)
            return true
        case .direct(_, _, let start):
            openHub(start.sessionId)
            return true
        case .job(let job):
            waitForJob(job, tries: 24) { [weak self] id in
                if let id { openHub(id) } else { self?.live?.open(target) }
            }
            return true
        case .newTmux:
            return false
        }
    }

    private func waitForJob(_ job: String, tries: Int, then: @escaping (String?) -> Void) {
        if let session = store.state.sessions.values.first(where: { $0.backgroundJob?.id == job }) { return then(session.id) }
        guard tries > 0 else { return then(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            self.waitForJob(job, tries: tries - 1, then: then)
        }
    }

    /// The row «Move to LampBoard…» would move for `sessionId`, when it can
    /// move now: for the Hub's reading of a VS Code session.
    func movableRow(_ sessionId: String) -> ColumnRow? {
        guard let session = store.state.sessions[sessionId], MoveHere.isMovable(session),
              live?.isMoving(sessionId) != true else { return nil }
        return ColumnRow(id: session.id, workspace: session.workspace, sessions: [session])
    }

    /// A background session here (D130), whatever the Hub would do.
    func startInBackground(folder: String, name: String?, permissions: NewSession.Permissions? = nil) {
        live?.start(directory: folder, name: name, permissions: permissions) { [weak self] message in self?.liveRefused(message, title: Self.notStarted) }
    }

    /// «Move to LampBoard…» (D135): every check first, then the editor's
    /// process is asked to end and the conversation goes on in the background.
    func moveHere(_ row: ColumnRow) {
        let session = row.primary
        if let host = session.workspace.host { return moveFromElsewhere(row, host: host) }
        guard MoveHere.isMovable(session), let process = movable(session.id) else { return }
        let name = row.alias ?? session.title?.nilIfEmpty ?? row.workspace.name
        guard Alerts.confirm(
            title: "Move \u{201C}\(name)\u{201D} to LampBoard?",
            message: "Its VS Code tab stops, and the conversation goes on in LampBoard with everything it remembers, "
                + "in tmux, in its own terminal in the Hub: it keeps running when the Hub is closed.\n\n"
                + "Close its tab in VS Code afterwards: a message typed there would be refused.",
            confirmTitle: "Move"
        ) else { return }
        // The dialog may have stayed open for minutes: everything again, now.
        guard let again = movable(session.id), again == process else { return }
        live?.move(process, name: name) { [weak self] message in self?.liveRefused(message, title: Self.notMoved) }
    }

    /// «Move to LampBoard…» for a conversation in VS Code on another machine
    /// (D166): its process there ends, checked to be the one its file names,
    /// and the conversation goes on in tmux over there, in the Hub.
    private func moveFromElsewhere(_ row: ColumnRow, host: String) {
        let session = row.primary
        guard MoveHere.isMovable(session), !movingElsewhere.contains(session.id) else { return }
        guard MoveHere.isBetweenTurns(session.status) else {
            return Alerts.tell(title: "Not in the middle of a turn",
                               message: "This conversation is working, or waiting for an answer. Move it when it has finished.")
        }
        func record() -> LiveSession? {
            store.remoteSessions[host]?.first { $0.sessionId == session.id && $0.entrypoint == MoveHere.editorEntrypoint }
        }
        guard let found = record(), let start = found.procStart, RemoteMove.script(pid: Int32(found.pid), procStart: start) != nil else {
            return Alerts.tell(title: "Nothing to move",
                               message: "LampBoard cannot find the VS Code process of this conversation on \(host), or cannot be sure it is the same one.")
        }
        let name = row.alias ?? session.title?.nilIfEmpty ?? row.workspace.name
        guard Alerts.confirm(
            title: "Move \u{201C}\(name)\u{201D} to LampBoard?",
            message: "Its VS Code tab on \(host) stops, and the conversation goes on in tmux on \(host) with everything it "
                + "remembers, in its own terminal in the Hub: it keeps running when the Hub is closed.\n\n"
                + "Close its tab in VS Code afterwards: a message typed there would be refused.",
            confirmTitle: "Move"
        ) else { return }
        // The dialog may have stayed open for minutes: everything again, now.
        // Under the Move's lock on that machine (W3c): a phone moving the same
        // conversation at the same moment is told, and ends nothing.
        guard let again = record(), again.pid == found.pid, again.procStart == found.procStart,
              let script = RemoteMove.lockedScript(pid: Int32(again.pid), procStart: start, session: session.id) else { return }
        movingElsewhere.insert(session.id)
        let id = session.id, folder = again.cwd
        Task { @MainActor [weak self] in
            let answer = await ProjectSource.ssh(host, "python3 -", input: Data(script.utf8))
            guard let self else { return }
            self.movingElsewhere.remove(id)
            switch answer.flatMap(RemoteMove.outcome) {
            case .ended:
                self.resumeElsewhere?(host, folder, id, name)
            case .notIt:
                self.liveRefused("The VS Code process on \(host) had already ended, or is another one now. Nothing was moved.", title: Self.notMoved)
            case .stillRunning:
                self.liveRefused("The VS Code process on \(host) is still running after ten seconds. Nothing was started, so the conversation has one writer.", title: Self.notMoved)
            case .locked:
                // Another device's Move holds the lock (W3c); the Mac's takes it too since 2.4.
                self.liveRefused("Another device is moving this conversation on \(host) now. Nothing was moved.", title: Self.notMoved)
            case nil:
                self.liveRefused("LampBoard could not reach \(host) to end the VS Code process. Nothing was moved.", title: Self.notMoved)
            }
        }
    }

    /// The process of a conversation that may move now, every check passed;
    /// `nil`, having said why, otherwise.
    private func movable(_ sessionId: String) -> SessionProcess? {
        guard let session = store.state.sessions[sessionId], MoveHere.isBetweenTurns(session.status) else {
            Alerts.tell(title: "Not in the middle of a turn",
                        message: "This conversation is working, or waiting for an answer. Move it when it has finished.")
            return nil
        }
        guard let process = SessionTerminator.process(of: sessionId) else {
            Alerts.tell(title: "Nothing to move",
                        message: "LampBoard cannot find the process of this conversation on this Mac, or cannot be sure it is the same one.")
            return nil
        }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: process.cwd, isDirectory: &isFolder), isFolder.boolValue else {
            Alerts.tell(title: "Nothing to move", message: "The folder this conversation started in is no longer there.")
            return nil
        }
        let config = try? Data(contentsOf: URL(fileURLWithPath: MoveHere.configPath(
            environment: ProcessInfo.processInfo.environment, home: AppConfig.homeDirectory.path)))
        guard MoveHere.isTrusted(folder: process.cwd, config: config) else {
            liveRefused(LiveLaunch.StartFailure.untrusted.message, title: Self.notMoved)
            return nil
        }
        return process
    }

    /// What was refused, in the alert's title (P17).
    private static let notOpened = "Not opened", notStarted = "Not started", notMoved = "Not moved"

    private func liveRefused(_ message: String, title: String? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title ?? Self.notOpened
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
