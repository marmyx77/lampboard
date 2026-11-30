// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/parse.ts at dadbc495,
// `createClaudeStreamParser` (the session id from `system`/`init`, the
// assistant's records and the result; the text from `result.result`, else the
// assistant's text blocks; the cost from `total_cost_usd`) and
// `claudeModelUsageTotals` (the result's per-model ledger). MIT, Copyright (c)
// 2025 Paperclip AI. Changed: one pure reading of a finished run into
// LampBoard's task contract, the cache written kept apart from the input, the
// per-message ledger read by `TranscriptTokens` when there is no per-model one,
// failures named by `RunFailure`, the files written read from the tool calls.
// See Ported/PAPERCLIP.md.
import Foundation

/// A finished `claude -p --output-format stream-json --verbose` run read into
/// the contract. Pure: the runner hands in what the process left.
public enum ClaudeTaskRun {

    /// Why the runner stopped the run, or could not start it.
    public enum Interruption: Equatable, Sendable {
        case couldNotStart(String, cause: String? = nil)
        case timedOut(seconds: Int)
        case overBudget
        /// Not started: the Claude Code installed does not know the model.
        case wrongVersion(String)
        /// No output and no work for so long.
        case inactive(seconds: Int)
        /// The runner itself was told to stop.
        case asked(signal: Int32)
    }

    /// The run as the contract says it, from what it printed whole.
    /// - Parameters:
    ///   - exitCode: the process's status.
    ///   - interruption: set when the runner stopped the run or never started it.
    ///   - account: the account the items belong to.
    ///   - known: what the run was given and must not say.
    public static func result(spec: TaskSpec, stdout: String, stderr: String, exitCode: Int32, signal: Int32? = nil,
                              startedAt: Date, endedAt: Date, interruption: Interruption? = nil,
                              account: String = "default", known: [String] = []) -> TaskResult {
        result(spec: spec, stream: ClaudeStreamReader.read(stdout, folder: spec.folder), stderr: stderr, exitCode: exitCode,
               signal: signal, startedAt: startedAt, endedAt: endedAt, interruption: interruption, account: account, known: known)
    }

    /// The run as the contract says it, from the stream read while it ran.
    public static func result(spec: TaskSpec, stream: ClaudeStreamReader, stderr: String, exitCode: Int32, signal: Int32? = nil,
                              startedAt: Date, endedAt: Date, interruption: Interruption? = nil,
                              account: String = "default", known: [String] = []) -> TaskResult {
        let text = SecretRedaction.text(stream.text, known: known), tokens = stream.tokens
        let (outcome, failure) = judge(spec: spec, stream: stream, text: text, tokens: tokens, stderr: stderr,
                                       exitCode: exitCode, signal: signal, now: endedAt, interruption: interruption, known: known)
        var evidence = RunEvidence(model: stream.modelName, usageComplete: stream.lines == 0 ? nil : stream.complete && !stream.malformed,
                                   signal: signal.map { RunFailureCause.signalName($0) })
        evidence.receipts = stream.receipts
        evidence.actions = stream.actions > 0 ? stream.actions : nil
        var session = stream.session
        // A session the provider refuses for ever, or that does not exist, is
        // never one to go on from (E26).
        if let code = failure?.code, code.dropsSession {
            evidence.droppedSession = session ?? spec.session
            if code != .maxTurns { session = nil }
        }
        let items = Self.items(spec: spec, text: text, session: session, messageId: stream.lastMessageId,
                               account: account, at: endedAt)
        return TaskResult(id: spec.id, adapter: spec.adapter, outcome: outcome, text: text, session: session,
                          tokens: tokens, failure: failure, costUsd: stream.costUsd, items: items, products: stream.products,
                          startedAt: startedAt, endedAt: endedAt, run: evidence.isEmpty ? nil : evidence)
    }

    /// The Registro items a final text raises, as the net makes them: the same
    /// for every adapter.
    static func items(spec: TaskSpec, text: String, session: String?, messageId: String?, account: String,
                      at: Date) -> [RegistroItem] {
        guard !text.isEmpty else { return [] }
        return TurnCapture.events(from: TurnCapture.Turn(
            session: session ?? spec.id, project: (spec.folder as NSString).lastPathComponent, account: account,
            messageId: messageId ?? "task:\(spec.id)", text: text, at: at, providerId: messageId)).compactMap {
            if case .created(let item) = $0.change { return item }
            return nil
        }
    }

    /// The result's per-model ledger, summed over its models: what backs
    /// Claude Code's `/cost`. The result's top-level `usage` is the main chain
    /// alone and undercounts a run with sub-agents (six times over, measured on
    /// a real run); the per-message ledger misses them too. Nil when absent.
    /// The cache written stays apart from the input (Paperclip adds it in).
    // theirs: packages/adapters/claude-local/src/server/parse.ts#claudeModelUsageTotals at dadbc495
    static func modelUsageTotals(_ modelUsage: Any?, calls: Int) -> TaskTokens? {
        guard let byModel = modelUsage as? [String: Any] else { return nil }
        var out = TaskTokens(calls: calls)
        var sawEntry = false
        for case let entry as [String: Any] in byModel.values where !entry.isEmpty {
            sawEntry = true
            func n(_ key: String) -> Int { (entry[key] as? NSNumber)?.intValue ?? 0 }
            out.input += n("inputTokens")
            out.cacheWrite += n("cacheCreationInputTokens")
            out.cacheRead += n("cacheReadInputTokens")
            out.output += n("outputTokens")
        }
        return sawEntry ? out : nil
    }

