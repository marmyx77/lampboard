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

    static func rx(_ pattern: String) -> NSRegularExpression? { try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) }

    static let loginPromptPattern = rx(#"(?:not\s+logged\s+in|please\s+log\s+in|please\s+run\s+(?:`?claude\s+login`?|/login)|login\s+required|requires\s+login|unauthorized|authentication\s+required|invalid\s+api\s+key[\s\S]{0,120}(?:/login|claude\s+login|log\s+in))"#)
    static let tokenFailurePattern = rx(#"(?:authentication[_\s-](?:failed|error)|failed\s+to\s+authenticate|invalid\s+bearer\s+token|(?:invalid|expired|revoked)[\s\S]{0,40}(?:bearer|oauth|access)\s+token|(?:bearer|oauth|access)\s+token[\s\S]{0,40}(?:is\s+)?(?:invalid|expired|revoked))"#)
    static let transientUpstreamPattern = rx(#"(?:rate[-\s]?limit(?:ed)?|rate_limit_error|too\s+many\s+requests|\b429\b|overloaded(?:_error)?|server\s+overloaded|service\s+unavailable|\b503\b|\b529\b|high\s+demand|try\s+again\s+later|temporarily\s+unavailable|throttl(?:ed|ing)|throttlingexception|servicequotaexceededexception|out\s+of\s+extra\s+usage|extra\s+usage\b|claude\s+usage\s+limit\s+reached|5[-\s]?hour\s+limit\s+reached|weekly\s+limit\s+reached|usage\s+limit\s+reached|usage\s+cap\s+reached)"#)
    static let providerQuotaPattern = rx(#"(?:you(?:'|’)ve\s+hit\s+your\s+(?:\w+\s+)?limit|session\s+limit\s+(?:reached|exceeded)|out\s+of\s+extra\s+usage|extra\s+usage\b|claude\s+usage\s+limit\s+reached|5[-\s]?hour\s+limit\s+reached|weekly\s+limit\s+reached|usage\s+limit\s+reached|usage\s+cap\s+reached|servicequotaexceededexception)"#)
    static let modelNotFoundPattern = rx(#"(?:\b404\b[\s\S]{0,120})?(?:model[\s_-]*(?:not[\s_-]*found|does not exist|unknown|invalid)|unknown[\s_-]*model)"#)
    static let unknownSessionPattern = rx(#"no conversation found with session id|unknown session|session .* not found|not a valid UUID|--resume requires a valid session|is not a UUID|does not match any session title"#)
    static let imageProcessingPattern = rx(#"could not process image"#)

    static func matches(_ re: NSRegularExpression?, _ text: String) -> Bool {
        guard let re else { return false }
        return re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    static func string(_ value: Any?) -> String { (value as? String) ?? "" }

    static func errorMessages(_ result: [String: Any]) -> [String] {
        ((result["errors"] as? [Any]) ?? []).compactMap { entry in
            if let text = entry as? String { let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines); return trimmed.isEmpty ? nil : trimmed }
            guard let object = entry as? [String: Any] else { return nil }
            return [string(object["message"]), string(object["error"]), string(object["code"])].first { !$0.isEmpty }
        }
    }

    static func lowered(_ result: [String: Any], _ keys: [String]) -> [String] {
        keys.map { string(result[$0]).trimmingCharacters(in: .whitespaces).lowercased() }
    }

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
