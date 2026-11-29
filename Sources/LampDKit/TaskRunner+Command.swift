import Foundation
import LampBoardCore

/// The `command` adapter's run.
extension TaskRunner {
    /// What this process was given and a run of it must not say.
    static var secrets: [String] { SecretRedaction.secrets(of: ProcessInfo.processInfo.environment) }

    static func runCommand(_ spec: TaskSpec, command: String, process: TaskProcess, deadline: TimeInterval, limits: RunLimits,
                           started: Date, now: () -> Date) -> TaskResult {
        func unrun(_ why: String, cause: String? = nil) -> TaskResult {
            CommandTaskRun.result(spec: spec, stdout: "", stderr: "", exitCode: -1, startedAt: started, endedAt: now(),
                                  interruption: .couldNotStart(why, cause: cause), account: account(spec))
        }
        guard FileManager.default.isExecutableFile(atPath: command) else { return unrun("\(command) is not an executable here", cause: "agent_missing") }
        let output: TaskProcessOutput
        do {
            output = try process.run(commandInvocation(spec, command: command, limits: limits), deadline: deadline) { _ in false }
        } catch {
            return unrun("\(error)", cause: RunFailureCause.of(error))
        }
        let interruption = TaskRunner.interruption(output, deadline: deadline, limits: limits)
        var result = CommandTaskRun.result(spec: spec, stdout: output.stdout, stderr: output.stderr, exitCode: output.status,
                                     startedAt: started, endedAt: now(), interruption: interruption, account: account(spec), known: secrets)
        var evidence = result.run ?? RunEvidence()
        output.notes.forEach { evidence.note($0) }
        evidence.cleanup = output.cleanup
        if case .asked(let signal)? = interruption { evidence.askedBy = RunFailureCause.signalName(signal) }
        if case .overBudget? = interruption { evidence.stoppedBy = RunEvidence.budget }
        result.run = evidence.isEmpty ? nil : evidence
        return result
    }
}
