import Foundation
import LampBoardCore
import LampBoardNodeLink
import UIKit

/// A session's real terminal: tmux on the machine, over ssh, by the rule of Q7
/// (D176).
///
/// - It attaches as the device in front (`.takesSize`): a new client, which tmux
///   makes the latest at once, so the window takes this screen's size.
/// - When the app goes to the background, inside `beginBackgroundTask`, its
///   client lets go of the size and detaches (`releaseTmuxSize`): the window goes
///   back to the device used last, the Mac. Back in front it attaches again, after
///   releasing any client of this phone still there.
/// - A terminal kept off screen (`TerminalPool`, the last four) is parked: its
///   client gives the size back and detaches as in the background, and it
///   attaches again, a new client at the screen's size, when it is shown.
/// - Bytes leave in the order they were typed, through one chain of writes;
///   what is typed while the attach is still on its way waits for it.
/// - The terminal ending under the phone is said in words, never left frozen.
@MainActor
final class NodeTerminalTransport: TerminalTransport {
    var onOutput: (([UInt8]) -> Void)?
    var onClose: ((String?) -> Void)?
    var onNotice: ((String?) -> Void)?
    private(set) var sentLog: [[UInt8]] = []
    var reportsTmuxSize = false

    let session: String
    private let link: TmuxLink
    private let machineName: String
    private var terminal: (any AttachedTmux)?
    private var size: TerminalSize?
    /// The size the terminal on its way, or attached, was last given: the attach's
    /// own, then each window change. A resize while attaching changes `size` only.
    private var toldSize: TerminalSize?
    /// This device's tmux clients, the current one and any left from before.
    private var clients: [Int] = []
    private var pending: [[UInt8]] = []
    private var chain: Task<Void, Never>?
    private var attaching = false
    private var suspended = false
    /// Off screen but kept (`TerminalPool`): its client given back like the background's.
    private var parked = false
    private var closeRequested = false
    private var observers: [NSObjectProtocol] = []
    /// Bumped at each attach: the end of an older terminal says nothing.
    private var generation = 0

