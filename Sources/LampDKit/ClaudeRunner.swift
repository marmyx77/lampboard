import Foundation
import LampBoardCore

/// One headless Claude Code run (D217): started, read while it goes, judged; and
/// when the session it was to go on from is dead, started once more on a fresh
/// one, in the same run.
struct ClaudeRunner {
    let spec: TaskSpec
    let process: TaskProcess
    let claude: String
    let deadline: TimeInterval
    let limits: RunLimits
    let started: Date
    let now: () -> Date
    /// Where what it spent so far is written while it goes.
    var checkpoint: ((UsageCheckpoint) throws -> Void)?

    /// The stream as it is read, from the thread that reads it.
    final class Reading: @unchecked Sendable {
        private let lock = NSLock()
        private var reader: ClaudeStreamReader
        private var pace = CheckpointPace()
        private let save: ((UsageCheckpoint) throws -> Void)?
        /// The checkpoint could not be written: said once, at the end.
        private(set) var unsaved: String?

        init(folder: String, save: ((UsageCheckpoint) throws -> Void)?) {
            reader = ClaudeStreamReader(folder: folder)
            self.save = save
        }

        /// Takes a line; whether the run is past its budget.
        func take(_ line: String, budget: Int?) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            reader.feed(line)
            if let save, let due = pace.due(reader, now: Date()) {
                do { try save(due) } catch { unsaved = "\(error)" }
            }
            guard let budget else { return false }
            return reader.running.total > budget
        }

        var stream: ClaudeStreamReader {
            lock.lock()
            defer { lock.unlock() }
            return reader
        }
    }

    func run() -> TaskResult {
        let first = attempt(spec, deadline: deadline)
        guard let code = first.result.failure?.code, code.healsWithFreshSession, !first.worked,
              let dead = SessionId.resumable(spec.session, adapter: .claude), first.interrupted == false else { return first.result }
        // What it was to go on from is gone: the same task, whole, on a fresh
        // session. Nothing had been done, and it is done once.
        var fresh = spec
        fresh.session = nil
        fresh.instructions = Self.note(code) + "\n\n" + spec.instructions
        let left = deadline > 0 ? max(1, deadline - now().timeIntervalSince(started)) : 0
        var second = attempt(fresh, deadline: left).result
        var evidence = second.run ?? RunEvidence()
        evidence.replacedSession = dead
        evidence.note("«\(dead)» could not be gone on from (\(code.rawValue)): a fresh session, once")
        second.run = evidence
        return second
    }

    static func note(_ code: RunErrorClass) -> String {
        let why: String
        switch code {
        case .poisonedSession: why = "the provider refuses it"
        case .imageProcessing: why = "it holds an image that cannot be read"
        default: why = "it does not exist any more"
        }
        return "Your previous conversation could not be gone on from: \(why). This is a fresh one, and you remember nothing of it."
    }

    func attempt(_ spec: TaskSpec, deadline: TimeInterval) -> (result: TaskResult, worked: Bool, interrupted: Bool) {
        let account = TaskRunner.account(spec)
        let reading = Reading(folder: spec.folder, save: checkpoint)
        let output: TaskProcessOutput
        do {
            output = try process.run(TaskRunner.invocation(spec, claude: claude, limits: limits), deadline: deadline) { line in
                reading.take(line, budget: spec.tokenBudget)
            }
        } catch {
            return (ClaudeTaskRun.result(spec: spec, stdout: "", stderr: "", exitCode: -1, startedAt: started, endedAt: now(),
                                         interruption: .couldNotStart("\(error)", cause: RunFailureCause.of(error)), account: account), false, true)
        }
        var stream = reading.stream
        // A process that tells no line as it comes is read from what it left.
        if stream.lines == 0 { stream = ClaudeStreamReader.read(output.stdout, folder: spec.folder) }
        let interruption = TaskRunner.interruption(output, deadline: deadline, limits: limits)
        var result = ClaudeTaskRun.result(spec: spec, stream: stream, stderr: output.stderr, exitCode: output.status, signal: output.signal,
                                          startedAt: started, endedAt: now(), interruption: interruption, account: account, known: TaskRunner.secrets)
        var evidence = result.run ?? RunEvidence()
        evidence.cleanup = output.cleanup
        if stream.lines > 0 {
            evidence.billing = RunBilling.claude(RunEnvironment.child(of: ProcessInfo.processInfo.environment, over: [:], mark: ""), keySource: stream.keySource)
        }
        if let session = spec.session, SessionId.resumable(session, adapter: .claude) == nil {
            evidence.note("«\(SessionId.display(session) ?? "")» is no Claude session id: it was not resumed")
        }
        if let unsaved = reading.unsaved { evidence.note("what it spent could not be kept while it went: \(unsaved)") }
        result.run = evidence.isEmpty ? nil : evidence
        return (result, stream.worked, interruption != nil)
    }
}

extension TaskRunner {
    /// Why the runner stopped it, the first reason there is.
    static func interruption(_ output: TaskProcessOutput, deadline: TimeInterval, limits: RunLimits) -> ClaudeTaskRun.Interruption? {
        if let asked = output.asked { return .asked(signal: asked) }
        if output.timedOut { return .timedOut(seconds: Int(deadline.rounded())) }
        if output.inactive { return .inactive(seconds: Int((limits.inactivity ?? 0).rounded())) }
        return output.stopped ? .overBudget : nil
    }
}
