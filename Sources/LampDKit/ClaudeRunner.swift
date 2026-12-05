import Foundation
import LampBoardCore

/// One headless Claude Code run (D217): started, read while it goes, judged; and
/// when the session it was to go on from is dead, started once more on a fresh
/// one, in the same run.
struct ClaudeRunner {
    let spec: TaskSpec
    let process: TaskProcess
    let claude: String
    let deadline: TimeInterval
    let limits: RunLimits
    let started: Date
    let now: () -> Date
    /// Where what it spent so far is written while it goes.
    var checkpoint: ((UsageCheckpoint) throws -> Void)?
    /// What is left of a conversation, for a fresh one to start from.
    var history: ((String) -> String?)?
    /// Where the person's messages to it come from.
    var mailbox: RunMailbox?
    /// Where a conversation the provider refuses for ever is moved; nil leaves it.
    var poisoned: String?
    /// The version of the `claude` at a path.
    var installed: (String) -> String? = TaskRunner.installedVersion
    /// Run over ACP, by these (E-E33); nil is the command line.
    var acp: AcpLaunch?
    private let inherited = ProcessInfo.processInfo.environment

    /// The stream as it is read, from the thread that reads it.
    final class Reading: @unchecked Sendable {
        private let lock = NSLock()
        private var reader: ClaudeStreamReader
        private var pace = CheckpointPace()
        private let save: ((UsageCheckpoint) throws -> Void)?
        /// The checkpoint could not be written: said once, at the end.
        private(set) var unsaved: String?
        /// The ACP engine could not start, and why (E-N8).
        private(set) var startup: String?

        init(folder: String, save: ((UsageCheckpoint) throws -> Void)?, resumed: Bool = false, carry: SessionCarry? = nil) {
            reader = ClaudeStreamReader(folder: folder)
            reader.resumed = resumed
            reader.carry = carry
            self.save = save
        }

        /// Takes a line; whether the run is past its budget.
        func take(_ line: String, budget: Int?) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            reader.feed(line)
            if startup == nil, let why = AcpRecord.startupFailure(in: line) { startup = why }
            if let save, let due = pace.due(reader, now: Date()) {
                do { try save(due) } catch { unsaved = "\(error)" }
            }
            guard let budget else { return false }
            return reader.running.total > budget
        }

        /// The stream's tokens so far and its session, for the budget's probe.
        var said: (tokens: Int, session: String?) {
            lock.lock()
            defer { lock.unlock() }
            return (reader.running.total, reader.session)
        }

