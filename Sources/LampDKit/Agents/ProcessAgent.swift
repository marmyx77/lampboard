// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/adapters/process/execute.ts at dadbc495. MIT, Copyright (c) 2025
// Paperclip AI. Changed: the instructions on standard input, the runner's own
// supervision. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// Any program (E-P1).
struct ProcessAgent: AgentAdapter {
    static let taskVariable = "LAMPBOARD_TASK_ID"
    static let runVariable = "LAMPBOARD_RUN_ID"

    var descriptor: AgentDescriptor { AgentRegistry.builtIn.first { $0.type == .process }! }

    /// The command line: the program, the words the spec gives it, the instructions
    /// on standard input; the run's own variables over the spec's.
    static func invocation(_ call: AgentCall, command: String) -> TaskInvocation {
        var environment: [String: String?] = PlainTaskRun.environment(call.spec)
        environment[taskVariable] = call.spec.id
        environment[runVariable] = .some(call.run)
        var limits = call.limits
        limits.grace = call.spec.number("graceSeconds") ?? PlainTaskRun.grace
        return TaskInvocation(tool: command, arguments: call.spec.list("args"), directory: call.spec.folder, environment: environment,
                              input: Data(call.spec.instructions.utf8), limits: limits)
    }

    // theirs: server/src/adapters/process/execute.ts#execute at dadbc495
    func run(_ call: AgentCall) -> TaskResult {
        guard let command = call.spec.command else { return unrun(call, "the process adapter needs command, an absolute path") }
        guard FileManager.default.isExecutableFile(atPath: command) else { return unrun(call, "\(command) is not an executable here") }
        let output: TaskProcessOutput
        do {
            output = try call.process.run(Self.invocation(call, command: command), deadline: call.deadline) { _ in false }
        } catch {
            return unrun(call, "\(error)", cause: RunFailureCause.of(error))
        }
        var result = PlainTaskRun.result(spec: call.spec, stdout: output.stdout, stderr: output.stderr, exitCode: output.status, signal: output.signal,
                                         startedAt: call.started, endedAt: call.now(),
                                         interruption: TaskRunner.interruption(output, deadline: call.deadline, limits: call.limits),
                                         account: TaskRunner.account(call.spec), known: call.secrets(PlainTaskRun.environment(call.spec)))
        if let cleanup = output.cleanup {
            var evidence = result.run ?? RunEvidence()
            evidence.cleanup = cleanup
            result.run = evidence
        }
        return result
    }
}
