// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/hermes/src/server/execute.ts at dadbc495 (`execute`: the
// result built from what was printed, the error lines before the exit code, the
// summary of 2,000 characters, the session kept only when it is said). MIT,
// Copyright (c) 2025 Paperclip AI. Changed: the executor's contract and its
// classes; a session is kept only in its dated form (E-H4). See Ported/PAPERCLIP.md.
// E-H3, E-H4.
import Foundation

/// A finished `hermes chat` run read into the contract. Pure.
public enum NousTaskRun {

    /// Theirs: the summary is the answer's first 2,000 characters.
    public static let summaryLimit = 2_000

    public static func result(spec: TaskSpec, stdout: String, stderr: String, exitCode: Int32, signal: Int32? = nil, startedAt: Date, endedAt: Date,
                              interruption: ClaudeTaskRun.Interruption? = nil, provider: String = "auto", account: String = "default",
                              known: [String] = []) -> TaskResult {
        let read = NousOutput.read(stdout: stdout, stderr: stderr)
        let verdict = AgentVerdict(spec: spec, startedAt: startedAt, endedAt: endedAt, account: account, known: known, signal: signal)
        var evidence = RunEvidence(usageComplete: read.usageSeen ? true : nil)
        evidence.model = NousInvocation.model(spec) ?? "auto"
        evidence.billing = RunBilling(provider: provider, biller: provider, kind: .unknown)
        let tokens = TaskTokens(input: read.input, cacheWrite: 0, cacheRead: 0, output: read.output, calls: read.usageSeen ? 1 : 0)
        // Only an id of its own form is a session: a prose word that looks like one never is.
        let session = read.session.flatMap { NextSession.Form.dated.accepts($0) ? $0 : nil }
        let text = String((read.response ?? "").prefix(summaryLimit))
        func end(_ outcome: TaskOutcome, _ failure: TaskFailure? = nil, session: String? = session) -> TaskResult {
            var result = verdict.result(outcome, text: text, session: session, tokens: tokens, failure: failure, evidence: evidence)
            result.costUsd = read.costUsd
            return result
        }
        if let (outcome, failure) = AgentVerdict.stopped(interruption, spec: spec, tokens: tokens) {
            var failure = failure
            if case .inactive(let seconds) = interruption { failure.detail = RunInactivity.message(NousNames.program, elapsed: TimeInterval(seconds)) }
            return end(outcome, failure)
        }
        guard exitCode != 0 || signal != nil else {
            if let budget = spec.tokenBudget, tokens.total > budget { return end(.fail, ClaudeTaskRun.overBudget(spec, tokens)) }
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? end(.fail, TaskFailure(code: .emptyResult, detail: "empty result")) : end(.pass)
        }
        let errors = NousOutput.errors(stderr)
        let resumed = spec.flag("persistSession") == false ? nil : spec.session
        let code = NousFailure.diagnose(errors: errors, stdout: stdout, resumed: resumed, exitCode: exitCode, signal: signal)
        // Its error lines first, then its first word on standard error, then its exit.
        // A signal is said as one, never as a silent exit.
        let said = read.errorMessage ?? errors.first
            ?? (signal.map { "\(NousNames.label) was ended by \(RunFailureCause.signalName($0))" } ?? "\(NousNames.label) exited with code \(exitCode)")
        return end(.fail, TaskFailure(code: code, detail: String(verdict.clean(said).prefix(300)),
                                      cause: RunFailureCause.of(signal: signal, exitCode: exitCode)))
    }
}
