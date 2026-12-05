import Foundation

/// What a task asks.
public struct TaskSpec: Codable, Sendable, Equatable {
    public var id: String
    public var adapter: TaskAdapter
    /// The folder the agent works in: an absolute path.
    public var folder: String
    public var instructions: String
    /// A session to resume, or nil for a fresh one.
    public var session: String?
    public var maxTurns: Int?
    /// Tokens the run may spend: input, cache written and output together, the
    /// cache read apart (`TaskTokens.total`, D423), each message counted once.
    /// Past it the run is stopped.
    public var tokenBudget: Int?
    /// The account's configuration folder (`CLAUDE_CONFIG_DIR` for Claude Code).
    public var configDir: String?
    /// For `command` and `process`, and only for them: the absolute path of the
    /// executable that runs the task.
    public var command: String?
    /// Seconds it may take, 0 for no end; nil is the executor's hour.
    public var timeoutSeconds: Int?
    /// Seconds with neither output nor work after which it is stopped, 0 for
    /// never; nil is half an hour.
    public var inactivitySeconds: Int?
    /// The model, and how hard it thinks; nil is the account's own choice.
    public var model: String?
    public var effort: String?
    /// Added to the end of Claude Code's system prompt (`SystemPrompt`): another
    /// text than the session's own starts a fresh one.
    public var appendSystemPrompt: String?
    /// The person may speak to its runs while they go (`RunMail`). Off when nothing
    /// is said: how Claude Code takes it was read in the binary, and not run.
    public var steer: Bool?
    /// Where its runs write the plan they make first, in its folder (A-I43).
    public var planFile: String?
    /// What its agent takes and no other does (`AgentDescriptor.settings`).
    public var settings: [String: Engine.JSON]?
    /// Why it was woken and what for, as the agents read it (`WakePayload`).
    public var wake: WakePayload?

    public init(id: String, adapter: TaskAdapter, folder: String, instructions: String, session: String? = nil,
                maxTurns: Int? = nil, tokenBudget: Int? = nil, configDir: String? = nil, command: String? = nil,
                timeoutSeconds: Int? = nil, inactivitySeconds: Int? = nil, model: String? = nil, effort: String? = nil,
                appendSystemPrompt: String? = nil, steer: Bool? = nil, planFile: String? = nil, settings: [String: Engine.JSON]? = nil, wake: WakePayload? = nil) {
        self.id = id
        self.adapter = adapter
        self.folder = folder
        self.instructions = instructions
        self.session = session
        self.maxTurns = maxTurns
        self.tokenBudget = tokenBudget
        self.configDir = configDir
        self.command = command
        self.timeoutSeconds = timeoutSeconds
        self.inactivitySeconds = inactivitySeconds
        self.model = model
        self.effort = effort
        self.appendSystemPrompt = appendSystemPrompt
        self.steer = steer
        self.planFile = planFile
        self.settings = settings
        self.wake = wake
    }

    enum CodingKeys: String, CodingKey {
        case id, adapter, folder, instructions, session, maxTurns, tokenBudget, configDir, command, timeoutSeconds, inactivitySeconds, model, effort, appendSystemPrompt, steer, planFile, settings, wake
    }

    /// Every field written, a missing value as `null`: the other adapters read
    /// the same keys.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(adapter, forKey: .adapter)
        try c.encode(folder, forKey: .folder)
        try c.encode(instructions, forKey: .instructions)
        try c.encodeOrNull(session, forKey: .session)
        try c.encodeOrNull(maxTurns, forKey: .maxTurns)
        try c.encodeOrNull(tokenBudget, forKey: .tokenBudget)
        try c.encodeOrNull(configDir, forKey: .configDir)
        try c.encodeOrNull(command, forKey: .command)
        try c.encodeOrNull(timeoutSeconds, forKey: .timeoutSeconds)
        try c.encodeOrNull(inactivitySeconds, forKey: .inactivitySeconds)
        try c.encodeOrNull(model, forKey: .model)
        try c.encodeOrNull(effort, forKey: .effort)
        try c.encodeOrNull(appendSystemPrompt, forKey: .appendSystemPrompt)
        try c.encodeOrNull(steer, forKey: .steer)
        try c.encodeOrNull(planFile, forKey: .planFile)
        try c.encodeOrNull(settings, forKey: .settings)
        try c.encodeOrNull(wake, forKey: .wake)
    }

    /// Why this task cannot run, or nil.
    public var problem: String? {
        if id.trimmingCharacters(in: .whitespaces).isEmpty { return "a task needs an id" }
        if !folder.hasPrefix("/") { return "folder must be an absolute path" }
        if instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "a task needs instructions" }
        if let maxTurns, maxTurns < 1 { return "maxTurns must be at least 1" }
        if let tokenBudget, tokenBudget < 1 { return "tokenBudget must be at least 1" }
        if let model, model.range(of: #"^[A-Za-z0-9][A-Za-z0-9._:/\[\]-]{0,199}$"#, options: .regularExpression) == nil { return "model is a model's name" }
        if let planFile {
            let parts = planFile.split(separator: "/", omittingEmptySubsequences: false)
            if planFile.hasPrefix("/") || planFile.utf8.count > 512 || parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
                || planFile.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) { return "planFile is a file of its folder, or null" }
        }
        if steer == true, adapter != .claude { return "steer is Claude Code's" }
        if let appendSystemPrompt, let problem = SystemPrompt.problem(appendSystemPrompt) { return problem }
        if let timeoutSeconds, timeoutSeconds != 0, !(10...7 * 86_400).contains(timeoutSeconds) {
            return "timeoutSeconds is 0 for none, or from 10 s to 7 days"
        }
        if let inactivitySeconds, inactivitySeconds != 0, !(60...86_400).contains(inactivitySeconds) {
            return "inactivitySeconds is 0 for never, or from a minute to a day"
        }
        if let configDir, !configDir.hasPrefix("/") { return "configDir must be an absolute path" }
        if let session, session.trimmingCharacters(in: .whitespaces).isEmpty { return "session is a session id or null" }
        let takesCommand = adapter == .command || adapter == .process
        if takesCommand, command?.hasPrefix("/") != true { return "the \(adapter.rawValue) adapter needs command, an absolute path" }
        if !takesCommand, command != nil { return "command is for the command adapter only" }
        guard TaskAdapter.isName(adapter.rawValue) else { return "adapter is an agent's name" }
        // Whether there is an agent by a name of a folder's is the machine's to say.
        guard let own = AgentRegistry.builtIn.first(where: { $0.type == adapter }) else { return nil }
        if let problem = own.problem(self) { return problem }
        switch adapter {
        case .process: return PlainTaskRun.problem(self)
        case .http: return HTTPTaskRun.problem(self)
        case .codex: return CodexInvocation.problem(self)
        case .gemini: return GeminiInvocation.problem(self)
        case .nous: return NousInvocation.problem(self)
        default: return nil
        }
    }
}
