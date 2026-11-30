// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/parse.ts at dadbc495, the failure
// classifiers (`detectClaudeLoginRequired`, `isClaudeProviderQuotaError`,
// `isClaudeTransientUpstreamError`, `isClaudeMaxTurnsResult`,
// `isClaudeRefusalResult`, `isClaudeUnknownSessionError`,
// `isClaudePoisonedPreviousMessageIdError`, `isClaudeImageProcessingError`,
// `isClaudeModelNotFoundError`, `extractClaudeLoginUrl`, …) and the success rule
// of execute.ts (`parsedSucceeded`). MIT, Copyright (c) 2025 Paperclip AI.
// Changed: one diagnosis with one class, the structured fields Claude Code
// writes read before any words, the words of the corpus added, stderr and plain
// output read only where the result says nothing, a link only to the provider's
// own site. See Ported/PAPERCLIP.md.
import Foundation

/// Why a run failed, and how that is known.
public struct RunDiagnosis: Sendable, Equatable {
    /// Where the class comes from. `none` is the class `unclassified`.
    public enum Source: String, Codable, Sendable { case structured, text, process, none }

    public var cls: RunErrorClass
    public var source: Source
    /// When a spent window comes back, when the provider said.
    public var resetsAt: Date?
    /// Where to sign in, when the provider said and it is its own site.
    public var link: String?
    /// The HTTP status and the typed kind, for the cause.
    public var status: Int?
    public var kind: String?

    public init(_ cls: RunErrorClass, _ source: Source, resetsAt: Date? = nil, link: String? = nil, status: Int? = nil, kind: String? = nil) {
        self.cls = cls
        self.source = source
        self.resetsAt = resetsAt
        self.link = link
        self.status = status
        self.kind = kind
    }
}

/// What a finished headless run left, as the diagnosis reads it.
public struct RunTrace {
    /// The final `{"type":"result",…}` record, when it wrote one.
    public var result: [String: Any]?
    /// The API error the conversation ended on, from the last main-line record.
    public var error: ClaudeErrorEvidence?
    /// The last `rate_limit_event`.
    public var limit: ClaudeRateLimit?
    /// Standard output's lines that are no record.
    public var plain: [String]
    public var stderr: String
    public var exitCode: Int32
    /// The signal that ended it, when one did.
    public var signal: Int32?
    /// A model answered: what is on standard error since may be anybody's.
    public var worked: Bool
    /// The words of a model on the main line.
    public var modelText: String?

    public init(result: [String: Any]?, error: ClaudeErrorEvidence? = nil, limit: ClaudeRateLimit? = nil, plain: [String] = [],
                stderr: String = "", exitCode: Int32 = 0, signal: Int32? = nil, worked: Bool = false, modelText: String? = nil) {
        self.result = result
        self.error = error
        self.limit = limit
        self.plain = plain
        self.stderr = stderr
        self.exitCode = exitCode
        self.signal = signal
        self.worked = worked
        self.modelText = modelText
    }
}

/// Why a headless `claude -p --output-format stream-json` run failed (§10, D215):
/// the structured fields first, the words second, `unclassified` when neither says.
public enum RunFailure {

    /// A result that says success is a success, whatever the process exited
    /// with: a hook, a child or a signal after the last word undoes no work (E27).
    // theirs: packages/adapters/claude-local/src/server/execute.ts#parsedSucceeded at dadbc495
    public static func succeeded(_ result: [String: Any]?) -> Bool {
        guard let result else { return false }
        return lowered(result, ["subtype"]) == ["success"] && (result["is_error"] as? Bool) != true
    }

    /// The result itself says it failed.
    // theirs: packages/adapters/claude-local/src/server/parse.ts#claudeResultIndicatesAuthFailure at dadbc495
    static func saysFailed(_ result: [String: Any]) -> Bool {
        if succeeded(result) { return false }
        return (result["is_error"] as? Bool) == true || lowered(result, ["subtype"])[0].hasPrefix("error")
            || [401, 403].contains(ClaudeErrorEvidence.statusOf(result) ?? 0)
            || !string(result["error"]).isEmpty || !errorMessages(result).isEmpty
    }

    // MARK: the diagnosis

