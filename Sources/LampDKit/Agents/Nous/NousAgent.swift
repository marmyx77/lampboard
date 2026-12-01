// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/hermes/src/server/execute.ts at dadbc495 (`execute`: the
// provider resolved before the run, the prompt as `-q`, the overlay in
// HERMES_EPHEMERAL_SYSTEM_PROMPT, one attempt: a failed resume is never begun
// again). MIT, Copyright (c) 2025 Paperclip AI. Changed: the runner's supervision;
// its program may be named by the role's settings, and is granted as it is.
// See Ported/PAPERCLIP.md.
// E-H1…E-H7.
import Foundation
import LampBoardCore

/// Hermes Agent, Nous Research's agent: `hermes chat`, or its API server (E-H6).
struct NousAgent: AgentAdapter {
    var locate: ([String: String]) -> String? = { TaskRunner.locate(NousNames.program, environment: $0) }
    var gateway = NousGatewayRun()

    var descriptor: AgentDescriptor { AgentRegistry.builtIn.first { $0.type == .nous }! }

    // theirs: packages/adapters/hermes/src/server/execute.ts#execute at dadbc495
    func run(_ call: AgentCall) -> TaskResult {
        if call.spec.text("gateway") != nil { return gateway.run(call) }
        let program: String
        if let own = call.spec.text("program") {
            guard TaskRunner.isProgram(own) else { return unrun(call, "\(own) is not a program here") }
            program = own
        } else {
            guard let found = locate(call.environment) else { return unrun(call, "no \(NousNames.program) on this machine") }
            program = found
        }
        if let why = NousInvocation.tooLong(call.spec.instructions) { return unrun(call, why, cause: "\(NousNames.word)_prompt_too_long") }
        let (invocation, provider) = Self.invocation(call, program: program)
        let output: TaskProcessOutput
        do {
            output = try call.process.run(invocation, deadline: call.deadline) { _ in false }
        } catch {
            return unrun(call, "\(error)", cause: RunFailureCause.of(error))
        }
        let environment = RunEnvironment.child(of: call.environment, over: invocation.environment, mark: "")
        var result = NousTaskRun.result(spec: call.spec, stdout: output.stdout, stderr: output.stderr, exitCode: output.status, signal: output.signal,
                                        startedAt: call.started, endedAt: call.now(),
                                        interruption: TaskRunner.interruption(output, deadline: call.deadline, limits: call.limits),
                                        provider: provider.provider, account: TaskRunner.account(call.spec), known: call.secrets())
        var evidence = result.run ?? RunEvidence()
        evidence.cleanup = output.cleanup
        // The prompt is a word of its command line: its length is kept, never its text.
        var kept = invocation.arguments
        if kept.count > 2 { kept[2] = "<prompt>" }
        evidence.invocation = RunInvocation(tool: program, arguments: RunInvocation.kept(kept), directory: call.spec.folder, variables: environment.keys.sorted(),
                                            home: call.environment["HOME"], configDir: environment[NousNames.home], promptCharacters: call.spec.instructions.count)
        evidence.systemPrompt = SystemPrompt.fingerprint(call.spec.appendSystemPrompt)
        evidence.note("provider \(provider.provider), from \(provider.from)")
        result.run = evidence
        return result
    }

    /// The environment it is given over the run's own: its folder, and its overlay made afresh.
    static func environment(_ call: AgentCall) -> [String: String?] {
        var over: [String: String?] = [:]
        if let home = call.spec.configDir { over[NousNames.home] = home }
        over[NousNames.overlay] = NousInvocation.overlay(operator: call.environment[NousNames.overlay], system: call.spec.appendSystemPrompt,
                                                         contract: AgentManual.contract)
        return over
    }

    static func invocation(_ call: AgentCall, program: String) -> (TaskInvocation, (provider: String, from: String)) {
        let over = environment(call)
        let given = RunEnvironment.child(of: call.environment, over: over, mark: "")
        // Its own config is read only when the role names no provider (theirs: detection is not needed then).
        let explicit = call.spec.text("provider")
        let provider = NousProvider.resolve(explicit: explicit, detected: explicit == nil ? NousProvider.detect(given) : nil,
                                            model: NousInvocation.model(call.spec) ?? "auto")
        let resume = AgentRegistry.builtIn.first { $0.type == .nous }?.resumable(call.spec.session)
        var limits = call.limits
        limits.inactivityGrace = RunInactivity.grace
        return (TaskInvocation(tool: program, arguments: NousInvocation.arguments(call.spec, prompt: call.spec.instructions, provider: provider.provider, resume: resume),
                               directory: call.spec.folder, environment: over, input: Data(), limits: limits, adapter: .nous), provider)
    }
}
