// W1: replace with LampBoardCore (StopFailureReason)
import Foundation

/// Why a turn stopped without reaching the end. A closed set: anything unknown
/// becomes `unknown`, because an empty label on a row is worse than a generic one.
enum StopReason: String, CaseIterable, Codable, Sendable, Equatable {
    case rateLimit = "rate_limit"
    case overloaded = "overloaded"
    case authenticationFailed = "authentication_failed"
    case oauthOrgNotAllowed = "oauth_org_not_allowed"
    case billingError = "billing_error"
    case invalidRequest = "invalid_request"
    case modelNotFound = "model_not_found"
    case serverError = "server_error"
    case maxOutputTokens = "max_output_tokens"
    case unknown = "unknown"
    case commandFailed = "command_failed"

    static func from(rawValue: String?) -> StopReason {
        guard let rawValue, !rawValue.isEmpty else { return .unknown }
        return StopReason(rawValue: rawValue) ?? .unknown
    }

    /// The row's right-hand slot.
    var shortLabel: String {
        switch self {
        case .rateLimit: return "rate limit"
        case .overloaded: return "overloaded"
        case .authenticationFailed: return "auth"
        case .oauthOrgNotAllowed: return "org"
        case .billingError: return "billing"
        case .invalidRequest: return "request"
        case .modelNotFound: return "model"
        case .serverError: return "server"
        case .maxOutputTokens: return "truncated"
        case .unknown: return "API error"
        case .commandFailed: return "exit"
        }
    }

    /// The second line and the card.
    var detailedLabel: String {
        switch self {
        case .rateLimit: return "request limit reached"
        case .overloaded: return "service overloaded"
        case .authenticationFailed: return "authentication failed"
        case .oauthOrgNotAllowed: return "organization not allowed"
        case .billingError: return "billing problem"
        case .invalidRequest: return "invalid request"
        case .modelNotFound: return "model not found"
        case .serverError: return "server error"
        case .maxOutputTokens: return "answer truncated at maximum length"
        case .unknown: return "turn interrupted by an API error"
        case .commandFailed: return "the command exited with an error"
        }
    }
}
