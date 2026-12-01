// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/codex-local/src/server/execute.ts at dadbc495 (the prompt on
// standard input, one fresh start when the thread is unknown and nothing began, the
// noise of other threads out of standard error). MIT, Copyright (c) 2025 Paperclip
// AI. Changed: the person's own CODEX_HOME, never a copy of it; the runner's
// supervision. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// `codex exec` (E-C1…E-C7).
struct CodexAgent: AgentAdapter {
    var locate: ([String: String]) -> String? = { TaskRunner.locate("codex", environment: $0) }

    var descriptor: AgentDescriptor { AgentRegistry.builtIn.first { $0.type == .codex }! }

    /// The stream as it is read, from the thread that reads it.
    private final class Reading: @unchecked Sendable {
        private let lock = NSLock()
        private var reader = CodexStreamReader()
        func take(_ line: String) {
            lock.lock()
            defer { lock.unlock() }
            reader.feed(line)
        }
        var stream: CodexStreamReader {
            lock.lock()
            defer { lock.unlock() }
            return reader
        }
    }

    // theirs: packages/adapters/codex-local/src/server/execute.ts#execute at dadbc495
    func run(_ call: AgentCall) -> TaskResult {
        guard let codex = locate(call.environment) else { return unrun(call, "no codex on this machine") }
        let first = attempt(call, codex: codex)
        guard first.result.failure?.code == .unknownSession, let dead = call.spec.session else { return first.result }
        // Nothing had begun: the same task, whole, on a fresh thread, once.
        var fresh = call
        fresh.spec.session = nil
        fresh.spec.instructions = ClaudeRunner.note(.unknownSession) + "\n\n" + call.spec.instructions
        fresh.deadline = call.deadline > 0 ? max(1, call.deadline - call.now().timeIntervalSince(call.started)) : 0
        var second = attempt(fresh, codex: codex).result
        var evidence = second.run ?? RunEvidence()
        evidence.replacedSession = dead
        evidence.note("«\(dead)» could not be gone on from (\(RunErrorClass.unknownSession.rawValue)): a fresh session, once")
        second.run = evidence
        return second
    }

    static func prompt(_ spec: TaskSpec) -> String {
        [spec.appendSystemPrompt, spec.instructions].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// The folder, or one above it, is a repository.
    static func insideRepository(_ folder: String) -> Bool {
        var at = (folder as NSString).standardizingPath
        while true {
            if FileManager.default.fileExists(atPath: at + "/.git") { return true }
            let up = (at as NSString).deletingLastPathComponent
            if up == at || up.isEmpty { return false }
            at = up
        }
    }

    /// - Parameter more: words of `lampd`'s own, after the run's.
    static func invocation(_ call: AgentCall, codex: String, more: [String] = []) -> (invocation: TaskInvocation, notes: [String]) {
        var over: [String: String?] = [:]
        if let home = call.spec.configDir { over["CODEX_HOME"] = home }
        let given = RunEnvironment.child(of: call.environment, over: over, mark: "")
        let words = CodexInvocation.of(call.spec, environment: given, insideRepository: insideRepository(call.spec.folder), more: more)
        var limits = call.limits
        limits.inactivityGrace = RunInactivity.grace
        return (TaskInvocation(tool: codex, arguments: words.arguments, directory: call.spec.folder, environment: over,
                               input: Data(prompt(call.spec).utf8), limits: limits, adapter: .codex), words.notes)
    }

    // theirs: packages/adapters/codex-local/src/server/execute.ts#execute (runAttempt) at dadbc495
    func attempt(_ call: AgentCall, codex: String) -> (result: TaskResult, stream: CodexStreamReader) {
        let (invocation, notes) = Self.invocation(call, codex: codex)
        let reading = Reading()
        let output: TaskProcessOutput
        do {
            output = try call.process.run(invocation, deadline: call.deadline) { line in
                reading.take(line)
                return false
            }
        } catch {
            return (unrun(call, "\(error)", cause: RunFailureCause.of(error)), CodexStreamReader())
        }
        var stream = reading.stream
        // A process that tells no line as it comes is read from what it left.
        if stream.lines == 0 { stream = CodexStreamReader.read(output.stdout) }
        let environment = RunEnvironment.child(of: call.environment, over: invocation.environment, mark: "")
        var result = CodexTaskRun.result(spec: call.spec, stream: stream, stderr: output.stderr, exitCode: output.status, signal: output.signal,
                                         startedAt: call.started, endedAt: call.now(),
                                         interruption: TaskRunner.interruption(output, deadline: call.deadline, limits: call.limits),
                                         account: TaskRunner.account(call.spec), known: call.secrets())
        var evidence = result.run ?? RunEvidence()
        evidence.cleanup = output.cleanup
        evidence.invocation = RunInvocation(tool: codex, arguments: RunInvocation.kept(invocation.arguments), directory: call.spec.folder,
                                            variables: environment.keys.sorted(), home: call.environment["HOME"],
                                            configDir: environment["CODEX_HOME"], promptCharacters: invocation.input.count)
        evidence.systemPrompt = SystemPrompt.fingerprint(call.spec.appendSystemPrompt)
        if stream.lines > 0 { evidence.billing = RunBilling.codex(environment) }
        for note in notes { evidence.note(note) }
        if FileManager.default.fileExists(atPath: call.spec.folder + "/AGENTS.md") { evidence.note("Codex reads the folder's AGENTS.md by itself") }
        if CodexInvocation.leavesSandbox(call.spec) { evidence.note("no sandbox and no approvals: the spec asked for it") }
        result.run = evidence.isEmpty ? nil : evidence
        return (result, stream)
    }
}
