import Foundation

/// Claude Code's own code for an API error, as its stream (`error` on an
/// assistant record) and its transcripts write it. The list is the one in the
/// schema of 2.1.332, read in the binary; a code it does not have is kept as
/// text and read as none.
public enum ClaudeErrorCode: String, Sendable, CaseIterable {
    case authenticationFailed = "authentication_failed"
    case oauthOrgNotAllowed = "oauth_org_not_allowed"
    case accountOnHold = "account_on_hold"
    case verificationRequired = "verification_required"
    case billingError = "billing_error"
    case rateLimit = "rate_limit"
    case overloaded
    case invalidRequest = "invalid_request"
    case modelNotFound = "model_not_found"
    case serverError = "server_error"
    case unknown
    case maxOutputTokens = "max_output_tokens"
    case cloudCredentialError = "cloud_credential_error"
}

/// What the provider said about a window: the `rate_limit_info` of a
/// `rate_limit_event`, or `quotaLimits` on a transcript's record.
public struct ClaudeRateLimit: Sendable, Equatable {
    public var status: String
    public var resetsAt: Date?
    /// `five_hour`, `seven_day`, `seven_day_opus`…
    public var type: String?

    public init(status: String, resetsAt: Date? = nil, type: String? = nil) {
        self.status = status
        self.resetsAt = resetsAt
        self.type = type
    }

    public var rejected: Bool { status == "rejected" }

    /// - Parameter value: the object, in either spelling; nil when it is not one.
    public static func read(_ value: Any?) -> ClaudeRateLimit? {
        guard let object = value as? [String: Any], let status = object["status"] as? String else { return nil }
        let seconds = ((object["resetsAt"] ?? object["resets_at"]) as? NSNumber)?.doubleValue
        // Seconds, as 2.1 writes it. A value of another size is no date.
        let at = seconds.flatMap { $0 > 1_000_000_000 && $0 < 100_000_000_000 ? Date(timeIntervalSince1970: $0) : nil }
        return ClaudeRateLimit(status: status, resetsAt: at, type: (object["rateLimitType"] ?? object["rate_limit_type"]) as? String)
    }
}

/// The structured fields of one API error, wherever they are written: an
/// assistant record of the stream, the same in a transcript (camel case), or the
/// result that repeats them.
public struct ClaudeErrorEvidence: Sendable, Equatable {
    public var code: ClaudeErrorCode?
    /// `api_error`: the typed kind, when Claude Code has one.
    public var kind: String?
    public var status: Int?
    /// `error.details.error_code` of the response.
    public var serverCode: String?
    /// `error.type` of the response.
    public var serverType: String?
    public var limit: ClaudeRateLimit?
    public var text: String

    public init(code: ClaudeErrorCode? = nil, kind: String? = nil, status: Int? = nil, serverCode: String? = nil,
                serverType: String? = nil, limit: ClaudeRateLimit? = nil, text: String = "") {
        self.code = code
        self.kind = kind
        self.status = status
        self.serverCode = serverCode
        self.serverType = serverType
        self.limit = limit
        self.text = text
    }

    /// Nothing structured was said.
    public var isEmpty: Bool { code == nil && kind == nil && status == nil && serverCode == nil && serverType == nil && limit == nil }

    /// The fields of a record; nil when it carries no error.
    public static func read(_ record: [String: Any]) -> ClaudeErrorEvidence? {
        func string(_ keys: String...) -> String? {
            for key in keys { if let value = record[key] as? String, !value.isEmpty { return value } }
            return nil
        }
        let params = (record["api_error_params"] ?? record["apiErrorParams"]) as? [String: Any]
        var evidence = ClaudeErrorEvidence()
        evidence.code = string("error").flatMap { ClaudeErrorCode(rawValue: $0) }
        evidence.kind = string("api_error", "apiError")
        evidence.status = statusOf(record)
        evidence.serverCode = string("api_error_code", "apiErrorCode")
        evidence.serverType = string("api_error_type", "apiErrorType")
        evidence.limit = ClaudeRateLimit.read(record["quotaLimits"]) ?? ClaudeRateLimit.read(params?["rate_limit_info"])
        let flagged = (record["is_api_error_message"] ?? record["isApiErrorMessage"]) as? Bool == true
        guard flagged || !evidence.isEmpty else { return nil }
        evidence.text = texts(record)
        return evidence
    }

    /// `api_error_status`, or its older name; nil when absent or not a status.
    static func statusOf(_ record: [String: Any]) -> Int? {
        for key in ["api_error_status", "apiErrorStatus", "error_status"] {
            if let n = (record[key] as? NSNumber)?.intValue, (400...599).contains(n) { return n }
        }
        return nil
    }

