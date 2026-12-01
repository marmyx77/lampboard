import Foundation
import LampBoardCore

/// One command the task runner starts: the tool, its words, its folder, the
/// variables set over the inherited ones (`nil` takes one away), what goes to
/// its standard input, and how long it is let go on.
public struct TaskInvocation: Equatable, Sendable {
    public var tool: String
    public var arguments: [String]
    public var directory: String
    public var environment: [String: String?]
    public var input: Data
    /// The input stays open, and what is put there is written to it while it goes.
    public var mailbox: RunMailbox?
    public var limits: RunLimits
    /// What its stream does not say of its budget, looked at while it runs (R3).
    var budgetProbe: RunBudgetProbe?
    /// The agent it is a run of, said by whoever made it: what a wrapper gives it is that
    /// agent's words alone, never guessed from its own (two agents say `stream-json`).
    public var adapter: TaskAdapter?

    public init(tool: String, arguments: [String], directory: String, environment: [String: String?], input: Data,
                limits: RunLimits = RunLimits(), adapter: TaskAdapter? = nil) {
        self.adapter = adapter
        self.tool = tool
        self.arguments = arguments
        self.directory = directory
        self.environment = environment
        self.input = input
        self.limits = limits
    }
}

/// What a finished process left.
public struct TaskProcessOutput: Equatable, Sendable {
    /// As a shell says it: 128 + the signal for one killed.
    public var status: Int32
    /// The last of each stream, `RunLimits.outputTail` bytes at most.
    public var stdout: String
    public var stderr: String
    /// The watcher asked for it to stop (the budget), and it was stopped.
    public var stopped: Bool
    /// The deadline passed and it was stopped.
    public var timedOut: Bool
    /// The signal that ended it, when one did.
    public var signal: Int32?
    /// Neither output nor work for its limit, and it was stopped.
    public var inactive = false
    /// The signal this process was asked to stop by.
    public var asked: Int32?
    public var cleanup: RunCleanup?
    /// What is to be known of how it was run, a line each.
    public var notes: [String] = []
    /// What was started, as it was: whoever is around the process may have changed it.
    public var started: TaskInvocation?

    public init(status: Int32, stdout: String, stderr: String, stopped: Bool = false, timedOut: Bool = false, signal: Int32? = nil) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
        self.stopped = stopped
        self.timedOut = timedOut
        self.signal = signal
    }
}

/// Starts the agent. Injected, so that a test never launches `claude`.
public protocol TaskProcess {
    /// - Parameters:
    ///   - deadline: seconds; 0 for none.
    ///   - line: told each line of standard output as it arrives; the process is
    ///     stopped when it answers true.
    /// - Throws: when the tool cannot be started.
    func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput
}
