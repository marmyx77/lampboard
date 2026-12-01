// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/gemini-local/src/server/execute.ts at dadbc495 (the prompt as
// `--prompt`, a headless environment, one fresh start when the session cannot be
// resumed). MIT, Copyright (c) 2025 Paperclip AI. Changed: the runner's
// supervision; no links are made in the person's own ~/.gemini, so a role's skills are
// not given to it yet, and its run says so (`bundled`). See Ported/PAPERCLIP.md.
// T-L10.
import Foundation
import LampBoardCore

/// `gemini --output-format stream-json` (T-L10).
struct GeminiAgent: AgentAdapter {
    var locate: ([String: String]) -> String? = { TaskRunner.locate("gemini", environment: $0) }

    var descriptor: AgentDescriptor { AgentRegistry.builtIn.first { $0.type == .gemini }! }

    // theirs: packages/adapters/gemini-local/src/server/execute.ts#execute at dadbc495
    func run(_ call: AgentCall) -> TaskResult {
        guard let gemini = locate(call.environment) else { return unrun(call, "no gemini on this machine") }
        let first = attempt(call, gemini: gemini)
        guard let dead = call.spec.session, first.failure?.code == .unknownSession else { return first }
        // The session cannot be gone on from: the same task, whole, on a fresh one, once.
        var fresh = call
        fresh.spec.session = nil
        fresh.spec.instructions = ClaudeRunner.note(.unknownSession) + "\n\n" + call.spec.instructions
        fresh.deadline = call.deadline > 0 ? max(1, call.deadline - call.now().timeIntervalSince(call.started)) : 0
        var second = attempt(fresh, gemini: gemini)
        var evidence = second.run ?? RunEvidence()
        evidence.replacedSession = dead
        evidence.note("«\(dead)» could not be gone on from (\(RunErrorClass.unknownSession.rawValue)): a fresh session, once")
        second.run = evidence
        return second
    }

    static func prompt(_ spec: TaskSpec) -> String { CodexAgent.prompt(spec) }

    static func invocation(_ call: AgentCall, gemini: String) -> TaskInvocation {
        let over = GeminiInvocation.headless(call.environment)
        let resume = AgentRegistry.builtIn.first { $0.type == .gemini }?.resumable(call.spec.session)
        var limits = call.limits
        limits.inactivityGrace = RunInactivity.grace
        return TaskInvocation(tool: gemini, arguments: GeminiInvocation.arguments(call.spec, prompt: prompt(call.spec), resume: resume),
                              directory: call.spec.folder, environment: over, input: Data(), limits: limits, adapter: .gemini)
    }

    func attempt(_ call: AgentCall, gemini: String) -> TaskResult {
        let invocation = Self.invocation(call, gemini: gemini)
        let output: TaskProcessOutput
        do {
            output = try call.process.run(invocation, deadline: call.deadline) { _ in false }
        } catch {
            return unrun(call, "\(error)", cause: RunFailureCause.of(error))
        }
        let environment = RunEnvironment.child(of: call.environment, over: invocation.environment, mark: "")
        var result = GeminiTaskRun.result(spec: call.spec, stream: GeminiStreamReader.read(output.stdout), stdout: output.stdout, stderr: output.stderr,
                                          exitCode: output.status, signal: output.signal, startedAt: call.started, endedAt: call.now(),
                                          interruption: TaskRunner.interruption(output, deadline: call.deadline, limits: call.limits),
                                          account: TaskRunner.account(call.spec), known: call.secrets())
        var evidence = result.run ?? RunEvidence()
        evidence.cleanup = output.cleanup
        // The prompt is a word of its command line: its length is kept, never its text.
        evidence.invocation = RunInvocation(tool: gemini, arguments: RunInvocation.kept(Array(invocation.arguments.dropLast()) + ["<prompt>"]),
                                            directory: call.spec.folder, variables: environment.keys.sorted(), home: call.environment["HOME"], configDir: nil,
                                            promptCharacters: invocation.arguments.last?.count ?? 0)
        evidence.systemPrompt = SystemPrompt.fingerprint(call.spec.appendSystemPrompt)
        evidence.billing = GeminiInvocation.billing(environment)
        result.run = evidence
        return result
    }
}
