// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/parse.ts at dadbc495, the failure
// classifiers (`detectClaudeLoginRequired`, `isClaudeProviderQuotaError`,
// `isClaudeTransientUpstreamError`, `isClaudeMaxTurnsResult`,
// `isClaudeRefusalResult`, `isClaudeUnknownSessionError`, …). MIT, Copyright (c)
// 2025 Paperclip AI. Changed: one function returning one category, in the order
// Paperclip's checks exclude each other. See Ported/PAPERCLIP.md.
import Foundation

/// The provider's words each category is read from, and what reads them.
extension RunFailure {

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
}
