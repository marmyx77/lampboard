import Foundation

/// The bytes between a terminal view and a session.
///
/// W1: the real implementation is the PTY of NodeLink (`ssh -t host tmux -u attach`,
/// opened on the `NIOSSHHandler`, window changes for resizes, writes in pieces of at
/// most 32 KiB). Here the only implementation is `DemoTerminalTransport`.
@MainActor
protocol TerminalTransport: AnyObject {
    /// Bytes for the screen.
    var onOutput: (([UInt8]) -> Void)? { get set }
    /// The session ended, with a reason when it was not a normal end.
    var onClose: ((String?) -> Void)? { get set }
    /// Every byte the keyboard and the key bar sent, oldest first.
    var sentLog: [[UInt8]] { get }

    func open(cols: Int, rows: Int)
    func send(_ bytes: [UInt8])
    func resize(cols: Int, rows: Int)
    func close()
}
