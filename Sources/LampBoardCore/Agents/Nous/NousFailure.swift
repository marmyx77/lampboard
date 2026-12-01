// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/hermes/src/gateway/server/terminal-failure.ts at dadbc495
// (`classifyTerminalFailure`, `parseTerminalRetryNotBefore`: quota codes, transient
// codes, the HTTP status in a message, a gateway that shut down). MIT, Copyright (c)
// 2025 Paperclip AI. Changed: the families are LampBoard's classes, and the same
// words read what its program prints, not only what its API server answers.
// See Ported/PAPERCLIP.md.
// E-H6, E-H1.
import Foundation

/// Why a run of Hermes Agent failed, from its API server's last word or its program's. Pure.
public enum NousFailure {

    static let failed: Set<String> = ["failed", "error"]
    static let cancelled: Set<String> = ["cancelled", "canceled", "stopped", "interrupted"]
    public static let terminal: Set<String> = failed.union(cancelled).union(["completed"])

    static let quotaCodes: Set<String> = ["insufficient_quota", "usage_limit_reached", "quota_exceeded", "billing_hard_limit_reached"]
    static let transientCodes: Set<String> = ["rate_limit_error", "overloaded_error", "service_unavailable", "api_connection_error", "server_error",
                                              "internal_server_error", "bad_gateway", "gateway_timeout", "too_many_requests"]

