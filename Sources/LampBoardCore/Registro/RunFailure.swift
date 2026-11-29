// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/parse.ts at dadbc495, the failure
// classifiers (`detectClaudeLoginRequired`, `isClaudeProviderQuotaError`,
// `isClaudeTransientUpstreamError`, `isClaudeMaxTurnsResult`,
// `isClaudeRefusalResult`, `isClaudeUnknownSessionError`, …). MIT, Copyright (c)
// 2025 Paperclip AI. Changed: one function returning one category, in the order
// Paperclip's checks exclude each other. See Ported/PAPERCLIP.md.
import Foundation

/// Why a headless `claude -p --output-format stream-json` run failed, read from
/// its final result record and its output (§10). The category decides what the
/// Registro does: a login is the person's (`only_you`), a quota waits for its
/// reset (`quota_exhausted`), a transient error is retried, the rest is a problem.
public enum RunFailure: Sendable, Equatable {
    case loginRequired
    case quotaExhausted(resetsAt: Date?)
    case transient
    case modelNotFound
    case maxTurns
    case refusal
    case unknownSession
    case imageProcessing
    case other(String)

    /// - Parameters:
    ///   - result: the run's final `{"type":"result",…}` record, when it wrote one.
    ///   - succeeded: the run exited cleanly and its result is not an error.
    /// - Returns: nil when nothing failed.
    public static func classify(result: [String: Any]?, stdout: String, stderr: String, succeeded: Bool, now: Date) -> RunFailure? {
        let subtype = result.map { string($0["subtype"]).lowercased() } ?? ""
        let reasons = result.map { lowered($0, ["stop_reason", "stopReason", "error_code", "errorCode"]) } ?? []
        // A policy refusal exits cleanly: read from the structured fields alone.
        if subtype == "model_refusal" || subtype == "refusal" || reasons.contains("refusal") { return .refusal }
        if subtype == "error_max_turns" || reasons.contains(where: { ["max_turns", "max_turns_exhausted", "turn_limit", "turn_limit_exhausted"].contains($0) }) { return .maxTurns }
        let resultText = result.map { string($0["result"]).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        let errors = result.map(errorMessages) ?? []
        let failedResult = result.map { r in
            (r["is_error"] as? Bool) == true || subtype.hasPrefix("error")
                || [401, 403].contains((r["api_error_status"] as? Int) ?? (r["error_status"] as? Int) ?? 0)
                || !string(r["error"]).isEmpty || !errors.isEmpty
        } ?? false
        if succeeded && !failedResult { return nil }
        let messages = ([resultText] + errors).filter { !$0.isEmpty }
        if messages.contains(where: { matches(unknownSessionPattern, $0) }) { return .unknownSession }
        if messages.contains(where: { matches(imageProcessingPattern, $0) }) { return .imageProcessing }
        // The login prompt anywhere in the output; a token failure only in a
        // failed run's own fields, since a model may write those words as prose.
        // Not the stream-json records themselves: a counter («"output_tokens":529»)
        // or a tool's output («401 Unauthorized») is not the provider speaking.
        // The run's own fields, stderr, and stdout lines that are not JSON.
        let plainOut = stdout.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("{") }
        let lines = ([resultText] + errors + plainOut.map(String.init) + [stderr]).joined(separator: "\n")
            .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let terminal = ([resultText, result.map { string($0["error"]) } ?? ""] + errors).filter { !$0.isEmpty }.joined(separator: "\n")
        if lines.contains(where: { matches(loginPromptPattern, $0) }) || (failedResult && matches(tokenFailurePattern, terminal)) { return .loginRequired }
        let haystack = lines.joined(separator: "\n")
        if matches(providerQuotaPattern, haystack) { return .quotaExhausted(resetsAt: QuotaReset.parse(haystack, now: now)) }
        if matches(transientUpstreamPattern, haystack) { return .transient }
        if matches(modelNotFoundPattern, haystack) { return .modelNotFound }
        let detail = resultText.isEmpty ? (errors.first ?? "") : resultText
        return .other(["Claude run failed", subtype.isEmpty ? nil : "subtype=\(subtype)", detail.isEmpty ? nil : detail].compactMap { $0 }.joined(separator: ": "))
    }
}