        var stream: ClaudeStreamReader {
            lock.lock()
            defer { lock.unlock() }
            return reader
        }
    }

    func run() -> TaskResult {
        // Refused before a process and before a token (E6).
        if let why = ClaudeModelGate.refusal(model: ClaudeModelGate.model(spec.model, environment: inherited), command: claude, installed: { installed(claude) }) {
            return ClaudeTaskRun.result(spec: spec, stdout: "", stderr: "", exitCode: -1, startedAt: started, endedAt: now(),
                                        interruption: .wrongVersion(why), account: TaskRunner.account(spec))
        }
        let first = attempt(spec, deadline: deadline)
        guard let code = first.result.failure?.code, code.healsWithFreshSession, !first.worked,
              let dead = SessionId.resumable(spec.session, adapter: .claude) else { return first.result }
        // What it was to go on from is gone: the same task, whole, on a fresh
        // session. Nothing had been done, and it is done once.
        var fresh = spec
        fresh.session = nil
        // Asked before its transcript is put by: a fresh one is told once what a
        // resumed one remembers.
        fresh.instructions = RunPrompt.text(fresh: true, note: Self.note(code), history: history?(dead), task: spec.instructions)
        var aside: String?
        if code == .poisonedSession, let poisoned {
            let config = spec.configDir ?? inherited["CLAUDE_CONFIG_DIR"] ?? inherited["HOME"].map { $0 + "/.claude" }
            aside = config.flatMap { PoisonedSession.setAside(dead, directory: spec.folder, config: $0, into: poisoned, now: now()) }
        }
        let left = deadline > 0 ? max(1, deadline - now().timeIntervalSince(started)) : 0
        var second = attempt(fresh, deadline: left).result
        var evidence = second.run ?? RunEvidence()
        evidence.replacedSession = dead
        evidence.note("«\(dead)» could not be gone on from (\(code.rawValue)): a fresh session, once")
        if let aside { evidence.note("its conversation was moved to \(aside)") }
        second.run = evidence
        return second
    }

    /// What the conversation had spent before this run, from its transcript (`SessionCarry`):
    /// under the folder as given and as resolved, the way Claude Code names it.
    static func carry(session: String, folder: String, configDir: String?, environment: [String: String]) -> SessionCarry? {
        let projects = RunBudgetProbe.projects(configDir: configDir, environment: environment)
        let real = URL(fileURLWithPath: folder).resolvingSymlinksInPath().path
        for name in Set([TranscriptCosts.folderName(folder), TranscriptCosts.folderName(real)]).sorted() {
            if let data = FileManager.default.contents(atPath: "\(projects)/\(name)/\(session).jsonl"),
               let carry = SessionCarry.read(transcript: data, session: session) { return carry }
        }
        return nil
    }

    static func note(_ code: RunErrorClass) -> String {
        let why: String
        switch code {
        case .poisonedSession: why = "the provider refuses it"
        case .imageProcessing: why = "it holds an image that cannot be read"
        default: why = "it does not exist any more"
        }
        return "Your previous conversation could not be gone on from: \(why). This is a fresh one, and you remember nothing of it."
    }

    func attempt(_ spec: TaskSpec, deadline: TimeInterval) -> (result: TaskResult, worked: Bool) {
        let account = TaskRunner.account(spec)
        let resumed = SessionId.resumable(spec.session, adapter: .claude)
        // Read before it starts: the run adds its own to it as it goes.
        let carry = resumed.flatMap { Self.carry(session: $0, folder: spec.folder, configDir: spec.configDir, environment: inherited) }
        let reading = Reading(folder: spec.folder, save: checkpoint, resumed: resumed != nil, carry: carry)
        let output: TaskProcessOutput
        var invocation = TaskRunner.invocation(spec, claude: claude, limits: limits, environment: inherited)
        if spec.steer == true { invocation.mailbox = mailbox }
        // Its sub-agents' calls are not on its stream: held against its budget beside it (R3).
        if let budget = spec.tokenBudget {
            invocation.budgetProbe = RunBudgetProbe(budget: budget, projects: RunBudgetProbe.projects(configDir: spec.configDir, environment: inherited),
                                                    stream: { [reading] in reading.said })
        }
        // On ACP the same: what it was given, its probe among it, goes behind lampd's own words.
        if let acp { invocation = acp.wrap(invocation, claude: claude) }
        do {
            output = try process.run(invocation, deadline: deadline) { line in
                reading.take(line, budget: spec.tokenBudget)
            }
        } catch {
            return (ClaudeTaskRun.result(spec: spec, stdout: "", stderr: "", exitCode: -1, startedAt: started, endedAt: now(),
                                         interruption: .couldNotStart("\(error)", cause: RunFailureCause.of(error)), account: account), false)
        }
        var stream = reading.stream
        // A process that tells no line as it comes is read from what it left.
        if stream.lines == 0 {
            stream = ClaudeStreamReader.read(output.stdout, folder: spec.folder)
            stream.resumed = resumed != nil
            stream.carry = carry
        }
        // An engine that never started did nothing: its run is one that could not start.
        let startup = acp == nil ? nil : reading.startup ?? output.stdout.split(separator: "\n").lazy.compactMap { AcpRecord.startupFailure(in: String($0)) }.first
        let interruption = TaskRunner.interruption(output, deadline: deadline, limits: limits)
            ?? startup.map { .couldNotStart(ClaudeEngine.unavailable("The ACP engine could not start: \($0)."), cause: AcpLaunch.cause) }
        var result = ClaudeTaskRun.result(spec: spec, stream: stream, stderr: output.stderr, exitCode: output.status, signal: output.signal,
                                          startedAt: started, endedAt: now(), interruption: interruption, account: account, known: TaskRunner.secrets)
        var evidence = result.run ?? RunEvidence()
        evidence.cleanup = output.cleanup
        output.notes.forEach { evidence.note($0) }
        if interruption != nil {
            let pending = stream.pending(at: now())
            if !pending.isEmpty { evidence.pending = pending }
        }
        if case .asked(let signal)? = interruption { evidence.askedBy = RunFailureCause.signalName(signal) }
        if case .overBudget? = interruption { evidence.stoppedBy = RunEvidence.budget }
        // What its sub-agents spent is said with what stopped it (R3).
        if case .overBudget? = interruption, let budget = spec.tokenBudget, let probe = invocation.budgetProbe, let session = stream.session {
            let side = probe.side(session)
            if side > 0 { result.failure?.detail = "token budget of \(budget) exceeded: \(stream.running.total + side) spent, \(side) of them by its sub-agents" }
        }
        let started = output.started ?? invocation
        evidence.invocation = RunInvocation(tool: started.tool, arguments: RunInvocation.kept(started.arguments), directory: spec.folder,
                                            variables: RunEnvironment.child(of: inherited, over: started.environment, mark: "").keys.sorted(),
                                            home: inherited["HOME"], configDir: spec.configDir ?? inherited["CLAUDE_CONFIG_DIR"],
                                            promptCharacters: spec.instructions.count)
        evidence.systemPrompt = SystemPrompt.fingerprint(spec.appendSystemPrompt)
        evidence.engine = acp == nil ? ClaudeEngine.cli.rawValue : "\(ClaudeEngine.acp.rawValue) \(AcpBridge.version)"
        if stream.lines > 0 {
            evidence.billing = RunBilling.claude(RunEnvironment.child(of: ProcessInfo.processInfo.environment, over: [:], mark: ""), keySource: stream.keySource)
        }
        if let session = spec.session, SessionId.resumable(session, adapter: .claude) == nil {
            evidence.note("«\(SessionId.display(session) ?? "")» is no Claude session id: it was not resumed")
        }
        if let unsaved = reading.unsaved { evidence.note("what it spent could not be kept while it went: \(unsaved)") }
        result.run = evidence.isEmpty ? nil : evidence
        return (result, stream.worked)
    }
}

extension TaskRunner {
    /// Why the runner stopped it, the first reason there is.
    static func interruption(_ output: TaskProcessOutput, deadline: TimeInterval, limits: RunLimits) -> ClaudeTaskRun.Interruption? {
        if let asked = output.asked { return .asked(signal: asked) }
        if output.timedOut { return .timedOut(seconds: Int(deadline.rounded())) }
        if output.inactive { return .inactive(seconds: Int((limits.inactivity ?? 0).rounded())) }
        return output.stopped ? .overBudget : nil
    }
}
