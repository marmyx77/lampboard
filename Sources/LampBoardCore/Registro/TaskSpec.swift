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
    /// Tokens the run may spend: input, cache written, cache read and output
    /// together, each message counted once. Past it the run is stopped.
    public var tokenBudget: Int?
    /// The account's configuration folder (`CLAUDE_CONFIG_DIR` for Claude Code).
    public var configDir: String?
    /// For the `command` adapter, and only for it: the absolute path of the
    /// executable that runs the task.
    public var command: String?
    /// Seconds it may take, 0 for no end; nil is the executor's hour.
    public var timeoutSeconds: Int?

    public init(id: String, adapter: TaskAdapter, folder: String, instructions: String, session: String? = nil,
                maxTurns: Int? = nil, tokenBudget: Int? = nil, configDir: String? = nil, command: String? = nil,
                timeoutSeconds: Int? = nil) {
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
    }

    enum CodingKeys: String, CodingKey {
        case id, adapter, folder, instructions, session, maxTurns, tokenBudget, configDir, command, timeoutSeconds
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
    }

    /// Why this task cannot run, or nil.
    public var problem: String? {
        if id.trimmingCharacters(in: .whitespaces).isEmpty { return "a task needs an id" }
        if !folder.hasPrefix("/") { return "folder must be an absolute path" }
        if instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "a task needs instructions" }
        if let maxTurns, maxTurns < 1 { return "maxTurns must be at least 1" }
        if let tokenBudget, tokenBudget < 1 { return "tokenBudget must be at least 1" }
        if let timeoutSeconds, timeoutSeconds != 0, !(10...7 * 86_400).contains(timeoutSeconds) {
            return "timeoutSeconds is 0 for none, or from 10 s to 7 days"
        }
        if let configDir, !configDir.hasPrefix("/") { return "configDir must be an absolute path" }
        if let session, session.trimmingCharacters(in: .whitespaces).isEmpty { return "session is a session id or null" }
        switch adapter {
        case .command:
            guard let command, command.hasPrefix("/") else { return "the command adapter needs command, an absolute path" }
        case .claude:
            if command != nil { return "command is for the command adapter only" }
        }
        return nil
    }
}
