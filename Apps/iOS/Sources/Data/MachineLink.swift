import Foundation
import LampBoardCore
import LampBoardNodeLink

/// One machine's ssh connection with the action key (D175): opened when first
/// needed, held to the pinned host key, dropped at the first failure so that
/// the next call opens a fresh one. The lights' looks, the background rule of
/// Q7 and a terminal's attach all go through it.
actor MachineLink {
    typealias Unlock = @MainActor @Sendable () async throws -> ActionKey
    typealias WouldAsk = @MainActor @Sendable () -> Bool

    let route: MachineRoute
    let hostKey: NodeHostKey
    private let unlock: Unlock
    private let wouldAsk: WouldAsk
    private var connection: ActionConnection?
    private var opening: Task<ActionConnection, Error>?

    /// - Parameter wouldAsk: whether `unlock` would ask for Face ID now. When it
    ///   would, the machine is looked at first, with no key offered: one that
    ///   cannot be reached, or presents another host key, is never worth a prompt.
    init(route: MachineRoute, hostKey: NodeHostKey, unlock: @escaping Unlock,
         wouldAsk: @escaping WouldAsk = { false }) {
        self.route = route
        self.hostKey = hostKey
        self.unlock = unlock
        self.wouldAsk = wouldAsk
    }

    /// One address only.
    init(endpoint: NodeEndpoint, hostKey: NodeHostKey, unlock: @escaping Unlock,
         wouldAsk: @escaping WouldAsk = { false }) {
        self.init(route: MachineRoute(endpoints: [endpoint]), hostKey: hostKey, unlock: unlock, wouldAsk: wouldAsk)
    }

    /// The connection, opened now if there is none.
    func current() async throws -> ActionConnection {
        if let connection { return connection }
        if let opening { return try await opening.value }
        let route = route, hostKey = hostKey, unlock = unlock, wouldAsk = wouldAsk
        let task = Task { () throws -> ActionConnection in
            try await route.connect { endpoint, deadlines in
                if await wouldAsk() {
                    let presented = try await NodeLink.presentedHostKey(endpoint, deadlines: deadlines)
                    guard presented == hostKey else {
                        throw NodeLinkError.hostKeyMismatch(presented: presented.openSSH, expected: hostKey.openSSH)
                    }
                }
                let key = try await unlock()
                return try await NodeLink.act(endpoint, trust: .pinned(hostKey), key: key, deadlines: deadlines)
            }
        }
        opening = task
        defer { opening = nil }
        let opened = try await task.value
        connection = opened
        return opened
    }

    /// Runs a command; a failure drops the connection, so the next call starts over.
    func run(_ command: String, limit: Int = 8 << 20) async throws -> NodeCommandResult {
        try await using(keepOnRefusal: false) { try await $0.run(command, limit: limit) }
    }

    /// Runs an action's command once: never again on a fresh connection, even
    /// when the link failed under it. An action may have been done before the
    /// link went (a message delivered, a process ended), and doing it twice is
    /// worse than saying it may not have happened (W3: `@name` arrives once).
    func runOnce(_ command: String, limit: Int = 8 << 20) async throws -> NodeCommandResult {
        let connection = try await current()
        do {
            return try await connection.run(command, limit: limit)
        } catch {
            if Self.isLinkFailure(error) { await drop(connection) }
            throw error
        }
    }

    /// A new file by SFTP (attachments), once.
    func upload(_ bytes: [UInt8], toNewFile path: String) async throws {
        let connection = try await current()
        do {
            try await connection.upload(bytes, toNewFile: path)
        } catch {
            if Self.isLinkFailure(error) { await drop(connection) }
            throw error
        }
    }

    /// A terminal running `command` (a background session's attach, a project's shell).
    func openTerminal(command: String, size: TerminalSize) async throws -> NodeTerminal {
        try await using(keepOnRefusal: true) { try await $0.openTerminal(command: command, size: size) }
    }

    /// The `v1` channel, on the current connection.
    func openV1() async throws -> NodeByteChannel {
        try await using(keepOnRefusal: true) { try await $0.openV1() }
    }

    /// The background rule of Q7 for these clients (`releaseTmuxSize`).
    func releaseTmuxSize(clients pids: [Int]) async throws -> TmuxSizeRule.Background {
        try await using(keepOnRefusal: false) { try await $0.releaseTmuxSize(clients: pids) }
    }

    /// The server's clients and the size tmux gives each (`tmux list-clients`).
    func tmuxClients() async throws -> [TmuxClient] {
        try await using(keepOnRefusal: false) { try await $0.tmuxClients() }
    }

    /// A terminal on a tmux session, by the rule of Q7.
    func attachTmux(session: String, role: TmuxSizeRule.Role, size: TerminalSize) async throws -> TmuxTerminal {
        try await using(keepOnRefusal: true) { try await $0.attachTmux(session: session, role: role, size: size) }
    }

    /// One piece of work on the connection. A connection that was already open may
    /// have died while the phone slept, with nothing said: when the work fails on
    /// the link itself, it is dropped and the work tried once more on a fresh one.
    /// A refusal is the machine's answer, not a dead link (`keepOnRefusal`).
    private func using<T>(keepOnRefusal: Bool, _ work: (ActionConnection) async throws -> T) async throws -> T {
        let wasOpen = connection != nil
        let first = try await current()
        do {
            return try await work(first)
        } catch {
            if case NodeLinkError.refused = error, keepOnRefusal { throw error }
            await drop(first)
            guard wasOpen, Self.isLinkFailure(error) else { throw error }
        }
        let fresh = try await current()
        do {
            return try await work(fresh)
        } catch {
            if case NodeLinkError.refused = error, keepOnRefusal { throw error }
            await drop(fresh)
            throw error
        }
    }

    /// The link failed under the work, rather than the machine answering no.
    static func isLinkFailure(_ error: Error) -> Bool {
        switch error {
        case NodeLinkError.closed, NodeLinkError.timedOut, NodeLinkError.failed: return true
        default: return false
        }
    }

    /// Drops `stale` only if it is still the connection: a fresh one opened by
    /// another caller meanwhile is kept.
    private func drop(_ stale: ActionConnection) async {
        guard connection === stale else { return }
        await drop()
    }

    func drop() async {
        let old = connection
        connection = nil
        await old?.close()
    }
}

