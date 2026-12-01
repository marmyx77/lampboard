import Foundation
import LampBoardCore

/// Claude Code headless (`ClaudeRunner`).
struct ClaudeAgent: AgentAdapter {
    var descriptor: AgentDescriptor { AgentRegistry.builtIn.first { $0.type == .claude }! }

    func run(_ call: AgentCall) -> TaskResult {
        guard let claude = call.claude else { return unrun(call, "no claude on this machine", cause: "agent_missing") }
        if let said = call.spec.text(ClaudeEngine.setting), ClaudeEngine(rawValue: said) == nil {
            return unrun(call, "settings.\(ClaudeEngine.setting) is acp or cli")
        }
        var runner = ClaudeRunner(spec: call.spec, process: call.process, claude: claude, deadline: call.deadline, limits: call.limits,
                                  started: call.started, now: call.now, checkpoint: call.checkpoint, history: call.history, mailbox: call.mailbox,
                                  poisoned: call.poisoned, installed: call.installed)
        // ACP unless the CLI is said; one that cannot start is never run on the other (E-N8).
        if ClaudeEngine.selection(call.spec).engine == .acp {
            switch launch(call) {
            case .failure(let unavailable): return unrun(call, unavailable.description, cause: AcpLaunch.cause)
            case .success(let found): runner.acp = found
            }
        }
        return runner.run()
    }

    /// How the ACP engine is found: injected, so a test runs its own bridge.
    var launch: (AgentCall) -> Result<AcpLaunch, AcpUnavailable> = { call in
        AcpLaunch.find(lampd: call.lampd, environment: call.environment)
    }
}

/// A command of the person's, that speaks the executor's contract.
struct CommandAgent: AgentAdapter {
    var descriptor: AgentDescriptor { AgentRegistry.builtIn.first { $0.type == .command }! }

    func run(_ call: AgentCall) -> TaskResult {
        guard let command = call.spec.command else { return unrun(call, "the command adapter needs command, an absolute path") }
        return Self.run(call, command: command)
    }

    static func run(_ call: AgentCall, command: String) -> TaskResult {
        TaskRunner.runCommand(call.spec, command: command, process: call.process, deadline: call.deadline, limits: call.limits,
                              started: call.started, now: call.now)
    }
}
