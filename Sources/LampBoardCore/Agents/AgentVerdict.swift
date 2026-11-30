import Foundation

/// What every agent's run leaves, made into the contract in one place: its words and
/// its failure cleaned of secrets, the items of its words, the session the next run
/// must not go on from, how it was stopped. What an agent adds is what it printed.
struct AgentVerdict {
    let spec: TaskSpec
    let startedAt: Date
    let endedAt: Date
    var account = "default"
    var known: [String] = []
    var signal: Int32?

    func clean(_ text: String) -> String { SecretRedaction.text(text, known: known) }

    /// The failure of a run that was stopped, or never started; nil when it was let end.
    static func stopped(_ interruption: ClaudeTaskRun.Interruption?, spec: TaskSpec, tokens: TaskTokens) -> (TaskOutcome, TaskFailure)? {
        switch interruption {
        case nil: return nil
        case .couldNotStart(let why, let cause):
            return (.cantTell, TaskFailure(code: .couldNotStart, detail: "the run could not start: \(why)", cause: cause))
        case .wrongVersion(let why):
            return (.fail, TaskFailure(code: .configuration, detail: why, cause: "\(spec.adapter.rawValue)_cli_version_incompatible"))
        case .timedOut(let seconds):
            return (.cantTell, TaskFailure(code: .timeout, detail: "no answer within \(seconds) s: stopped, its work unknown"))
        case .inactive(let seconds):
            return (.cantTell, TaskFailure(code: .inactivity, detail: "no output and no work for \(seconds) s: stopped, its work unknown"))
        case .asked(let signal):
            let name = RunFailureCause.signalName(signal)
            return (.cantTell, TaskFailure(code: .killed, detail: "stopped from outside (\(name)), its work unknown", cause: "signal_\(name)"))
        case .overBudget: return (.fail, ClaudeTaskRun.overBudget(spec, tokens))
        }
    }

    func result(_ outcome: TaskOutcome, text: String, session: String? = nil, tokens: TaskTokens = TaskTokens(), failure: TaskFailure? = nil,
                products: [String] = [], evidence given: RunEvidence = RunEvidence()) -> TaskResult {
        let text = clean(text.trimmingCharacters(in: .whitespacesAndNewlines))
        var evidence = given
        evidence.signal = signal.map { RunFailureCause.signalName($0) }
        var failure = outcome == .pass ? nil : failure
        if let said = failure?.detail { failure?.detail = clean(said) }
        var session = session
        if let code = failure?.code, code.dropsSession {
            evidence.droppedSession = session ?? spec.session
            session = nil
        }
        return TaskResult(id: spec.id, adapter: spec.adapter, outcome: outcome, text: text, session: session, tokens: tokens, failure: failure,
                          items: ClaudeTaskRun.items(spec: spec, text: text, session: session, messageId: nil, account: account, at: endedAt),
                          products: CommandTaskRun.products(products, folder: spec.folder), startedAt: startedAt, endedAt: endedAt,
                          run: evidence.isEmpty ? nil : evidence)
    }
}
