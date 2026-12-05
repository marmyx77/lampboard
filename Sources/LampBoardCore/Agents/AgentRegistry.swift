// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/adapters/registry.ts at dadbc495 (`registerServerAdapter`,
// `unregisterServerAdapter`, `requireServerAdapter`, `findServerAdapter`,
// `listServerAdapters`). MIT, Copyright (c) 2025 Paperclip AI. Changed: a value
// with no shared state; an agent from a folder never takes the name of one of
// `lampd`'s own. See Ported/PAPERCLIP.md.
import Foundation

/// The agents the executor can run on a machine (E-P4, D262): `lampd`'s own and
/// the folders'. An agent is one entry here and one runner in `lampd`.
public struct AgentRegistry: Equatable, Sendable {
    public private(set) var all: [AgentDescriptor]

    public init(_ all: [AgentDescriptor] = AgentRegistry.builtIn) { self.all = all }

    // theirs: server/src/adapters/registry.ts#findServerAdapter at dadbc495
    public func find(_ type: TaskAdapter) -> AgentDescriptor? { all.first { $0.type == type } }

    // theirs: server/src/adapters/registry.ts#requireServerAdapter at dadbc495
    /// The agent, or why there is none by that name.
    public func require(_ type: TaskAdapter) -> Result<AgentDescriptor, TaskSpecError> {
        if let found = find(type) { return .success(found) }
        return .failure(TaskSpecError(message: "no agent called «\(type.rawValue)» here: there are \(all.map(\.type.rawValue).joined(separator: ", "))"))
    }

    // theirs: server/src/adapters/registry.ts#registerServerAdapter at dadbc495
    /// Why an agent cannot be added, or nil when it was.
    public mutating func add(_ agent: AgentDescriptor) -> String? {
        guard TaskAdapter.isName(agent.type.rawValue) else { return "«\(agent.type.rawValue)» is no agent's name" }
        if let known = find(agent.type) {
            return known.isBuiltIn ? "\(agent.type.rawValue) is one of lampd's own agents" : "\(agent.type.rawValue) is already there, from \(known.folder ?? "")"
        }
        all.append(agent)
        return nil
    }

    // theirs: server/src/adapters/registry.ts#unregisterServerAdapter at dadbc495
    /// Whether it was there to take away; one of `lampd`'s own is not taken.
    @discardableResult
    public mutating func remove(_ type: TaskAdapter) -> Bool {
        guard let known = find(type), !known.isBuiltIn else { return false }
        all.removeAll { $0.type == type }
        return true
    }

    /// Why this spec cannot run on this machine, or nil.
    public func problem(_ spec: TaskSpec) -> String? {
        if let problem = spec.problem { return problem }
        switch require(spec.adapter) {
        case .failure(let error): return error.message
        case .success(let agent):
            // Its own agents' rules are already in the spec's.
            return agent.isBuiltIn ? nil : agent.problem(spec)
        }
    }

    /// Whether the executor starts it, by the name a role's file gives its agent.
    public func find(role agent: RoleSettings.Agent) -> AgentDescriptor? {
        switch agent {
        case .claude, .consult: return find(.claude)
        case .command: return find(.command)
        case .codex, .gemini, .antigravity, .opencode, .nous: return find(TaskAdapter(rawValue: agent.rawValue))
        }
    }

    // MARK: lampd's own

    static let claude = AgentDescriptor(.claude, "Claude Code", program: "claude",
        capabilities: [.resume, .model, .effort, .maxTurns, .tokenBudget, .systemPrompt, .configDir],
        settings: [AgentSetting(ClaudeEngine.setting, .string, "Engine", values: ClaudeEngine.allCases.map(\.rawValue)),
                   AgentSetting(ClaudeSetup.setting, .string, "Setup", values: ClaudeSetup.allCases.map(\.rawValue))],
        models: ClaudeModels.known, efforts: ClaudeModelGate.efforts,
        session: .uuid, sessionManagement: .init(resumes: true, compacts: true, rotates: true), manual: .flag, test: .hello, streams: true)
    /// Its own executable decides what it takes: the whole spec is its input.
    static let command = AgentDescriptor(.command, "Your command", capabilities: AgentDescriptor.Capability.allCases, efforts: ClaudeModelGate.efforts,
        session: .word, sessionManagement: .init(resumes: true))
    static let process = AgentDescriptor(.process, "A program", settings: PlainTaskRun.settings)
    static let http = AgentDescriptor(.http, "An address", settings: HTTPTaskRun.settings, manual: .prompt, test: .address)
    static let codex = AgentDescriptor(.codex, "Codex", program: "codex",
        capabilities: [.resume, .model, .effort, .tokenBudget, .systemPrompt, .configDir], settings: CodexInvocation.settings,
        models: CodexModels.known, efforts: CodexModels.allEfforts, session: .uuid,
        sessionManagement: .init(resumes: true, compacts: true), manual: .prompt, test: .hello, streams: true)

    /// Gemini CLI (T-L10): the prompt as its last word, Paperclip's approvals and sandbox.
    static let gemini = AgentDescriptor(.gemini, "Gemini CLI", program: "gemini",
        capabilities: [.resume, .model, .tokenBudget, .systemPrompt], settings: GeminiInvocation.settings,
        models: GeminiInvocation.known, session: .uuid, sessionManagement: .init(resumes: true), manual: .prompt, test: .hello, streams: true)

    public static let builtIn = [claude, command, process, http, codex, gemini, nous]
}
