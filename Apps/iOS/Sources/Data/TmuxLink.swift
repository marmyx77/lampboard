import Foundation
import LampBoardCore
import LampBoardNodeLink

/// What a terminal needs of its machine: the attach and the background rule of
/// Q7, and a look at tmux's clients. `MachineLink` is the real one; the unit
/// tests hold the attach on its way to see what a terminal does meanwhile.
protocol TmuxLink: Sendable {
    /// A terminal on tmux's `session`, attached as the device in front (`.takesSize`).
    func attachTerminal(session: String, size: TerminalSize) async throws -> any AttachedTmux
    /// The clients with these pids let go of the size and detach (`releaseTmuxSize`).
    func releaseTmuxSize(clients pids: [Int]) async throws -> TmuxSizeRule.Background
    /// The server's clients, with the size tmux gives each.
    func tmuxClients() async throws -> [TmuxClient]
}

/// A terminal attached to tmux: its bytes, its client, its size.
protocol AttachedTmux: AnyObject, Sendable {
    var inbound: AsyncStream<[UInt8]> { get }
    /// The pid of this terminal's own tmux client, once known.
    var clientPid: Int? { get }
    /// How the remote command ended, once it has.
    var exitStatus: Int? { get }
    func clientPid(within seconds: TimeInterval) async -> Int?
    func write(_ bytes: [UInt8]) async throws
    /// Tells tmux the terminal's new size (`window-change`).
    func resize(_ size: TerminalSize) async throws
    func close() async
}

extension TmuxTerminal: AttachedTmux {
    var exitStatus: Int? { terminal.exitStatus }
}

extension MachineLink: TmuxLink {
    func attachTerminal(session: String, size: TerminalSize) async throws -> any AttachedTmux {
        try await attachTmux(session: session, role: .takesSize, size: size)
    }
}
