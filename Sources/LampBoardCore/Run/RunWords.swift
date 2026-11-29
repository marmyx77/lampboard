import Foundation

/// What a class is called where a person reads it: one sentence each, and what
/// to do when only they can do it.
public enum RunWords {

    public static func sentence(_ cls: RunErrorClass, exitCode: Int32, signal: Int32?) -> String {
        switch cls {
        case .loginRequired: return "the account is not logged in"
        case .accountAction: return "the account needs a person: signing in again does not clear it"
        case .quota: return "the account's quota is spent"
        case .quotaAction: return "the account's quota is spent, and only credits or billing bring it back"
        case .modelQuota: return "the model's own limit is spent"
        case .busy: return "the provider is busy or limiting"
        case .connection: return "no answer from the provider"
        case .networkAction: return "the network between here and the provider refuses"
        case .modelNotFound: return "the model was not found"
        case .maxTurns: return "the run reached its turn limit"
        case .maxBudget: return "the run spent the dollars it was given"
        case .refusal: return "the model refused"
        case .denied: return "a policy refused the request"
        case .unknownSession: return "the session to resume does not exist"
        case .poisonedSession: return "the conversation is one the provider refuses"
        case .imageProcessing: return "an image could not be processed"
        case .invalidRequest: return "the request is one the provider does not take"
        case .modelOutput: return "the model's answer was cut, empty or not in the shape asked"
        case .configuration: return "what it was started with is wrong"
        case .couldNotStart: return "the run could not start"
        case .timeout: return "no answer within its time"
        case .inactivity: return "no output and no work for too long"
        case .overBudget: return "the token budget is spent"
        case .emptyResult: return "empty result"
        case .noResult: return "no result record in the output"
        case .harnessCrash: return "the agent's process died in the middle of a turn"
        case .killed:
            if let signal { return "the run was killed (\(RunFailureCause.signalName(signal)))" }
            return "the run was killed (exit \(exitCode))"
        case .unclassified:
            if let signal { return "Claude run failed (\(RunFailureCause.signalName(signal)))" }
            return exitCode == 0 ? "Claude run failed" : "Claude run failed (exit \(exitCode))"
        }
    }
}