    static let quota = try! NSRegularExpression(pattern: #"(?:insufficient_quota|usage\s+limit\s+reached|usage\s+cap\s+reached|quota\s+exceeded|exceeded\s+your\s+(?:current\s+)?quota|you(?:'|’)ve\s+hit\s+your\s+(?:\w+\s+)?limit|session\s+limit\s+(?:reached|exceeded)|out\s+of\s+extra\s+usage|5[-\s]?hour\s+limit\s+reached|weekly\s+limit\s+reached|servicequotaexceededexception)"#, options: [.caseInsensitive])
    static let httpStatus = try! NSRegularExpression(pattern: #"(?:^|[^\w])(?:http(?:/\d+(?:\.\d+)?)?|status(?:[_\s-]?code)?|api\s+error)\s*[:=]?\s*(\d{3})\b"#, options: [.caseInsensitive])
    static let transient = try! NSRegularExpression(pattern: #"(?:\b(?:http(?:/\d+(?:\.\d+)?)?|status(?:[_\s-]?code)?|api\s+error)\s*[:=]?\s*(?:429|500|502|503|504|529)\b|rate[-\s_]?limit(?:ed|_error)?|too\s+many\s+requests|overloaded(?:_error)?|server\s+overloaded|service\s+unavailable|bad\s+gateway|gateway\s+timeout|temporarily\s+unavailable|high\s+demand|try\s+again\s+later|throttl(?:ed|ing)|throttlingexception)"#, options: [.caseInsensitive])
    static let shutdown = try! NSRegularExpression(pattern: #"(?:gateway\s+(?:shutdown|restart)|(?:shutdown|restart)\s+interrupted\s+the\s+run)"#, options: [.caseInsensitive])
    /// Nothing answered at all: the network, or a server that is not there.
    static let unreachable = try! NSRegularExpression(pattern: #"(?:connection\s+refused|ECONNREFUSED|APIConnectionError|connection\s+error|failed\s+to\s+establish\s+a\s+new\s+connection|name\s+or\s+service\s+not\s+known|network\s+is\s+unreachable|timed?\s*out\s+connecting)"#, options: [.caseInsensitive])
    static let signIn = try! NSRegularExpression(pattern: #"(?:invalid[_\s-]?api[_\s-]?key|incorrect\s+api\s+key|authentication[_\s]?error|unauthori[sz]ed|no\s+api\s+key|api\s+key\s+(?:is\s+)?(?:missing|required|not\s+set))"#, options: [.caseInsensitive])
    static let modelGone = try! NSRegularExpression(pattern: #"(?:model[_\s]not[_\s]found|unknown\s+model|model\s+\S+\s+(?:does\s+not\s+exist|not\s+found))"#, options: [.caseInsensitive])

    static func matches(_ re: NSRegularExpression, _ text: String?) -> Bool {
        guard let text else { return false }
        return re.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    static func statusCode(in message: String?) -> Int? {
        guard let message, let word = NousOutput.first(httpStatus, message)?.first, let code = Int(word), (100...599).contains(code) else { return nil }
        return code
    }

    static func number(_ value: Engine.JSON?) -> Int? {
        switch value {
        case .number(let n)? where n == n.rounded() && (100...599).contains(n): return Int(n)
        case .string(let s)? where s.trimmingCharacters(in: .whitespaces).range(of: #"^\d{3}$"#, options: .regularExpression) != nil:
            return Int(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    public static func text(_ value: Engine.JSON?) -> String? {
        guard case .string(let s)? = value else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    public static func object(_ value: Engine.JSON?) -> [String: Engine.JSON]? {
        if case .object(let o)? = value { return o }
        return nil
    }

    // theirs: packages/adapters/hermes/src/gateway/server/terminal-failure.ts#parseTerminalRetryNotBefore at dadbc495
    /// When it may be asked again, as its last word said: a moment, or seconds from now.
    public static func retryNotBefore(_ payload: [String: Engine.JSON], now: Date) -> Date? {
        let nested = object(payload["error"]) ?? [:]
        for source in [payload, nested] {
            for key in ["retry_not_before", "retryNotBefore"] {
                if let said = text(source[key]), let at = moment(said) { return at }
            }
        }
        // The first that is said is the one read, as theirs reads it.
        for source in [payload, nested] {
            for key in ["retry_after", "retryAfter", "retry_after_seconds", "retryAfterSeconds"] {
                if let value = source[key] { return retryAfter(value, now: now) }
            }
        }
        return nil
    }

    /// Seconds from now, or a moment, as a `retry_after` writes them.
    static func retryAfter(_ value: Engine.JSON, now: Date) -> Date? {
        if case .number(let seconds) = value { return seconds.isFinite && seconds > 0 ? later(now, seconds) : nil }
        guard case .string(let raw) = value else { return nil }
        let said = raw.trimmingCharacters(in: .whitespaces)
        if said.range(of: #"^\d+(?:\.\d+)?$"#, options: .regularExpression) != nil {
            guard let seconds = Double(said), seconds > 0 else { return nil }
            return later(now, seconds)
        }
        return moment(said)
    }

    /// Past what a date can be, nothing is said (theirs: an out of range `retry_after` is ignored).
    static func later(_ now: Date, _ seconds: Double) -> Date? {
        let span = (seconds * 1000).rounded(.up) / 1000
        return span < 8.64e12 ? now.addingTimeInterval(span) : nil
    }

    static func moment(_ text: String) -> Date? {
        let full = ISO8601DateFormatter()
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        if let at = full.date(from: text) ?? plain.date(from: text) { return at }
        // An HTTP date, as a `Retry-After` header writes one.
        let http = DateFormatter()
        http.locale = Locale(identifier: "en_US_POSIX")
        http.timeZone = TimeZone(identifier: "GMT")
        http.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return http.date(from: text)
    }

    /// The family of a terminal word, in LampBoard's classes.
    public struct Verdict: Equatable, Sendable {
        public var code: RunErrorClass?
        public var retryNotBefore: Date?
        public var shutdown = false
    }

    // theirs: packages/adapters/hermes/src/gateway/server/terminal-failure.ts#classifyTerminalFailure at dadbc495
    public static func classify(status: String, payload: [String: Engine.JSON], message: String?, now: Date) -> Verdict {
        var verdict = Verdict()
        if failed.contains(status) {
            let nested = object(payload["error"])
            let code = (text(nested?["code"]) ?? text(payload["error_code"]) ?? text(payload["errorCode"]))?.lowercased()
            let type = (text(nested?["type"]) ?? text(payload["error_type"]) ?? text(payload["errorType"]))?.lowercased()
            let http = number(nested?["status_code"] ?? nested?["statusCode"] ?? nested?["status"] ?? payload["status_code"] ?? payload["statusCode"]
                              ?? payload["http_status"] ?? payload["httpStatus"]) ?? statusCode(in: message)
            if code.map(quotaCodes.contains) == true || type.map(quotaCodes.contains) == true || matches(quota, message) {
                verdict.code = .quota
            } else if !(http.map { (400..<500).contains($0) && $0 != 429 } ?? false) {
                let transientStatus = http == 429 || http == 529 || (http.map { $0 >= 500 } ?? false)
                let transientField = type.map(transientCodes.contains) == true || code.map(transientCodes.contains) == true
                if transientStatus || transientField || matches(transient, message) { verdict.code = .busy }
            }
        } else if cancelled.contains(status), matches(shutdown, message) {
            verdict.code = .busy
            verdict.shutdown = true
        }
        if verdict.code != nil { verdict.retryNotBefore = retryNotBefore(payload, now: now) }
        return verdict
    }

    /// What its program's failure says, in LampBoard's classes: its words are those its API
    /// server answers with, and a session it was told to go on is named by its id.
    public static func diagnose(errors: [String], stdout: String, resumed: String?, exitCode: Int32, signal: Int32?) -> RunErrorClass {
        let said = errors.joined(separator: "\n")
        // Its own word that the session it was given is not there, and only that: what it did
        // before it said so stays a failure of its own, and the session is not dropped for it.
        if let resumed, errors.count == 1, errors[0].replacingOccurrences(of: #"\x1B\[[0-9;]*m"#, with: "", options: .regularExpression)
            .range(of: "^Session \(NSRegularExpression.escapedPattern(for: resumed)) not found\\.?$", options: .regularExpression) != nil {
            return .unknownSession
        }
        if matches(quota, said) { return .quota }
        if matches(signIn, said) || [401, 403].contains(statusCode(in: said) ?? 0) { return .loginRequired }
        if matches(modelGone, said) { return .modelNotFound }
        if matches(unreachable, said) { return .connection }
        let verdict = classify(status: "failed", payload: [:], message: said, now: Date())
        if let code = verdict.code { return code }
        return signal != nil ? .killed : .unclassified
    }
}
