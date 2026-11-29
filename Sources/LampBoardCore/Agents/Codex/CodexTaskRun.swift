// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/codex-local/src/server/execute.ts at dadbc495 (`toResult`).
// MIT, Copyright (c) 2025 Paperclip AI. Changed: the executor's contract; a turn
// Codex says is completed is a success whatever the process exits with after it
// (D215). See Ported/PAPERCLIP.md.
import Foundation

/// A finished `codex exec --json` run read into the contract. Pure.
public enum CodexTaskRun {

    // theirs: packages/adapters/codex-local/src/server/execute.ts#execute (toResult) at dadbc495
    public static func result(spec: TaskSpec, stream: CodexStreamReader, stderr: String, exitCode: Int32, signal: Int32? = nil,
                              startedAt: Date, endedAt: Date, interruption: ClaudeTaskRun.Interruption? = nil, account: String = "default",
                              known: [String] = [], local: TimeZone = .current) -> TaskResult {
        let verdict = AgentVerdict(spec: spec, startedAt: startedAt, endedAt: endedAt, account: account, known: known, signal: signal)
        var evidence = RunEvidence(usageComplete: stream.lines == 0 ? nil : stream.usageComplete)
        let model = CodexModels.normalized(spec.model)
        evidence.model = model.isEmpty ? nil : model
        func end(_ outcome: TaskOutcome, _ failure: TaskFailure? = nil, session: String?) -> TaskResult {
            verdict.result(outcome, text: stream.summary, session: session, tokens: stream.tokens, failure: failure, products: stream.products, evidence: evidence)
        }
        // A turn that ended well came before the runner's stop: it stands.
        let stopped = AgentVerdict.stopped(interruption, spec: spec, tokens: stream.tokens)
        if let (outcome, failure) = stopped, !stream.completed || interruption == .overBudget || stream.lines == 0 {
            var failure = failure
            // Nothing says where a run that stood still is: its session is not gone on from.
            let keeps: Bool
            switch interruption {
            case .inactive(let seconds):
                failure.detail = RunInactivity.message("codex", elapsed: TimeInterval(seconds))
                keeps = false
            case .timedOut: keeps = false
            default: keeps = true
            }
            return end(outcome, failure, session: keeps ? stream.session : nil)
        }
        if stream.completed {
            if let budget = spec.tokenBudget, stream.tokens.total > budget { return end(.fail, ClaudeTaskRun.overBudget(spec, stream.tokens), session: stream.session) }
            return end(.pass, session: stream.session)
        }
        let failed = exitCode != 0 || signal != nil || stream.terminal == .failed || stream.terminal == .error
        guard failed else {
            return stream.terminal == .completed ? end(.fail, TaskFailure(code: .emptyResult, detail: "empty result"), session: stream.session)
                : end(.cantTell, TaskFailure(code: .noResult, detail: "no turn ended in the output"), session: stream.session)
        }
        let found = CodexFailure.diagnose(stream, stderr: stderr, exitCode: exitCode, signal: signal, resumed: spec.session != nil, now: endedAt, local: local)
        // Secrets out first, then cut.
        let said = String(verdict.clean(CodexFailure.words(stream, stderr: stderr, exitCode: exitCode, signal: signal)).prefix(300))
        let failure = TaskFailure(code: found.cls, detail: said, resetsAt: found.resetsAt, source: found.source,
                                  cause: found.kind ?? RunFailureCause.of(status: found.status, family: found.cls.family, signal: signal,
                                                                          exitCode: exitCode, said: true))
        return end(.fail, failure, session: stream.session)
    }
}
