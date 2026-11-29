// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/modules/agent-lifecycle/application/failure.ts and
// server/src/services/agent-harness-verification.ts at dadbc495
// (`lifecycleFailureMessage`, `lifecycleVerificationNeedsRetry`; the verdict on an
// environment test). MIT, Copyright (c) 2025 Paperclip AI. Changed: an enumeration
// in place of codes in strings; no managed connections, plugins or remote runner.
// See Ported/PAPERCLIP.md.
import Foundation

/// Why a phase of a role failed, and the fixed words for it: nothing a provider
/// wrote leaves here (T-L05).
public enum RoleFailure: String, Error, Codable, Sendable, CaseIterable {
    case testFailed = "harness_test_failed"
    case signIn = "harness_auth_failed"
    case modelUnavailable = "harness_model_unavailable"
    case commandUnavailable = "harness_command_unavailable"
    case folderInvalid = "harness_cwd_invalid"
    case timedOut = "harness_probe_timed_out"
    case unexpectedOutput = "harness_probe_unexpected_output"
    case environmentUnavailable = "test_environment_unavailable"

    /// Only a person mends it: nothing is gained by trying again alone.
    public var isConfiguration: Bool {
        [.signIn, .modelUnavailable, .commandUnavailable, .folderInvalid, .unexpectedOutput].contains(self)
    }

    var words: String {
        switch self {
        case .testFailed: return "The execution test did not pass. Run `lampd role test` to see the failed checks."
        case .signIn: return "Authentication failed. Sign in to the role's agent on its machine, then retry."
        case .modelUnavailable: return "The selected model is unavailable. Choose a model the account can use, then retry."
        case .commandUnavailable: return "The agent's program was not found. Install it on the role's machine, then retry."
        case .folderInvalid: return "The working directory is unavailable. Check the project's folder, then retry."
        case .timedOut: return "The execution test timed out. If this continues, run `lampd role test`."
        case .unexpectedOutput: return "The execution test did not return the expected response. Run `lampd role test` to see the failed checks."
        case .environmentUnavailable: return "The test could not be run on this machine."
        }
    }

    /// Where in a phase it happened.
    public enum Stage: String, Sendable, CaseIterable {
        case claim, renew, chooseSteps, saveSteps, host, step, completeHost, completeStep, transition, deferral, ready
    }

    public struct Context: Sendable {
        public var stage: Stage
        public var phase: RoleLifecycle.State?
        public var failures: Int?
        public init(stage: Stage, phase: RoleLifecycle.State?, failures: Int? = nil) {
            self.stage = stage
            self.phase = phase
            self.failures = failures
        }
    }

    /// How many plain failures of the test are tried again before it waits for a person.
    public static let automaticTests = 3

    // theirs: server/src/modules/agent-lifecycle/application/failure.ts#lifecycleVerificationNeedsRetry at dadbc495
    /// The role is parked until a person mends it or tries again.
    public static func parks(_ context: Context, _ error: Error) -> Bool {
        guard context.stage == .host, context.phase == .verifying, let failure = error as? RoleFailure else { return false }
        return failure.isConfiguration || (failure == .testFailed && (context.failures ?? 0) >= automaticTests)
    }

    // theirs: server/src/modules/agent-lifecycle/application/failure.ts#lifecycleFailureMessage at dadbc495
    public static func message(_ context: Context, _ error: Error) -> String {
        let phase: String
        switch context.phase {
        case .preparing: phase = "Preparing the role"
        case .verifying: phase = "The role's test"
        case .pausing, .terminating: phase = "Stopping the role's runs"
        case .resuming: phase = "Starting the role again"
        case .cleaningUp: phase = "Cleaning up after the role"
        default: phase = "The role's setup"
        }
        let step: String
        switch context.stage {
        case .step: step = phase + ": a required step"
        case .chooseSteps: step = phase + ": finding its steps"
        case .saveSteps, .completeHost, .completeStep, .transition: step = phase + ": saving progress"
        default: step = phase
        }
        let reason = (error as? RoleFailure)?.words ?? "It could not be completed."
        return "\(step) failed. \(reason)" + (parks(context, error) ? " Nothing is tried again until you retry or its settings change." : "")
    }
}

extension EnvironmentTest {

    /// Why the role may not be ready after this test, or nil when it may: the
    /// agent said hello and nothing says it cannot sign in. A warning without a
    /// passed hello is not a pass.
    public var verdict: RoleFailure? {
        func has(_ suffixes: String...) -> Bool { checks.contains { check in suffixes.contains { check.code.hasSuffix($0) } } }
        let verified = checks.contains { $0.level == .info && ($0.code.hasSuffix("hello_probe_passed") || $0.code.hasSuffix("hello_probe_succeeded")) }
        let signedOut = has("_hello_probe_auth_required", "adapter_auth_missing")
        let incomplete = !verified && (status == .warn || checks.contains { $0.code.contains("hello_probe") })
        guard status == .fail || signedOut || incomplete else { return nil }
        if checks.contains(where: { $0.level == .error && $0.retryable == true }) { return .environmentUnavailable }
        if signedOut { return .signIn }
        if has("_hello_probe_model_unavailable", "_model_invalid", "_model_rejected", "_cli_version_incompatible") { return .modelUnavailable }
        if has("_command_unresolvable") { return .commandUnavailable }
        if has("_cwd_invalid") { return .folderInvalid }
        if has("_hello_probe_timed_out") { return .timedOut }
        if has("_hello_probe_unexpected_output") { return .unexpectedOutput }
        return .testFailed
    }
}
