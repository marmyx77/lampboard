import Foundation
import LampBoardCore
import LampBoardNodeLink
import UIKit

/// A terminal that is not a tmux session's (§2.7): a background session's
/// `claude attach` (never a second one: the machine refuses it, D130) or a shell
/// in a project's folder (H1.7-4). Its command is the Core's
/// (`NodeTerminalCommand`), on the machine's action connection.
///
/// It has no size rule to keep: nothing else is attached to it. Sent to the
/// background, it lets go of its channel (an app put away would leave it half
/// open); back in front it opens again — an attach comes back to the same
/// session, a shell is a new one, and the screen says so.
@MainActor
final class CommandTerminalTransport: TerminalTransport {
    var onOutput: (([UInt8]) -> Void)?
    var onClose: ((String?) -> Void)?
    var onNotice: ((String?) -> Void)?
    private(set) var sentLog: [[UInt8]] = []
    /// Not a tmux session: there is no tmux client whose size to report.
    var reportsTmuxSize = false

    let kind: NodeTerminalCommand
    /// On a Mac (W5, §2.6): what its PTY bridge opens, by name. The bridge runs
    /// the Hub's own command for it; the phone sends no command.
    let macTarget: MacTerminalTarget?
    /// Told when a Mac refused the terminal because its switch is off (Q17).
    var onMacOff: (@MainActor () -> Void)?
    private let link: MachineLink
    private let machineName: String
    private var terminal: NodeTerminal?
    private var size: TerminalSize?
    /// The size the terminal on its way, or open, was last given. A resize while
    /// opening changes `size` only; the open sends the last one (as `NodeTerminalTransport`).
    private var toldSize: TerminalSize?
    private var pending: [[UInt8]] = []
    private var chain: Task<Void, Never>?
    private var opening = false
    private var suspended = false
    private var closeRequested = false
    private var generation = 0
    private var observers: [NSObjectProtocol] = []

    convenience init(link: MachineLink, kind: NodeTerminalCommand, machineName: String) {
        self.init(link: link, kind: kind, macTarget: nil, machineName: machineName)
    }

    /// A terminal on a Mac's session, through its bridge.
    convenience init(link: MachineLink, mac target: MacTerminalTarget, machineName: String) {
        let kind: NodeTerminalCommand
        switch target {
        case .shell(let root): kind = .shell(root: root)
        case .job(let job): kind = .background(job: job)
        case .tmux: kind = .background(job: "")
        }
        self.init(link: link, kind: kind, macTarget: target, machineName: machineName)
        reportsTmuxSize = false
    }

    private init(link: MachineLink, kind: NodeTerminalCommand, macTarget: MacTerminalTarget?, machineName: String) {
        self.link = link
        self.kind = kind
        self.macTarget = macTarget
        self.machineName = machineName
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.wentToBackground() }
        })
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cameBack() }
        })
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    func open(cols: Int, rows: Int) {
        size = TerminalSize(columns: cols, rows: rows) ?? TerminalSize(columns: 80, rows: 24)
        start()
    }

    func send(_ bytes: [UInt8]) {
        guard !bytes.isEmpty, !closeRequested else { return }
        sentLog.append(bytes)
        if sentLog.count > 200 { sentLog.removeFirst(sentLog.count - 200) }
        guard let terminal else {
            pending.append(bytes)
            return
        }
        enqueue { try? await terminal.write(bytes) }
    }

    func resize(cols: Int, rows: Int) {
        guard let next = TerminalSize(columns: cols, rows: rows), next != size else { return }
        size = next
        guard let terminal else { return }
        toldSize = next
        enqueue { try? await terminal.resize(next) }
    }

    func close() {
        guard !closeRequested else { return }
        closeRequested = true
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        guard let terminal else { return }
        self.terminal = nil
        enqueue { await terminal.close() }
    }

    // MARK: - Opening

    private func start() {
        guard !opening, terminal == nil, !closeRequested, let size else { return }
        guard let command = macTarget.flatMap({ MacRequest.attach($0).line }) ?? kind.command else {
            onClose?("LampBoard cannot open that here.")
            return
        }
        opening = true
        toldSize = size
        generation += 1
        let current = generation
        let link = link
        onNotice?("Connecting to \(machineName)…")
        Task { [weak self] in
            do {
                let terminal = try await link.openTerminal(command: command, size: size)
                self?.opened(terminal, generation: current)
            } catch {
                self?.failed(error, generation: current)
            }
        }
    }

    private func opened(_ terminal: NodeTerminal, generation current: Int) {
        opening = false
        guard current == generation, !suspended, !closeRequested else {
            Task { await terminal.close() }
            return
        }
        self.terminal = terminal
        onNotice?(nil)
        Task { [weak self] in
            for await chunk in terminal.inbound {
                guard let self else { return }
                self.onOutput?(chunk)
            }
            self?.ended(terminal, generation: current)
        }
        // The view resized while the terminal was on its way (the keyboard, Face ID).
        if let size, size != toldSize {
            toldSize = size
            enqueue { try? await terminal.resize(size) }
        }
        let waiting = pending
        pending = []
        for bytes in waiting { enqueue { try? await terminal.write(bytes) } }
    }

    private func failed(_ error: Error, generation current: Int) {
        opening = false
        guard current == generation, !closeRequested, !suspended else { return }
        onNotice?(nil)
        if macTarget != nil, MachineActions.isMacSwitchOff(error) {
            onMacOff?()
            onClose?(TerminalAvailability.offOnThisMac.explanation)
            return
        }
        onClose?(NodeTerminalTransport.words(attaching: error, session: "", machine: machineName))
    }

    private func ended(_ terminal: NodeTerminal, generation current: Int) {
        guard current == generation, self.terminal === terminal else { return }
        self.terminal = nil
        guard !closeRequested, !suspended else { return }
        onClose?(macTarget.map(Self.words(ended:)) ?? Self.words(ended: terminal.exitStatus, kind: kind))
    }

    /// A Mac's terminal ended: its session goes on in the Mac's tmux.
    static func words(ended target: MacTerminalTarget) -> String {
        switch target {
        case .tmux: return "Detached: the session keeps running in tmux on the Mac."
        case .job: return "Detached: the background session keeps running on the Mac."
        case .shell: return "The shell ended."
        }
    }

    static func words(ended status: Int?, kind: NodeTerminalCommand) -> String {
        switch kind {
        case .background:
            if status == BackgroundAttach.refusedStatus {
                return "This background session is open in another window or on another device: close it there first."
            }
            return "Detached: the background session keeps running on its machine."
        case .shell:
            return "The shell ended."
        }
    }

    // MARK: - Background

    private func wentToBackground() {
        guard !closeRequested, !suspended else { return }
        suspended = true
        generation += 1
        let terminal = self.terminal
        self.terminal = nil
        enqueue { await terminal?.close() }
    }

    private func cameBack() {
        guard suspended, !closeRequested else { return }
        suspended = false
        if case .shell = kind { onOutput?(Array("\r\n[a new shell: the one before ended when the app went away]\r\n".utf8)) }
        enqueue { [weak self] in self?.start() }
    }

    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = chain
        chain = Task { @MainActor in
            await previous?.value
            await work()
        }
    }
}
