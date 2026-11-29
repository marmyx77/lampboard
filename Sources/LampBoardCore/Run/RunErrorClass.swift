import Foundation

/// What ended a run, as a closed list: what the person is told, and what a
/// retry reads, depends on it and on nothing else. The order of the cases is no
/// order of precedence (`RunFailure.diagnose` has it).
///
/// `unclassified` is a class: the run failed and nothing here says why. It
/// surfaces as one item with the evidence, instead of passing for one of the
/// others (D215).
public enum RunErrorClass: String, Codable, Sendable, CaseIterable {
    /// The account is signed out, or its sign-in expired.
    case loginRequired = "login_required"
    /// The account, its organization or its credentials need a person: a
    /// sign-in does not clear it.
    case accountAction = "account_action"
    /// A window is spent and comes back by itself.
    case quota
    /// A spent quota a person clears (credits, billing): it never comes back by itself.
    case quotaAction = "quota_action"
    /// One model's own limit: another model goes on, credits do, time may.
    case modelQuota = "model_quota"
    /// The provider answered that it is busy or limiting.
    case busy
    /// No answer from the provider: the network, a cut stream, a machine that slept.
    case connection
    /// A network in between refuses, and waiting does not change it.
    case networkAction = "network_action"
    case modelNotFound = "model_not_found"
    case maxTurns = "max_turns"
    /// The dollars the run was given are spent (`error_max_budget_usd`).
    case maxBudget = "max_budget"
    case refusal
    /// A policy of the organization, a hook or a filter refused the request.
    case denied
    case unknownSession = "unknown_session"
    /// The conversation on disk is one the provider refuses for ever.
    case poisonedSession = "poisoned_session"
    case imageProcessing = "image_processing"
    /// What was asked is too large or malformed: the same request fails the same way.
    case invalidRequest = "invalid_request"
    /// The model's answer was cut at its limit, empty, or not in the shape asked.
    case modelOutput = "model_output"
    /// What the run was started with is wrong: a setting, a folder, a version.
    case configuration
    /// It could not be started at all.
    case couldNotStart = "could_not_start"
    case timeout
    /// No output and no work of its own for the inactivity limit.
    case inactivity
    /// Stopped past its token budget.
    case overBudget = "over_budget"
    case emptyResult = "empty_result"
    /// A clean exit and no result record.
    case noResult = "no_result"
    /// A signal ended it before it said how it went.
    case killed
    case unclassified

    /// A value a later version wrote reads as unclassified, never as a line lost.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = RunErrorClass(rawValue: raw) ?? .unclassified
    }

    /// The category the contract carries (`TaskFailure.Category`): the closed
    /// list of 2.6, which an older `lampd` reads.
    public var category: TaskFailure.Category {
        switch self {
        case .loginRequired: return .loginRequired
        case .quota, .quotaAction, .modelQuota: return .quotaExhausted
        case .busy, .connection: return .transient
        case .modelNotFound: return .modelNotFound
        case .maxTurns: return .maxTurns
        case .refusal: return .refusal
        case .unknownSession, .poisonedSession: return .unknownSession
        case .imageProcessing: return .imageProcessing
        default: return .other
        }
    }

    public var family: RunErrorFamily {
        switch self {
        case .loginRequired: return .authentication
        case .accountAction: return .account
        case .quota, .quotaAction, .modelQuota: return .providerQuota
        case .busy, .connection: return .transientUpstream
        case .refusal: return .modelRefusal
        case .unknownSession, .poisonedSession, .imageProcessing: return .session
        case .modelNotFound, .configuration, .couldNotStart, .networkAction: return .configuration
        case .maxTurns, .maxBudget, .timeout, .inactivity, .overBudget: return .limit
        case .denied, .invalidRequest: return .request
        case .modelOutput, .emptyResult, .noResult: return .output
        case .killed: return .process
        case .unclassified: return .unclassified
        }
    }

    /// Only a person clears it: never waited for, never tried again by itself.
    public var needsPerson: Bool {
        switch self {
        case .loginRequired, .accountAction, .quotaAction, .modelQuota, .networkAction, .modelNotFound, .configuration, .couldNotStart:
            return true
        default: return false
        }
    }

    /// The next run must not go on from this run's session (E26).
    public var dropsSession: Bool {
        switch self {
        case .maxTurns, .poisonedSession, .unknownSession, .imageProcessing: return true
        default: return false
        }
    }

    /// A fresh session, once, in the same run, is the remedy (E24).
    public var healsWithFreshSession: Bool {
        self == .unknownSession || self == .poisonedSession || self == .imageProcessing
    }
}

/// The family of a class, kept apart from it: what retries read. The first three
/// names are Paperclip's `errorFamily` values.
public enum RunErrorFamily: String, Codable, Sendable, CaseIterable {
    case transientUpstream = "transient_upstream"
    case providerQuota = "provider_quota"
    case modelRefusal = "model_refusal"
    case authentication
    case account
    case session
    case configuration
    case limit
    case request
    case output
    case process
    case unclassified

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = RunErrorFamily(rawValue: raw) ?? .unclassified
    }
}
