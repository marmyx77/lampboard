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

    /// What a person does about a run whose setup is wrong (E-F13).
    public struct Remedy: Equatable, Sendable {
        public var title: String
        public var say: String
        /// A command that does it.
        public var step: String?
    }

    public static func remedy(_ failure: TaskFailure, spec: TaskSpec) -> Remedy {
        switch (failure.code, failure.cause) {
        case (.modelNotFound, _):
            let model = spec.model.map { "«\($0)»" } ?? "its model"
            return Remedy(title: "\(model) is not a model of the account", say: "Choose one the account has.")
        case (_, "provider_tool_definition_invalid"):
            return Remedy(title: "a tool it is given is one the provider does not take", say: "Take that tool, or the server that gives it, away from its account.")
        case (_, "claude_cli_version_incompatible"):
            return Remedy(title: "Claude Code there is too old", say: "Update it on that machine.", step: "claude update")
        case (_, "config_dir_missing"):
            return Remedy(title: "the account's folder is not there", say: "Sign the account in again, or choose another.",
                          step: spec.configDir.map { "CLAUDE_CONFIG_DIR='\($0.replacingOccurrences(of: "'", with: #"'\''"#))' claude /login" })
        case (_, "folder_missing"):
            return Remedy(title: "its folder is not there", say: "Put the project's folder back, or choose another.")
        case (_, "agent_missing"), (_, "ENOENT"), (_, "EACCES"), (_, "ENOEXEC"):
            return Remedy(title: "its program is not there, or is not one that runs", say: "Install it on that machine, or correct its path.")
        case (.networkAction, _):
            return Remedy(title: "the network between here and the provider refuses", say: "Waiting does not change it: look at the proxy or the certificate.")
        default:
            return Remedy(title: "what it is started with is wrong", say: "Correct it, and it can go on.")
        }
    }
}
