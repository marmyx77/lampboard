import Foundation
import LampBoardCore

/// One command the task runner starts: the tool, its words, its folder, the
/// variables set over the inherited ones (`nil` takes one away), and what goes
/// to its standard input.
public struct TaskInvocation: Equatable, Sendable {
    public var tool: String
    public var arguments: [String]
    public var directory: String
    public var environment: [String: String?]
    public var input: Data

    public init(tool: String, arguments: [String], directory: String, environment: [String: String?], input: Data) {
        self.tool = tool
        self.arguments = arguments
        self.directory = directory
        self.environment = environment
        self.input = input
    }
}

/// What a finished process left.
public struct TaskProcessOutput: Equatable, Sendable {
    public var status: Int32
    public var stdout: String
    public var stderr: String
    /// The watcher asked for it to stop (the budget), and it was stopped.
    public var stopped: Bool
    /// The deadline passed and it was stopped.
    public var timedOut: Bool

    public init(status: Int32, stdout: String, stderr: String, stopped: Bool = false, timedOut: Bool = false) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
        self.stopped = stopped
        self.timedOut = timedOut
    }
}

/// Starts the agent. Injected, so that a test never launches `claude`.
public protocol TaskProcess {
    /// - Parameter line: told each line of standard output as it arrives; the
    ///   process is stopped when it answers true.
    /// - Throws: when the tool cannot be started.
    func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput
}
