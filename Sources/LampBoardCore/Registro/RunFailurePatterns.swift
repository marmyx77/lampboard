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

/// The words each class is read from, and what reads the result's own messages.
extension RunFailure {

    static func rx(_ pattern: String) -> NSRegularExpression? { try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) }

    /// What Claude Code says itself, whole: a tool's sentence may begin the same
    /// («Credit balance is too low (OpenAI)»), and does not end the same.
    static let claudeSentence = rx(#"^(?:error:\s*)?(?:"#
        + #"API Error: \d{3}(?:\s*\{[\s\S]*|\s+(?:[a-z]+_error|overloaded|internal server error|unauthorized|forbidden|too many requests|service unavailable)\b[^()\n]{0,40})?"#
        + #"|API Error: (?:connection error|request timed out|the operation timed out|response stalled mid-stream|unable to connect to api)[^()\n]{0,80}"#
        + #"|not logged in(?: · .{1,60}/login)?|please run /login(?: · .{0,80})?|invalid api key(?: · (?:please run /login|fix external api key))?|missing api key · run /login"#
        + #"|failed to authenticate[.:]? ?(?:oauth session expired[^()\n]{0,60}|api error: 401[^()\n]{0,80})?|oauth refresh failed \(\d{3} [a-z_]+\)|oauth token (?:has expired|revoked)(?:[. ·].{0,60}/login.{0,10})?"#
        + #"|your session has expired\.(?: run /login\.)?|your organization (?:has been disabled|does not have access to claude)[^()\n]{0,80}"#
        + #"|you(?:'|’)?(?:ve|\s+have)\s+(?:hit|reached)\s+your\s+(?:(?!of\b)[^()\n]){0,60}?limit(?:[.!]?| [·-] .{0,120})"#
        + #"|claude usage limit reached.{0,80}|credit balance is too low|no conversation found with session id:? ?\S*|--resume requires a valid session.{0,80}"#
        + #"|there(?:'|’)s an issue with the selected model.{0,200}|[\w .-]{1,40} requires usage credits.{0,120}"#
        + #")$"#)
    static let loginPrompt = rx(#"(?:not\s+logged\s+in|please\s+log\s+in|run\s+(?:`?claude\s+login`?|/login)|login\s+required|requires\s+login|unauthorized|authentication\s+required|invalid\s+api\s+key[\s\S]{0,120}(?:/login|claude\s+login|log\s+in)|oauth\s+refresh\s+failed|session\s+has\s+expired)"#)
    static let tokenFailure = rx(#"(?:authentication[_\s-](?:failed|error)|failed\s+to\s+authenticate|invalid\s+bearer\s+token|(?:invalid|expired|revoked)[\s\S]{0,40}(?:bearer|oauth|access)\s+token|(?:bearer|oauth|access)\s+token[\s\S]{0,40}(?:is\s+|has\s+)?(?:invalid|expired|revoked))"#)
    /// LampBoard's, from the corpus: an account no sign-in repairs.
    static let account = rx(#"organization\s+has\s+(?:disabled|been\s+disabled)|disabled\s+organization|account\s+is\s+on\s+hold|oauth\s+authentication\s+is\s+(?:currently\s+)?not\s+allowed|fix\s+external\s+api\s+key"#)
    /// LampBoard's, from the corpus: credits or billing, which no reset brings back.
    static let credits = rx(#"requires\s+usage\s+credits|usage\s+credits\s+are\s+required|credit\s+balance\s+is\s+too\s+low|spend(?:ing)?\s+limit|402\s+payment\s+required"#)
    /// «You've hit your … limit»: whose it is.
    static let spentLimit = rx(#"you(?:'|’)?(?:ve|\s+have)\s+(?:hit|reached)\s+your\s+((?:[^\n.·]|\.(?=\d)){0,60}?)\s*limit\b"#)
    /// The words of a window, an account or an organization. Any other is a model's name.
    static let windowWords: Set<String> = ["session", "weekly", "usage", "daily", "monthly", "hourly", "hour", "hours", "5", "5-hour", "five-hour", "five", "account",
                                           "plan", "subscription", "extra", "org's", "org’s", "organization's", "organization’s", "team's", "team’s", "rate", "the"]
    static let families: Set<String> = ["opus", "sonnet", "haiku", "fable", "mythos"]

    /// Whose limit is spent, when the words say one is: a model's, or a window's.
    static func spent(_ text: String) -> (model: Bool, window: Bool) {
        guard let spentLimit else { return (false, false) }
        var found = (model: false, window: false)
        for match in spentLimit.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            let words = text[range].lowercased().split { $0.isWhitespace || $0 == "(" || $0 == ")" }.map(String.init)
            // «Sonnet weekly limit» is a window of one model: dated, it comes back.
            if words.contains(where: { word in families.contains { word.hasPrefix($0) } || !windowWords.contains(word) }) { found.model = true } else { found.window = true }
        }
        return found
    }

    static let quota = rx(#"(?:session\s+limit\s+(?:reached|exceeded)|out\s+of\s+extra\s+usage|extra\s+usage\b|claude\s+usage\s+limit\s+reached|5[-\s]?hour\s+limit\s+reached|weekly\s+limit\s+reached|usage\s+limit\s+reached|usage\s+cap\s+reached|servicequotaexceededexception|has\s+no\s+available\s+quota)"#)
    /// LampBoard's, from the corpus: no answer came, or it was cut.
    static let connection = rx(#"can(?:'|’)t\s+reach\s+the\s+api\s+server|\b(?:ENOTFOUND|ECONNREFUSED|ECONNRESET|ECONNABORTED|ETIMEDOUT|EAI_AGAIN|ENETUNREACH|ENETDOWN|EHOSTUNREACH|EPIPE)\b|connection\s+(?:lost|error|closed|reset|refused)|the\s+response\s+stopped\s+arriving|no\s+response\s+from\s+api|unable\s+to\s+connect\s+to\s+api|socket\s+hang\s+up|request\s+timed\s+out"#)
    static let transient = rx(#"(?:rate[-\s]?limit(?:ed)?|rate_limit_error|too\s+many\s+requests|\b429\b|overloaded(?:_error)?|server\s+overloaded|service\s+unavailable|\b503\b|\b529\b|high\s+demand|try\s+again\s+later|temporarily\s+unavailable|throttl(?:ed|ing)|throttlingexception|servicequotaexceededexception)"#)
    static let modelNotFound = rx(#"(?:\b404\b[\s\S]{0,120})?(?:model[\s_-]*(?:not[\s_-]*found|does not exist|unknown|invalid)|unknown[\s_-]*model)"#)
    static let unknownSession = rx(#"no conversation found with session id|unknown session|session .* not found|not a valid UUID|--resume requires a valid session|is not a UUID|does not match any session title"#)
    /// The same, narrow, for a process that died before any record.
    static let unknownSessionOnStderr = rx(#"no conversation found with session id|--resume requires a valid session"#)
    static let poisoned = rx(#"diagnostics\.previous_message_id.*starts with `msg_`"#)
    static let toolPath = rx(#"\btools(?:\.\d+|\[\d+\])(?:\.(?:custom|function))?\.(?:name|input_schema|parameters|description|type)\b"#)
    static let toolProblem = rx(#"at most|too long|max(?:imum)?[_ ]?length|invalid|not valid|must|should|schema|validation|unsupported"#)
    static let toolNamed = rx(#"(?:invalid|unsupported)\s+(?:tool|function)\s+(?:definition|schema|name)|invalid schema for (?:function|tool)"#)
    static let toolCause = "provider_tool_definition_invalid"

    /// A tool the run was started with is one the provider does not take: the same
    /// run fails the same way until the tool, or who gives it, changes.
    // theirs: packages/adapter-utils/src/acpx-engine/terminal-session-failure.ts#classifyToolDefinitionFailure at dadbc495
    static func isToolDefinition(_ text: String) -> Bool {
        (matches(toolPath, text) && matches(toolProblem, text)) || matches(toolNamed, text)
    }

    static let image = rx(#"could not process image"#)
    /// Claude Code's own sentence on standard error, at the start of its line.
    static let tokenFailureOnStderr = rx(#"^(?:error:\s*)?failed\s+to\s+authenticate\b"#)
    /// The query kept: a sign-in address is its query (Paperclip's stops at the «?»).
    static let url = rx(#"https?://[^\s'"`<>()\[\]{}]+"#)

    static func matches(_ re: NSRegularExpression?, _ text: String) -> Bool {
        guard let re else { return false }
        return re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    static func any(_ re: NSRegularExpression?, _ texts: [String]) -> Bool { texts.contains { matches(re, $0) } }

    static func string(_ value: Any?) -> String { (value as? String) ?? "" }

    static func lowered(_ result: [String: Any], _ keys: [String]) -> [String] {
        keys.map { string(result[$0]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    }

    // MARK: the result's own words

    /// `errors`: strings, `{message|error|code}`, or the object's JSON.
    // theirs: packages/adapters/claude-local/src/server/parse.ts#extractClaudeErrorMessages at dadbc495
    static func errorMessages(_ result: [String: Any]) -> [String] {
        ((result["errors"] as? [Any]) ?? []).compactMap { entry in
            if let text = entry as? String {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            guard let object = entry as? [String: Any] else { return nil }
            if let said = [string(object["message"]), string(object["error"]), string(object["code"])].first(where: { !$0.isEmpty }) { return said }
            return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) }
        }
    }

    /// The result's own messages: what the provider, or Claude Code, said.
    // theirs: packages/adapters/claude-local/src/server/parse.ts#collectClaudeTerminalText at dadbc495
    static func ownMessages(_ result: [String: Any]) -> [String] {
        ([string(result["result"]).trimmingCharacters(in: .whitespacesAndNewlines),
          string(result["error"]).trimmingCharacters(in: .whitespacesAndNewlines)] + errorMessages(result)).filter { !$0.isEmpty }
    }

    // theirs: packages/adapters/claude-local/src/server/parse.ts#isClaudeMaxTurnsResult at dadbc495
    static func isMaxTurns(_ result: [String: Any]) -> Bool {
        if lowered(result, ["subtype"]) == ["error_max_turns"] { return true }
        return lowered(result, ["stop_reason", "stopReason", "error_code", "errorCode", "terminal_reason"])
            .contains { ["max_turns", "max_turns_exhausted", "turn_limit", "turn_limit_exhausted"].contains($0) }
    }

    /// A policy refusal exits cleanly: read from the structured fields alone.
    // theirs: packages/adapters/claude-local/src/server/parse.ts#isClaudeRefusalResult at dadbc495
    static func isRefusal(_ result: [String: Any]) -> Bool {
        if ["model_refusal", "refusal"].contains(lowered(result, ["subtype"])[0]) { return true }
        return lowered(result, ["stop_reason", "stopReason", "error_code", "errorCode"]).contains("refusal")
    }

    // theirs: packages/adapters/claude-local/src/server/parse.ts#isClaudeUnknownSessionError at dadbc495
    static func isUnknownSession(_ result: [String: Any]) -> Bool { any(unknownSession, ownMessages(result)) }
    // theirs: packages/adapters/claude-local/src/server/parse.ts#isClaudePoisonedPreviousMessageIdError at dadbc495
    static func isPoisoned(_ result: [String: Any]) -> Bool { any(poisoned, ownMessages(result)) }
    // theirs: packages/adapters/claude-local/src/server/parse.ts#isClaudeImageProcessingError at dadbc495
    static func isImage(_ result: [String: Any]) -> Bool { any(image, ownMessages(result)) }

    // MARK: where to sign in

    /// The first address of the provider's own site in what the run said, its
    /// trailing punctuation left out. Not another's: what a process prints is
    /// not trusted to send the person anywhere (Paperclip takes any address).
    static func loginLink(_ trace: RunTrace, own: [String]) -> String? {
        providerLink(in: (own + trace.plain + [trace.stderr]).joined(separator: "\n"))
    }

    // theirs: packages/adapters/claude-local/src/server/parse.ts#extractClaudeLoginUrl at dadbc495
    static func providerLink(in text: String) -> String? {
        guard let url else { return nil }
        for match in url.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            let cleaned = String(text[range]).replacingOccurrences(of: #"[\])}.!,?;:'"]+$"#, with: "", options: .regularExpression)
            if isProvider(cleaned) { return cleaned }
        }
        return nil
    }

    /// An address of the provider's own site, as it is written and whatever a
    /// parser would make of it: https, then the host and nothing else — no name
    /// before it, no port after it — which is the provider's or one under it.
    static let providerAddress = rx(#"^https://(?:[a-z0-9-]+\.)*(?:claude\.ai|claude\.com|anthropic\.com)(?:[/?#][\x21-\x5B\x5D-\x7E]*)?$"#)

    static func isProvider(_ address: String) -> Bool {
        guard let providerAddress else { return false }
        return providerAddress.firstMatch(in: address, range: NSRange(address.startIndex..., in: address))?.range.length == address.utf16.count
    }
}
