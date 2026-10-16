import Foundation
import LampBoardCore
import LampBoardNodeLink

/// One machine's ssh connection with the action key (D175): opened when first
/// needed, held to the pinned host key, dropped at the first failure so that
/// the next call opens a fresh one. The lights' looks, the background rule of
/// Q7 and a terminal's attach all go through it.
actor MachineLink {
    typealias Unlock = @MainActor @Sendable () async throws -> ActionKey

    let endpoint: NodeEndpoint
    let hostKey: NodeHostKey
    private let unlock: Unlock
    private var connection: ActionConnection?
    private var opening: Task<ActionConnection, Error>?

    init(endpoint: NodeEndpoint, hostKey: NodeHostKey, unlock: @escaping Unlock) {
        self.endpoint = endpoint
        self.hostKey = hostKey
        self.unlock = unlock
    }

    /// The connection, opened now if there is none.
    func current() async throws -> ActionConnection {
        if let connection { return connection }
        if let opening { return try await opening.value }
        let endpoint = endpoint, hostKey = hostKey, unlock = unlock
        let task = Task { () throws -> ActionConnection in
            let key = try await unlock()
            return try await NodeLink.act(endpoint, trust: .pinned(hostKey), key: key)
        }
        opening = task
        defer { opening = nil }
        let opened = try await task.value
        connection = opened
        return opened
    }

    /// Runs a command; a failure drops the connection, so the next call starts over.
    func run(_ command: String, limit: Int = 8 << 20) async throws -> NodeCommandResult {
        let connection = try await current()
        do {
            return try await connection.run(command, limit: limit)
        } catch {
            await drop()
            throw error
        }
    }

    /// The `v1` channel, on the current connection.
    func openV1() async throws -> NodeByteChannel {
        let connection = try await current()
        do {
            return try await connection.openV1()
        } catch {
            if case NodeLinkError.refused = error {} else { await drop() }
            throw error
        }
    }

    /// The background rule of Q7 for these clients (`releaseTmuxSize`).
    func releaseTmuxSize(clients pids: [Int]) async throws -> TmuxSizeRule.Background {
        let connection = try await current()
        do {
            return try await connection.releaseTmuxSize(clients: pids)
        } catch {
            await drop()
            throw error
        }
    }

    /// A terminal on a tmux session, by the rule of Q7.
    func attachTmux(session: String, role: TmuxSizeRule.Role, size: TerminalSize) async throws -> TmuxTerminal {
        let connection = try await current()
        do {
            return try await connection.attachTmux(session: session, role: role, size: size)
        } catch {
            if case NodeLinkError.refused = error {} else { await drop() }
            throw error
        }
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
        case let error as ActionKeyStore.KeyError:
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
