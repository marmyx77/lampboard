import Foundation

/// The command of a run, as it was started: enough to explain it afterwards. The
/// variables by their names alone, the prompt by its length: neither is kept.
public struct RunInvocation: Codable, Sendable, Equatable {
    public var tool: String
    public var arguments: [String]
    public var directory: String
    public var variables: [String]
    public var home: String?
    public var configDir: String?
    public var promptCharacters: Int

    /// The arguments as they are kept: the text of the system prompt by its
    /// length, and whatever is a secret out.
    public static func kept(_ arguments: [String]) -> [String] {
        var out: [String] = []
        for argument in arguments {
            out.append(out.last == "--append-system-prompt" ? "<\(argument.count) characters>" : SecretRedaction.text(argument, known: []))
        }
        return out
    }

    public init(tool: String, arguments: [String], directory: String, variables: [String], home: String?, configDir: String?, promptCharacters: Int) {
        self.tool = tool
        self.arguments = arguments
        self.directory = directory
        self.variables = variables
        self.home = home
        self.configDir = configDir
        self.promptCharacters = promptCharacters
    }
}

/// What a run left beside its answer: the facts the next run, the caps and the
/// person's «why» read. Written on the run's row and in its kept result; every
/// field is optional, so that a row of any version reads.
public struct RunEvidence: Codable, Sendable, Equatable {
    /// The model Claude Code said it ran, «mixed» for more than one.
    public var model: String?
    /// False when the run ended with no result: its tokens are those seen so far.
    public var usageComplete: Bool?
    public var signal: String?
    /// The session that was to be resumed and could not be: the run started a fresh one, once.
    public var replacedSession: String?
    /// The session the next run must not resume, and it is not the run's `session`.
    public var droppedSession: String?
    /// What of it was stopped by the runner.
    public var cleanup: RunCleanup?
    /// Who the runner stopped it for, when it did: `budget` is its cap. What ended
    /// by itself past its budget was stopped by nobody.
    public var stoppedBy: String?
    public static let budget = "budget"
    /// Why it ended, and how long it was given.
    public var stopReason: RunStopReason?
    public var timeout: RunTimeoutPolicy?
    /// What it was waiting for when it was stopped.
    public var pending: [PendingTool]?
    /// The person's messages it took while it went, and those nobody took.
    public var heard: Int?
    public var unheard: Int?
    /// The signal its runner was asked to stop by.
    public var askedBy: String?
    /// The tools it used that do something, and answered.
    public var actions: Int?
    /// What it moved.
    public var liveness: RunLiveness?
    /// What each model took, when every one of them says it; who it is owed to.
    public var receipts: [RunReceipt]?
    public var billing: RunBilling?
    /// The fingerprint of the text added to the system prompt of its session.
    public var systemPrompt: String?
    /// The skills it had, and the key of what is in them.
    public var skills: [String]?
    public var bundle: String?
    /// The skills its role has that it could not be given, each with why: shown, never dropped (T-S10).
    public var skillsMissing: [String]?
    /// What its role was granted, in a line; nil when nothing was.
    public var granted: String?
    /// What was started, as it was (E13).
    public var invocation: RunInvocation?
    /// How Claude Code was run: «cli», or «acp» and its bridge's version (E-E33).
    public var engine: String?
    /// What the runner did of its own accord, a line each.
    public var notes: [String]?

    public init(model: String? = nil, usageComplete: Bool? = nil, signal: String? = nil, replacedSession: String? = nil,
                droppedSession: String? = nil) {
        self.model = model
        self.usageComplete = usageComplete
        self.signal = signal
        self.replacedSession = replacedSession
        self.droppedSession = droppedSession
    }

    public mutating func note(_ line: String) { notes = (notes ?? []) + [line] }

    public var isEmpty: Bool { self == RunEvidence() }
}