    /// - Returns: nil when nothing failed.
    public static func diagnose(_ trace: RunTrace, now: Date, local: TimeZone = .current) -> RunDiagnosis? {
        let refused = trace.result.map(isRefusal) ?? false
        let refusal = RunDiagnosis(.refusal, .structured)
        if succeeded(trace.result) { return refused ? refusal : nil }
        let failed = (trace.result.map(saysFailed) ?? false) || trace.exitCode != 0 || trace.signal != nil
        guard failed else {
            // Max turns and a refusal hold on a clean exit too.
            if let result = trace.result, isMaxTurns(result) { return RunDiagnosis(.maxTurns, .structured) }
            return refused ? refusal : nil
        }
        if let stop = trace.result.flatMap(structuredStop) { return stop }
        let own = providerWords(trace)
        if let session = sessionClass(trace, own: own) { return session }
        let evidence = merged(trace)
        if let found = evidence.structured {
            var resetsAt = found.resetsAt
            var cls = found.cls
            let said = own + [evidence.text]
            // A limit with no reset of its own: the words may name it, or the model.
            if cls == .quotaAction, resetsAt == nil, said.contains(where: { spent($0).model }) { cls = .modelQuota }
            if cls == .quotaAction, resetsAt == nil, evidence.kind == "usage_limit_reached" || evidence.kind == nil,
               !any(credits, said), let read = said.lazy.compactMap({ QuotaReset.parse($0, now: now, local: local) }).first {
                resetsAt = read
                cls = .quota
            }
            return RunDiagnosis(cls, .structured, resetsAt: resetsAt, link: cls == .loginRequired ? loginLink(trace, own: own) : nil,
                                status: evidence.status, kind: evidence.kind ?? evidence.code?.rawValue)
        }
        if refused, own.isEmpty { return refusal }
        if var read = byWords(trace, own: own, evidence: evidence, now: now, local: local) {
            read.status = evidence.status
            if read.kind == nil { read.kind = evidence.kind ?? evidence.code?.rawValue }
            return read
        }
        if refused { return refusal }
        if evidence.code == .invalidRequest { return RunDiagnosis(.invalidRequest, .structured, status: evidence.status, kind: "invalid_request") }
        if trace.result == nil, trace.signal != nil || trace.exitCode > 128 {
            return RunDiagnosis(.killed, .process)
        }
        return RunDiagnosis(.unclassified, .none, status: evidence.status, kind: evidence.kind ?? evidence.code?.rawValue)
    }

    /// What the result's own fields decide before anything else.
    static func structuredStop(_ result: [String: Any]) -> RunDiagnosis? {
        if isMaxTurns(result) { return RunDiagnosis(.maxTurns, .structured) }
        let subtype = lowered(result, ["subtype"])[0], ended = lowered(result, ["terminal_reason"])[0]
        if subtype == "error_max_budget_usd" || ended == "budget_exhausted" { return RunDiagnosis(.maxBudget, .structured) }
        if subtype == "error_max_structured_output_retries" { return RunDiagnosis(.modelOutput, .structured, kind: "structured_output_retries") }
        let startup = lowered(result, ["startup_failure_reason"])[0]
        if !startup.isEmpty {
            return RunDiagnosis(startup == "gateway_signin_required" ? .loginRequired : .configuration, .structured, kind: startup)
        }
        return nil
    }

    /// Deterministic errors of the conversation itself, from the failed result's
    /// own messages; with no result at all, the two sentences Claude Code prints
    /// before it starts.
    static func sessionClass(_ trace: RunTrace, own: [String]) -> RunDiagnosis? {
        if any(poisoned, own) { return RunDiagnosis(.poisonedSession, .text) }
        if any(image, own) { return RunDiagnosis(.imageProcessing, .text) }
        if any(unknownSession, own), !trace.worked { return RunDiagnosis(.unknownSession, .text) }
        if trace.result == nil, trace.error == nil, !trace.worked, matches(unknownSessionOnStderr, trace.stderr) { return RunDiagnosis(.unknownSession, .text) }
        return nil
    }

    /// The API error the run ended on, the result's own fields over it. A
    /// rejected window is the reason only of a refusal by a limit.
    static func merged(_ trace: RunTrace) -> ClaudeErrorEvidence {
        var evidence = trace.error ?? ClaudeErrorEvidence()
        if let own = trace.result.flatMap(ClaudeErrorEvidence.read) { evidence = own.over(evidence) }
        if evidence.limit == nil, let limit = trace.limit, limit.rejected { evidence.limit = limit }
        return evidence
    }