    init(link: TmuxLink, session: String, name: String) {
        self.link = link
        self.session = session
        self.machineName = name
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

    // MARK: - TerminalTransport

    func open(cols: Int, rows: Int) {
        size = TerminalSize(columns: cols, rows: rows) ?? TerminalSize(columns: 80, rows: 24)
        attach()
    }

    func send(_ bytes: [UInt8]) {
        guard !bytes.isEmpty, !closeRequested else { return }
        sentLog.append(bytes)
        if sentLog.count > 200 { sentLog.removeFirst(sentLog.count - 200) }
        guard let terminal else {
            pending.append(bytes)
            return
        }
        write(bytes, to: terminal)
    }

    func resize(cols: Int, rows: Int) {
        guard let next = TerminalSize(columns: cols, rows: rows), next != size else { return }
        size = next
        guard let terminal else { return }
        toldSize = next
        enqueue { try? await terminal.resize(next) }
        reportTmuxSize()
    }

    func park() {
        guard !closeRequested, !parked else { return }
        parked = true
        giveBack(reason: "parked")
    }

    func unpark() {
        guard parked, !closeRequested else { return }
        parked = false
        guard !suspended else { return }
        // After the release above, so that the new client is the latest one.
        enqueue { [weak self] in self?.attachIfStillWanted() }
    }

    func close() {
        guard !closeRequested else { return }
        closeRequested = true
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        guard let terminal else { return }      // an attach on its way closes when it lands
        self.terminal = nil
        enqueue { await terminal.close() }
    }

    // MARK: - Attaching

    private func attach() {
        guard !attaching, terminal == nil, !closeRequested, !parked, let size else { return }
        attaching = true
        toldSize = size
        generation += 1
        let current = generation
        let link = link, session = session, before = clients
        onNotice?("Connecting to \(machineName)…")
        Task { [weak self] in
            do {
                // A client of this phone left from before would hold the size: let it go first.
                if !before.isEmpty {
                    let released = try? await link.releaseTmuxSize(clients: before)
                    if let released { self?.forget(Array(released.detached.keys) + released.absent) }
                }
                let terminal = try await link.attachTerminal(session: session, size: size)
                self?.attached(terminal, generation: current)
            } catch {
                self?.failed(error, generation: current)
            }
        }
    }

    private func attached(_ terminal: any AttachedTmux, generation current: Int) {
        attaching = false
        guard current == generation, !suspended, !parked else {
            Task { await terminal.close() }
            attachIfStillWanted()
            return
        }
        self.terminal = terminal
        onNotice?(nil)
        Task { [weak self] in
            if let pid = await terminal.clientPid(within: 5) { self?.remember(pid) }
        }
        Task { [weak self] in
            for await chunk in terminal.inbound {
                guard let self else { return }
                self.onOutput?(chunk)
            }
            self?.ended(terminal, generation: current)
        }
        // The view resized while the attach was on its way (its first layout, the
        // keyboard, a rotation, behind ssh and Face ID): tmux takes the last size now.
        if let size, size != toldSize {
            toldSize = size
            enqueue { try? await terminal.resize(size) }
        }
        let waiting = pending
        pending = []
        for bytes in waiting { write(bytes, to: terminal) }
        reportTmuxSize()
        if closeRequested {
            self.terminal = nil
            enqueue { await terminal.close() }
        }
    }

    private func failed(_ error: Error, generation current: Int) {
        attaching = false
        guard current == generation, !closeRequested, !suspended, !parked else {
            attachIfStillWanted()
            return
        }
        onNotice?(nil)
        onClose?(Self.words(attaching: error, session: session, machine: machineName))
    }

    private func ended(_ terminal: any AttachedTmux, generation current: Int) {
        guard current == generation, self.terminal === terminal else { return }
        self.terminal = nil
        if let pid = terminal.clientPid { forget([pid]) }
        guard !closeRequested, !suspended, !parked else { return }
        onClose?(Self.words(ended: terminal.exitStatus, session: session))
    }

    /// An attach that landed (or failed) after the app went away and came back
    /// belongs to the old generation; the attach asked on the way back found it
    /// still on its way and did nothing. Without this the terminal would stay on
    /// «Connecting…» for good.
    private func attachIfStillWanted() {
        guard !suspended, !parked, !closeRequested, terminal == nil, !attaching else { return }
        attach()
    }

    // MARK: - Q7: the background gives the size back

    private func wentToBackground() {
        guard !closeRequested, !suspended else { return }
        suspended = true
        giveBack(reason: "background")
    }

    /// The client of this phone lets go of the size and detaches, inside a
    /// background task: the window goes back to the device used last.
    private func giveBack(reason: String) {
        let terminal = self.terminal
        self.terminal = nil
        generation += 1
        let pids = clients
        let link = link
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "Give tmux's size back (\(reason))") {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        enqueue { [weak self] in
            var note = "no client to release"
            if !pids.isEmpty {
                if let released = try? await link.releaseTmuxSize(clients: pids) {
                    self?.forget(Array(released.detached.keys) + released.absent)
                    note = "released \(released.detached.count) of \(pids.count) clients"
                } else {
                    note = "release failed"
                }
            }
            await terminal?.close()
            if let self {
                NotificationCenter.default.post(name: .tmuxSizeRule, object: self, userInfo: ["text": note])
            }
            if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
        }
    }

    private func cameBack() {
        guard suspended, !closeRequested else { return }
        suspended = false
        guard !parked else { return }
        // After the release above, so that the new client is the latest one.
        enqueue { [weak self] in self?.attach() }
    }

    // MARK: - Inside

    /// The size tmux gives this terminal's client, a moment after an attach or a
    /// resize, for the UI tests (`reportsTmuxSize`).
    private func reportTmuxSize() {
        guard reportsTmuxSize else { return }
        let link = link
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            var pid = self?.terminal?.clientPid
            for _ in 0..<20 where pid == nil {
                try? await Task.sleep(nanoseconds: 250_000_000)
                pid = self?.terminal?.clientPid
            }
            guard let pid, let clients = try? await link.tmuxClients(),
                  let mine = clients.first(where: { $0.pid == pid }), let self else { return }
            NotificationCenter.default.post(name: .tmuxClientSize, object: self,
                                            userInfo: ["text": "\(mine.width)x\(mine.height)", "clients": clients.count])
        }
    }

    private func remember(_ pid: Int) {
        if !clients.contains(pid) { clients.append(pid) }
    }

    private func forget(_ pids: [Int]) {
        clients.removeAll { pids.contains($0) }
    }

    private func write(_ bytes: [UInt8], to terminal: any AttachedTmux) {
        enqueue { try? await terminal.write(bytes) }
    }

    /// One thing after another, in the order asked.
    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = chain
        chain = Task { @MainActor in
            await previous?.value
            await work()
        }
    }

    static func words(attaching error: Error, session: String, machine: String) -> String {
        switch MachineFailure.condition(of: error) {
        case .hostKeyChanged: return "\(machine) presented another host key: nothing was sent. Check it in Settings."
        case .keyRefused: return "\(machine) refused this phone's key. Its public key is in Settings › Machines."
        case .unreachable(let why):
            return "Could not open the terminal: \(why.hasSuffix(".") ? String(why.dropLast()) : why)."
        default: return "Could not open the terminal."
        }
    }

    static func words(ended status: Int?, session: String) -> String {
        if let status, status != 0 {
            return "tmux has no session “\(session)” any more: it ended on its machine."
        }
        return "The terminal closed: the tmux session “\(session)” ended, or was detached elsewhere."
    }
}