    static func texts(_ record: [String: Any]) -> String {
        if let result = record["result"] as? String { return result }
        let content = (record["message"] as? [String: Any])?["content"]
        if let text = content as? String { return text }
        return ((content as? [Any]) ?? []).compactMap { ($0 as? [String: Any])?["text"] as? String }.joined(separator: "\n")
    }

    /// Laid over what came before it: a field said later is the one that holds.
    public func over(_ earlier: ClaudeErrorEvidence) -> ClaudeErrorEvidence {
        ClaudeErrorEvidence(code: code ?? earlier.code, kind: kind ?? earlier.kind, status: status ?? earlier.status,
                            serverCode: serverCode ?? earlier.serverCode, serverType: serverType ?? earlier.serverType,
                            limit: limit ?? earlier.limit, text: text.isEmpty ? earlier.text : text)
    }
}

extension ClaudeErrorEvidence {

    /// The typed kinds of 2.1.332, each with its class. An unknown one is read
    /// as absent, as the schema asks.
    static let kinds: [String: RunErrorClass] = [
        "max_output_tokens": .modelOutput, "empty_completion": .modelOutput, "malformed_tool_use_exhausted": .modelOutput,
        "dlp_request_denied": .denied, "hook_denied": .denied, "safety_monitor_blocked": .refusal,
        "claude_code_version_too_old": .configuration, "effort_requires_thinking": .configuration,
        "advisor_incompatible": .configuration, "no_allowed_fallback": .configuration,
        "model_substitution_disabled": .configuration, "unattended_start_limit": .denied,
        "unattended_start_unconfirmed": .denied, "tool_history_mismatch": .poisonedSession,
        "autocompact_thrashing": .invalidRequest, "pdf_too_large": .invalidRequest, "pdf_password_protected": .invalidRequest,
        "media_removed": .invalidRequest, "message_over_context_limit": .invalidRequest,
        "stored_login_refused": .loginRequired, "oauth_refresh_store_refused": .loginRequired,
        "gateway_signin_required": .loginRequired, "gateway_session_expired": .loginRequired,
        "no_response": .connection, "connection_failed": .connection, "stream_idle_timeout": .connection, "computer_slept": .connection,
        "tls_untrusted_ca": .networkAction, "tls_cert_signature_failure": .networkAction, "gateway_content_type": .networkAction,
        "network_edge_blocked": .networkAction,
        "provider_credentials": .accountAction, "api_key_auth_disabled": .accountAction, "org_disabled_credential": .accountAction,
        "invalid_credential_header": .accountAction, "named_profile_unusable": .accountAction, "field_not_granted": .accountAction,
        "model_requires_usage_credits": .quotaAction, "long_context_credits_required": .quotaAction, "consent_unanswered": .quotaAction,
    ]

    /// The class the structured fields alone decide, or nil when they do not.
    /// `resetsAt` beside it comes from the same fields.
    public var structured: (cls: RunErrorClass, resetsAt: Date?)? {
        if kind == "usage_limit_reached" { return limited }
        if let kind, let cls = Self.kinds[kind] { return (cls, nil) }
        if serverCode == "credits_required" { return (.quotaAction, nil) }
        if let code, let found = byCode(code) { return found }
        guard let status else { return nil }
        switch status {
        case 401: return (.loginRequired, nil)
        case 402: return (.quotaAction, nil)
        case 429: return limit?.rejected == true ? limited : nil
        case 500...599: return (.busy, nil)
        // 403 may be a login, an organization or a filter, 404 a model or a
        // route, 400 anything: the words say which.
        default: return nil
        }
    }

    /// A refusal by a limit: one that names its reset is waited for, one that
    /// does not needs a person (E-F8).
    private var limited: (cls: RunErrorClass, resetsAt: Date?) {
        guard let resetsAt = limit?.resetsAt else { return (.quotaAction, nil) }
        return (.quota, resetsAt)
    }

    private func byCode(_ code: ClaudeErrorCode) -> (cls: RunErrorClass, resetsAt: Date?)? {
        switch code {
        case .authenticationFailed: return (.loginRequired, nil)
        case .oauthOrgNotAllowed, .accountOnHold, .verificationRequired, .cloudCredentialError: return (.accountAction, nil)
        case .billingError: return (.quotaAction, nil)
        case .rateLimit:
            // The window's own refusal is a limit; without one a 429 is a
            // throttle, an entitlement or an old record: the words say which.
            guard let limit, limit.rejected else { return nil }
            return limited
        case .overloaded: return (.busy, nil)
        // No status: no answer came (a transcript of 2.1.250–2.1.310 has no kind).
        case .serverError: return (status == nil ? .connection : .busy, nil)
        case .modelNotFound: return (.modelNotFound, nil)
        case .maxOutputTokens: return (.modelOutput, nil)
        // A 400 may be a poisoned history or an image: the words are read first.
        case .invalidRequest, .unknown: return nil
        }
    }
}
