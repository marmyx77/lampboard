// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapter-utils/src/types.ts and packages/adapters/claude-local/src/
// server/test.ts at dadbc495 (`AdapterEnvironmentCheck`,
// `AdapterEnvironmentTestResult`, `summarizeStatus`). MIT, Copyright (c) 2025
// Paperclip AI. Changed: one check type for every agent. See Ported/PAPERCLIP.md.
import Foundation

// theirs: packages/adapter-utils/src/types.ts#AdapterEnvironmentCheck at dadbc495
/// One thing an environment test looked at.
public struct EnvironmentCheck: Codable, Equatable, Sendable {
    public enum Level: String, Codable, Sendable { case info, warn, error }

    /// Stable, for a program to read: `claude_hello_probe_passed`.
    public var code: String
    public var level: Level
    /// Fixed words, a name of the role's configuration, a version: never what
    /// the agent printed.
    public var message: String
    public var detail: String?
    public var hint: String?
    /// The machine, not the role's settings: worth another try as it is.
    public var retryable: Bool?

    public init(_ code: String, _ level: Level, _ message: String, detail: String? = nil, hint: String? = nil, retryable: Bool? = nil) {
        self.code = code
        self.level = level
        self.message = message
        self.detail = detail
        self.hint = hint
        self.retryable = retryable
    }
}

// theirs: packages/adapter-utils/src/types.ts#AdapterEnvironmentTestResult at dadbc495
/// A role's environment, tested (T-L07…T-L11): what was looked at, in order.
public struct EnvironmentTest: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable { case pass, warn, fail }

    public var agent: String
    public var checks: [EnvironmentCheck]
    public var testedAt: Date
    /// Whether the agent was really started for its hello: the one part that costs.
    public var ran: Bool

    public init(agent: String, checks: [EnvironmentCheck], testedAt: Date, ran: Bool) {
        self.agent = agent
        self.checks = checks
        self.testedAt = testedAt
        self.ran = ran
    }

    public var status: Status {
        if checks.contains(where: { $0.level == .error }) { return .fail }
        return checks.contains { $0.level == .warn } ? .warn : .pass
    }

    public func has(_ code: String) -> Bool { checks.contains { $0.code == code } }
}

/// What a finished program left, as a test reads it.
public struct ProbeOutput: Equatable, Sendable {
    public var exitCode: Int32
    public var stdout: String
    public var stderr: String
    public var timedOut: Bool

    public init(exitCode: Int32, stdout: String = "", stderr: String = "", timedOut: Bool = false) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
    }
}

/// How a role is configured to run, as far as a test can tell.
public struct ProbeConfig: Equatable, Sendable {
    public var agent: AgentChoice
    /// The role's folder, absolute.
    public var folder: String
    public var model: String
    public var effort: String
    public var maxTurns: Int?
    /// The role's own variables: its account's folder, a key it was given.
    public var environment: [String: String]
    /// `command`'s executable.
    public var command: String?
    /// Whose it is: what its hello spends is theirs.
    public var project: String?
    public var role: String?
    /// The executor's agent, when the executor runs it, and its settings.
    public var adapter: TaskAdapter?
    public var settings: [String: Engine.JSON]?

    public init(agent: AgentChoice, folder: String, model: String = "", effort: String = "", maxTurns: Int? = nil,
                environment: [String: String] = [:], command: String? = nil) {
        self.agent = agent
        self.folder = folder
        self.model = model
        self.effort = effort
        self.maxTurns = maxTurns
        self.environment = environment
        self.command = command
    }
}

public enum Probe {
    /// What every agent is asked.
    public static let prompt = "Respond with hello."

    /// Whether the answer says hello, as a word.
    public static func saysHello(_ text: String) -> Bool {
        text.range(of: #"\bhello\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    // theirs: packages/adapters/claude-local/src/server/cli-capabilities.ts#parseClaudeCliVersion at dadbc495
    /// `2.1.286 (Claude Code)` → `2.1.286`.
    public static func version(in output: String) -> String? {
        output.range(of: #"\b\d+\.\d+\.\d+\b"#, options: .regularExpression).map { String(output[$0]) }
    }

    // theirs: packages/adapters/claude-local/src/server/cli-capabilities.ts#claudeCliVersionAtLeast at dadbc495
    /// False for anything that is not three numbers.
    public static func version(_ version: String, atLeast minimum: String) -> Bool {
        func parts(_ s: String) -> [Int]? {
            let pieces = s.split(separator: ".", omittingEmptySubsequences: false)
            let numbers = pieces.compactMap { $0.allSatisfy(\.isNumber) ? Int($0) : nil }
            return numbers.count == 3 && pieces.count == 3 ? numbers : nil
        }
        guard let have = parts(version), let want = parts(minimum) else { return false }
        for (a, b) in zip(have, want) where a != b { return a > b }
        return true
    }

    // theirs: packages/adapters/claude-local/src/server/cli-capabilities.ts#claudeCommandLooksLike at dadbc495
    public static func looksLike(_ command: String, _ name: String) -> Bool {
        (command as NSString).lastPathComponent.lowercased() == name
    }
}