    /// A model's own words, whole, or a part of them, or cut.
    private static func isModel(_ text: String, _ trace: RunTrace) -> Bool {
        guard let said = trace.modelText else { return false }
        let cut = text.replacingOccurrences(of: #"\s*(?:…|\.\.\.)$"#, with: "", options: .regularExpression)
        func flat(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        return !cut.isEmpty && flat(said).contains(flat(cut))
    }

    /// What of a failed result the provider, or Claude Code, said. Not what a
    /// model had said and the result repeats. And of `error_during_execution`'s
    /// errors only Claude Code's own sentences: 2.1.332 puts in them its
    /// diagnostic and every error logged while it ran, tools' and MCP servers'
    /// included (read in the binary).
    static func providerWords(_ trace: RunTrace) -> [String] {
        guard let result = trace.result else { return [] }
        var out: [String] = []
        let text = string(result["result"]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, !isModel(text, trace) { out.append(text) }
        let error = string(result["error"]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !error.isEmpty { out.append(error) }
        // After work, what the conversation ended on is on its own last record.
        let logged = lowered(result, ["subtype"])[0] == "error_during_execution"
        if logged, trace.worked { return out }
        for entry in (result["errors"] as? [Any]) ?? [] {
            for message in errorMessages(["errors": [entry]]) where !logged || entry is [String: Any] || matches(claudeSentence, message) { out.append(message) }
        }
        return out
    }

    /// The class the words say. The failed result's own words, or the API
    /// error's, when there are any; standard error and the output's plain lines
    /// only when there are none and nothing had been done: an MCP server's «401
    /// Unauthorized» is not the provider speaking.
    // theirs: packages/adapters/claude-local/src/server/parse.ts#detectClaudeLoginRequired at dadbc495
    // theirs: packages/adapters/claude-local/src/server/parse.ts#isClaudeProviderQuotaError at dadbc495
    // theirs: packages/adapters/claude-local/src/server/parse.ts#isClaudeTransientUpstreamError at dadbc495
    // theirs: packages/adapters/claude-local/src/server/parse.ts#isClaudeModelNotFoundError at dadbc495
    // theirs: packages/adapters/claude-local/src/server/parse.ts#extractClaudeRetryNotBefore at dadbc495
    static func byWords(_ trace: RunTrace, own: [String], evidence: ClaudeErrorEvidence, now: Date, local: TimeZone) -> RunDiagnosis? {
        var said = own
        if !evidence.text.isEmpty { said.append(evidence.text) }
        let errors = trace.stderr.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        var structured = true
        if said.isEmpty {
            // Before anything was done and by its own end, what it printed is
            // Claude Code's. After, it may be a tool's, a hook's, a server's.
            guard !trace.worked, trace.signal == nil, trace.result.map({ ownMessages($0).isEmpty }) ?? true else { return nil }
            structured = false
            said = trace.plain + errors
        }
        let lines = said.joined(separator: "\n").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }
        let whole = lines.joined(separator: "\n")
        if structured, isToolDefinition(whole) { return RunDiagnosis(.configuration, .text, kind: toolCause) }
        if matches(account, whole) { return RunDiagnosis(.accountAction, .text) }
        // The login prompt anywhere; a token failure only in a failed run's own
        // fields, since a model may write those words as prose.
        if any(loginPrompt, lines) || (structured ? matches(tokenFailure, whole) : any(tokenFailureOnStderr, errors)) {
            return RunDiagnosis(.loginRequired, .text, link: loginLink(trace, own: own))
        }
        if matches(credits, whole) { return RunDiagnosis(.quotaAction, .text) }
        let resetsAt = trace.limit.flatMap { $0.rejected ? $0.resetsAt : nil } ?? QuotaReset.parse(whole, now: now, local: local)
        let whose = spent(whole)
        if whose.model { return RunDiagnosis(resetsAt == nil ? .modelQuota : .quota, .text, resetsAt: resetsAt) }
        if whose.window || matches(quota, whole) { return RunDiagnosis(resetsAt == nil ? .quotaAction : .quota, .text, resetsAt: resetsAt) }
        if matches(connection, whole) { return RunDiagnosis(.connection, .text) }
        if matches(transient, whole) { return RunDiagnosis(.busy, .text) }
        if matches(modelNotFound, whole) { return RunDiagnosis(.modelNotFound, .text) }
        return nil
    }
}
