import Foundation
import LampBoardCore

/// The `command` adapter's run.
extension TaskRunner {
    static func runCommand(_ spec: TaskSpec, command: String, process: TaskProcess, deadline: TimeInterval,
                           started: Date, now: () -> Date) -> TaskResult {
        func unrun(_ why: String) -> TaskResult {
            CommandTaskRun.result(spec: spec, stdout: "", stderr: "", exitCode: -1, startedAt: started, endedAt: now(),
                                  interruption: .couldNotStart(why), account: account(spec))
        }
        guard FileManager.default.isExecutableFile(atPath: command) else { return unrun("\(command) is not an executable here") }
        let output: TaskProcessOutput
        do {
            output = try process.run(commandInvocation(spec, command: command), deadline: deadline) { _ in false }
        } catch {
            return unrun("\(error)")
        }
        let interruption: ClaudeTaskRun.Interruption? = output.timedOut ? .timedOut(seconds: Int(deadline.rounded())) : nil
        return CommandTaskRun.result(spec: spec, stdout: output.stdout, stderr: output.stderr, exitCode: output.status,
                                     startedAt: started, endedAt: now(), interruption: interruption, account: account(spec))
    }
}
