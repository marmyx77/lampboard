import Foundation

/// The bytes between a terminal view and a session.
///
/// Two implementations: `NodeTerminalTransport`, the PTY of NodeLink (`ssh -t host
/// tmux -u attach`, opened on the `NIOSSHHandler`, window changes for resizes,
/// writes in pieces of at most 32 KiB, the rule of Q7), and `DemoTerminalTransport`.
@MainActor
protocol TerminalTransport: AnyObject {
    /// Bytes for the screen.
    var onOutput: (([UInt8]) -> Void)? { get set }
    /// The session ended, with a reason when it was not a normal end.
    var onClose: ((String?) -> Void)? { get set }
    /// A passing note over the terminal («Connecting to build…»), `nil` to clear it.
    var onNotice: ((String?) -> Void)? { get set }
    /// Every byte the keyboard and the key bar sent, oldest first.
    var sentLog: [[UInt8]] { get }
    /// For the UI tests (`-show-sent-bytes`): say, as `.tmuxClientSize`, the size
    /// tmux gives this terminal after each attach and resize. Only a terminal on a
    /// machine's tmux has one.
    var reportsTmuxSize: Bool { get set }

    func open(cols: Int, rows: Int)
    func send(_ bytes: [UInt8])
    func resize(cols: Int, rows: Int)
    func close()
    /// Off screen but kept (`TerminalPool`): a terminal on a machine's tmux gives
    /// its client back, as in the background (Q7); the others stay as they are.
    func park()
    /// On screen again: attached again, at the size last given.
    func unpark()
}

extension TerminalTransport {
    func park() {}
    func unpark() {}
}