    /// Pass needs a result that says so, with a text: how the process exited
    /// after it changes nothing (E27). What the run left unseen is can't tell,
    /// never a pass.
    static func judge(spec: TaskSpec, stream: ClaudeStreamReader, text: String, tokens: TaskTokens, stderr: String,
                      exitCode: Int32, signal: Int32?, now: Date, interruption: Interruption?, known: [String]) -> (TaskOutcome, TaskFailure?) {
        // A result that says success came before the runner's stop: it stands.
        let done = RunFailure.succeeded(stream.result) && !text.isEmpty
        switch interruption {
        case .couldNotStart(let why, let cause):
            return (.cantTell, TaskFailure(code: .couldNotStart, detail: "the run could not start: \(why)", cause: cause))
        case .wrongVersion(let why):
            return (.fail, TaskFailure(code: .configuration, detail: why, cause: "claude_cli_version_incompatible"))
        case .timedOut(let seconds) where !done:
            return (.cantTell, TaskFailure(code: .timeout, detail: "no answer within \(seconds) s: stopped, its work unknown"))
        case .inactive(let seconds) where !done:
            return (.cantTell, TaskFailure(code: .inactivity, detail: "no output and no work for \(seconds) s: stopped, its work unknown"))
        case .asked(let signal) where !done:
            return (.cantTell, TaskFailure(code: .killed, detail: "stopped from outside (\(RunFailureCause.signalName(signal))), its work unknown",
                                           cause: "signal_\(RunFailureCause.signalName(signal))"))
        case .overBudget:
            return (.fail, overBudget(spec, tokens))
        case .timedOut, .inactive, .asked, nil:
            break
        }
        if let found = RunFailure.diagnose(stream.trace(stderr: stderr, exitCode: exitCode, signal: signal), now: now) {
            return (.fail, describe(found, stream: stream, stderr: stderr, exitCode: exitCode, signal: signal, known: known))
        }
        if let budget = spec.tokenBudget, tokens.total > budget { return (.fail, overBudget(spec, tokens)) }
        // A clean exit with no result record: the stream was cut, or was not
        // stream-json. Nothing says the task was done.
        if stream.result == nil {
            return (.cantTell, TaskFailure(code: .noResult, detail: "no result record in the output"))
        }
        // P5: an adapter that exits 0 without a text did not do the task.
        if text.isEmpty { return (.fail, TaskFailure(code: .emptyResult, detail: "empty result")) }
        return (.pass, nil)
    }

    static func overBudget(_ spec: TaskSpec, _ tokens: TaskTokens) -> TaskFailure {
        // With no budget of its own, the cap over it.
        TaskFailure(code: .overBudget, detail: (spec.tokenBudget.map { "token budget of \($0) exceeded" } ?? "its cap stopped it") + ": \(tokens.total) spent")
    }

    // theirs: packages/adapters/claude-local/src/server/parse.ts#describeClaudeFailure at dadbc495
    static func describe(_ found: RunDiagnosis, stream: ClaudeStreamReader, stderr: String, exitCode: Int32, signal: Int32?, known: [String]) -> TaskFailure {
        // What the person reads: the provider's words, else whatever was said, but
        // never Claude Code's own diagnostic, which it keeps to itself.
        let trace = stream.trace(stderr: stderr, exitCode: exitCode, signal: signal)
        let spoken = RunFailure.providerWords(trace)
        let own = spoken.isEmpty ? (stream.result.map(RunFailure.ownMessages) ?? []).filter { !$0.hasPrefix("[ede_diagnostic]") } : spoken
        let lastError = stderr.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .last { !$0.isEmpty } ?? stream.plain.last ?? ""
        let said = own.first ?? stream.error.map(\.text).flatMap { $0.isEmpty ? nil : $0 } ?? lastError
        // Secrets out first, then cut.
        let evidence = String(SecretRedaction.text(said, known: known).prefix(300))
        let sentence = RunWords.sentence(found.cls, exitCode: exitCode, signal: signal)
        return TaskFailure(code: found.cls, detail: evidence.isEmpty ? sentence : "\(sentence): \(evidence)", resetsAt: found.resetsAt,
                           source: found.source,
                           cause: found.kind == RunFailure.toolCause ? RunFailure.toolCause : RunFailureCause.of(status: found.status, kind: found.kind, family: found.cls.family, signal: signal,
                                                     exitCode: exitCode, said: !evidence.isEmpty),
                           link: found.link)
    }
}
