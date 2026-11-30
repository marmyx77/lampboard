// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/routes/agents.ts (`test-environment`: an unsaved draft, one-shot
// credentials) and ui/src/lib/agent-setup-fields.ts (`setupEfforts`) at dadbc495. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: a draft over a role that is there or over the
// team's own folder and account; nothing of it is kept. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A role tested as it would be, before it is saved (T-L13).
public enum RoleTrial {

    /// What of a role is said for the test: what it does not say is the saved role's, or
    /// the team's.
    public struct Draft: Equatable, Sendable {
        public var agent: AgentChoice?
        public var folder: String?
        public var model: String?
        public var effort: String?
        public var maxTurns: Int?
        public var command: String?
        /// Used for this test alone.
        public var credentials: [String: String] = [:]
        public init() {}
    }

    /// The variables that sign an agent in, and nothing else.
    static let credentials: Set<String> = ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN", "AWS_BEARER_TOKEN_BEDROCK", "OPENAI_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY"]
    static let fields: Set<String> = ["agent", "folder", "model", "effort", "maxTurns", "command", "credentials"]

    /// Read field by field: what it does not know, or is not what it should be, is said and
    /// nothing is run.
    public static func read(_ data: Data) -> Result<Draft, ProposalProblems> {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .failure(.init([#"not a JSON object: {"agent":…,"model":…}"#])) }
        var out: [String] = object.keys.filter { !fields.contains($0) }.sorted().map { "\($0) is not a field of a test" }
        var draft = Draft()
        func text(_ key: String) -> String? {
            guard let value = object[key], !(value is NSNull) else { return nil }
            guard let words = value as? String else { out.append("\(key) is text"); return nil }
            if words.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) { out.append("\(key) is one line"); return nil }
            return words
        }
        if let name = text("agent") {
            draft.agent = AgentChoice(rawValue: name)
            if draft.agent == nil { out.append("agent is one of \(AgentChoice.allCases.map(\.rawValue).joined(separator: ", "))") }
        }
        draft.folder = text("folder")
        if let folder = draft.folder, !folder.hasPrefix("/") { out.append("folder is absolute") }
        draft.model = text("model")
        draft.effort = text("effort")
        draft.command = text("command")
        if let command = draft.command, !command.hasPrefix("/") { out.append("command is absolute") }
        if let value = object["maxTurns"], !(value is NSNull) {
            if RoleProposal.isInteger(value), let n = (value as? NSNumber)?.intValue, n > 0 { draft.maxTurns = n } else { out.append("maxTurns is a whole number, at least 1") }
        }
        if let value = object["credentials"], !(value is NSNull) {
            if let keys = value as? [String: String] {
                for key in keys.keys.sorted() where !credentials.contains(key) { out.append("\(key) is not a sign-in variable: \(credentials.sorted().joined(separator: ", "))") }
                draft.credentials = keys
            } else { out.append("credentials is variables and their values") }
        }
        return out.isEmpty ? .success(draft) : .failure(.init(out))
    }

    // theirs: server/src/routes/agents.ts#testEnvironment at dadbc495
    /// The test's configuration: the saved one's with what the draft says over it. Of
    /// another agent, the saved model, effort and command are not its own.
    static func config(_ draft: Draft, over saved: ProbeConfig) -> ProbeConfig {
        var out = saved
        if let agent = draft.agent, agent != saved.agent {
            out.agent = agent
            out.model = ""
            out.effort = ""
            out.command = nil
        }
        out.folder = draft.folder ?? out.folder
        out.model = draft.model ?? out.model
        out.effort = draft.effort ?? out.effort
        out.maxTurns = draft.maxTurns ?? out.maxTurns
        out.command = draft.command ?? out.command
        out.environment.merge(draft.credentials) { $1 }
        return out
    }

    /// `lampd role test --draft -`.
    public static func test(paths: LampDPaths, project: String, role: String?, data: Data, hello: Bool, json: Bool, probe: RoleProbe, unsure: [String], caller: Caller) -> TeamCommand.Output {
        // A test of other settings than the role's spends, and with another's key: the person asks.
        if let why = PersonOnly.refusal(caller, to: "test a role that is not saved") { return .init(text: why, code: 2) }
        if hello, RegistroSwitches(paths: paths).stopped(project: project) {
            return .init(text: "\(project) is stopped: nothing is started (--no-hello tests without starting the agent)", code: 3)
        }
        let draft: Draft
        switch read(data) {
        case .success(let read): draft = read
        case .failure(let problems): return .init(text: problems.lines.joined(separator: "; "), code: 2)
        }
        let saved: ProbeConfig
        if let role {
            switch RoleCommand.config(paths: paths, project: project, role: role) {
            case .success(let found): saved = found.config
            case .failure(let error): return .init(text: "\(error)", code: 2)
            }
        } else {
            guard let team = TeamsConfig.load(paths.teamsFile).projects[project], let folder = team.folder else { return .init(text: "\(project) has no team in teams.json", code: 2) }
            saved = RoleCommand.base(team, agent: .claude, folder: folder, paths: paths)
        }
        var config = config(draft, over: saved)
        config.project = project
        if let no = RoleEfforts.refusal(config) { return .init(text: no, code: 2) }
        var result = probe.charged(to: paths).test(config, hello: hello)
        result.checks += unsure.map { EnvironmentCheck("run_environment_unsure", .warn, $0) }
        return .init(text: json ? RoleCommand.encoded(result) : RoleCommand.text(result, name: "\(project)/\(role ?? "a role not saved")"), code: RoleCommand.code(result))
    }
}

/// How hard an agent may be told to think, by its model (T-L29).
public enum RoleEfforts {

    // theirs: packages/adapters/claude-local/src/index.ts#claudeLocalReasoningEffortsForModel at dadbc495
    public static func claude(_ model: String) -> [String] {
        var id = model.trimmed.lowercased()
        if id.hasSuffix("[1m]") { id = String(id.dropLast(4)) }
        for prefix in ["us.", "eu.", "apac.", "global.", "jp.", "au."] where id.hasPrefix(prefix + "anthropic.") { id = String(id.dropFirst(prefix.count)) }
        if id.hasPrefix("anthropic.") { id = String(id.dropFirst("anthropic.".count)) }
        func matches(_ pattern: String) -> Bool { id.range(of: pattern, options: .regularExpression) != nil }
        if matches("^claude-haiku-") { return [] }
        if matches("^claude-(opus-5(-5)?|opus-4-[78]|sonnet-5(-5)?|fable-5(-[12])?)$") { return ["low", "medium", "high", "xhigh", "max"] }
        if matches("^claude-(opus|sonnet)-4-6(-v1)?$") { return ["low", "medium", "high", "max"] }
        return ["low", "medium", "high"]
    }

    // theirs: packages/adapters/codex-local/src/index.ts#codexLocalReasoningEffortsForModel at dadbc495
    public static func codex(_ model: String) -> [String] {
        switch model.trimmed.lowercased() {
        case "gpt-6.2-sol", "gpt-6.2-astra", "gpt-6-astra", "gpt-6.1-sol", "gpt-6-sol", "gpt-5.6-sol", "gpt-5.6-terra": return ["low", "medium", "high", "xhigh", "max", "ultra"]
        case "gpt-6-luna", "gpt-5.6-luna": return ["low", "medium", "high", "xhigh", "max"]
        default: return ["minimal", "low", "medium", "high", "xhigh"]
        }
    }

    /// Why this effort is not one of the model's; nil when it is, when none is said, or when
    /// which model runs is not said.
    static func refusal(_ config: ProbeConfig) -> String? {
        let effort = config.effort.trimmed, model = config.model.trimmed
        guard !effort.isEmpty else { return nil }
        let known: [String]
        switch config.agent {
        case .claude: known = model.isEmpty ? ["low", "medium", "high", "xhigh", "max"] : claude(model)
        case .codex: known = codex(model)
        default: return "\(config.agent.label) takes no effort"
        }
        if known.isEmpty { return "\(model) takes no effort" }
        return known.contains(effort) ? nil : "\(effort) is not an effort of \(model.isEmpty ? config.agent.label : model): \(known.joined(separator: ", "))"
    }
}