/// What a NodeLink error means for the person.
enum MachineFailure {
    static func condition(of error: Error) -> MachineCondition {
        switch error {
        case NodeLinkError.hostKeyMismatch(let presented, _):
            return .hostKeyChanged(presented: presented)
        case NodeLinkError.refused(let what) where what.contains("key"):
            return .keyRefused
        case ActionKeyStore.KeyError.cancelled:
            // The machine waits for the person (`MachineSource.waitsForThePerson`): say when it asks again.
            return .unreachable("Face ID was cancelled; it is asked again when you come back to the app")
        case let error as ActionKeyStore.KeyError:
            return .unreachable(error.localizedDescription)
        case let error as ReadKeyStore.KeyError:
            return .unreachable(error.localizedDescription)
        default:
            return .unreachable(words(error))
        }
    }

    /// A short reason, without the machine's address (it is in the notice already).
    static func words(_ error: Error) -> String {
        switch error {
        case NodeLinkError.timedOut: return "it did not answer in time"
        case NodeLinkError.closed: return "the connection closed"
        case NodeLinkError.refused(let what): return what
        case NodeLinkError.failed(let why):
            let lowered = why.lowercased()
            if lowered.contains("refused") { return "nothing listens on that port" }
            if lowered.contains("timed out") || lowered.contains("timeout") { return "it did not answer in time" }
            if lowered.contains("host") && lowered.contains("resolve") || lowered.contains("nodename") {
                return "the host name does not resolve"
            }
            if lowered.contains("unreachable") { return "the network cannot reach it" }
            return "the connection failed"
        default:
            return "the connection failed"
        }
    }
}
