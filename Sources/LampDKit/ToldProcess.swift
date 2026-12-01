import Foundation
import LampBoardCore

/// A run's process, told who it is (E-E3): over anything a setting says under the
/// same names.
struct ToldProcess: TaskProcess {
    let inner: TaskProcess
    let variables: [String: String]

    func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
        var told = invocation
        for key in told.environment.keys where RunVariables.isOwn(key) && key != RunVariables.token { told.environment[key] = nil }
        for (key, value) in variables { told.environment[key] = value }
        return try inner.run(told, deadline: deadline, line: line)
    }
}

/// Claude Code told where its role's skills are.
struct BundledProcess: TaskProcess {
    let inner: TaskProcess
    let folder: String

    func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
        // Claude Code's alone, by what made the run (Paperclip gives Gemini no word for it either).
        guard invocation.adapter == .claude else { return try inner.run(invocation, deadline: deadline, line: line) }
        var told = invocation
        told.arguments += ["--add-dir", folder]
        return try inner.run(told, deadline: deadline, line: line)
    }
}
