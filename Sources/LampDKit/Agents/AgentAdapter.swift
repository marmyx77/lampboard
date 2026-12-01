import Foundation
import LampBoardCore

/// What an agent is asked to run, whichever it is.
public struct AgentCall {
    public var spec: TaskSpec
    public var process: TaskProcess
    /// Seconds, 0 for none.
    public var deadline: TimeInterval
    public var limits: RunLimits
    public var started: Date
    public var now: () -> Date
    public var checkpoint: ((UsageCheckpoint) throws -> Void)?
    /// The `claude` found on the machine, and how its version is asked.
    public var claude: String?
    public var installed: (String) -> String?
    /// What the run is started from: its own, in a unit.
    public var environment: [String: String]
    /// The run and the role it is of, where the executor runs it.
    public var run: String?
    public var role: String?
    /// The private origins an agent may be asked at.
    public var origins: Set<String>
    /// What a run whose conversation cannot be resumed is told (p-run), where a run's own words
    /// to it wait (RunMailbox), and what a conversation said before, by its id.
    public var poisoned: String?
    public var mailbox: RunMailbox?
    public var history: ((String) -> String?)?
    /// `lampd` itself, which speaks for a run on the ACP engine (E-E33).
    public var lampd: String?

    public init(spec: TaskSpec, process: TaskProcess, deadline: TimeInterval = TaskRunner.defaultDeadline, limits: RunLimits = RunLimits(),
                started: Date = Date(), now: @escaping () -> Date = Date.init, checkpoint: ((UsageCheckpoint) throws -> Void)? = nil,
                claude: String? = nil, installed: @escaping (String) -> String? = TaskRunner.installedVersion,
                environment: [String: String] = ProcessInfo.processInfo.environment, run: String? = nil, role: String? = nil,
                origins: Set<String> = []) {
        self.spec = spec
        self.process = process
        self.deadline = deadline
        self.limits = limits
        self.started = started
        self.now = now
        self.checkpoint = checkpoint
        self.claude = claude
        self.installed = installed
        self.environment = environment
        self.run = run
        self.role = role
        self.origins = origins
    }

    /// What a run of it must not say: what this process was given, and what the spec gives.
    func secrets(_ more: [String: String] = [:]) -> [String] { SecretRedaction.secrets(of: environment.merging(more) { $1 }) }
}

/// An agent the executor runs: what it takes, and how it is run. One entry of
/// `Agents.builtIn` is all it takes to add one (D262).
public protocol AgentAdapter {
    var descriptor: AgentDescriptor { get }
    /// The spec has been found right, and its folder is there.
    func run(_ call: AgentCall) -> TaskResult
}

extension AgentAdapter {
    /// The answer of a run that could not start.
    func unrun(_ call: AgentCall, _ why: String, cause: String? = nil) -> TaskResult {
        TaskRunner.unrun(call.spec, why, cause: cause, started: call.started, now: call.now())
    }
}

/// The agents of a machine: `lampd`'s own, and the folders' (`AgentFolders`).
public struct Agents {
    public private(set) var all: [AgentAdapter]
    /// What a folder says that cannot be read, a line each.
    public private(set) var problems: [String] = []

    static var own: [AgentAdapter] { [ClaudeAgent(), CommandAgent(), ProcessAgent(), HTTPAgent(), CodexAgent(), GeminiAgent(), NousAgent()] }
    public static var builtIn: Agents { Agents(own) }

    init(_ all: [AgentAdapter]) { self.all = all }

    public var registry: AgentRegistry { AgentRegistry(all.map(\.descriptor)) }

    public func find(_ type: TaskAdapter) -> AgentAdapter? { all.first { $0.descriptor.type == type } }

    /// Why a spec cannot run here, or nil.
    public func problem(_ spec: TaskSpec) -> String? { registry.problem(spec) }

    mutating func add(_ descriptor: AgentDescriptor) {
        var registry = self.registry
        if let why = registry.add(descriptor) { problems.append(why) } else { all.append(FolderAgent(descriptor: descriptor)) }
    }

    mutating func note(_ problem: String) { problems.append(problem) }
}
