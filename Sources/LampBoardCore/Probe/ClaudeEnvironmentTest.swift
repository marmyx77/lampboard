// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/test.ts at dadbc495
// (`testEnvironment`: the auth mode, the model's floor, the hello's outcomes),
// `resolveClaudeModel` of src/index.ts and `minimumClaudeCliVersionForModel` of
// cli-capabilities.ts. MIT, Copyright (c) 2025 Paperclip AI. Changed: pure parts,
// the machine's work apart (RoleProbe); no sandbox, no remote, no ACP. See
// Ported/PAPERCLIP.md.
import Foundation

/// Claude Code's environment test, its pure part (T-L07).
public enum ClaudeEnvironmentTest {

    static func on(_ value: String?) -> Bool { value == "1" || value == "true" }

    public static func bedrock(role: [String: String], host: [String: String]) -> Bool {
        [role, host].contains { on($0["CLAUDE_CODE_USE_BEDROCK"]) || !ProbeEnvironment.blank($0["ANTHROPIC_BEDROCK_BASE_URL"]) }
    }

    /// How Claude Code will sign in, read from the **names** of the variables
    /// set: no credential file is opened, no value is copied.
    public static func authCheck(role: [String: String], host: [String: String]) -> EnvironmentCheck {
        func source(_ fromRole: Bool) -> String { "Detected in \(fromRole ? "the role's settings" : "this machine's environment")." }
        if bedrock(role: role, host: host) {
            return EnvironmentCheck("claude_bedrock_auth", .info, "AWS Bedrock auth detected. Claude will use Bedrock for inference.",
                                    detail: source(bedrock(role: role, host: [:])),
                                    hint: "Ensure AWS credentials (AWS_ACCESS_KEY_ID/AWS_SECRET_ACCESS_KEY or AWS_PROFILE) and AWS_REGION are configured.")
        }
        let own = !ProbeEnvironment.blank(role["ANTHROPIC_API_KEY"])
        if own || !ProbeEnvironment.blank(host["ANTHROPIC_API_KEY"]) {
            return EnvironmentCheck("claude_anthropic_api_key_overrides_subscription", own ? .info : .warn,
                                    own ? "Using the selected Claude API connection."
                                        : "ANTHROPIC_API_KEY is set. Claude will use API-key auth instead of subscription credentials.",
                                    detail: source(own),
                                    hint: own ? nil : "Unset ANTHROPIC_API_KEY if you want subscription-based Claude login behavior.")
        }
        let ownToken = !ProbeEnvironment.blank(role["CLAUDE_CODE_OAUTH_TOKEN"])
        if ownToken || !ProbeEnvironment.blank(host["CLAUDE_CODE_OAUTH_TOKEN"]) {
            return EnvironmentCheck("claude_oauth_token_configured", .info,
                                    "CLAUDE_CODE_OAUTH_TOKEN is set. Claude will authenticate with the configured subscription token; no stored login is needed.",
                                    detail: source(ownToken))
        }
        return EnvironmentCheck("claude_subscription_mode_possible", .info,
                                "ANTHROPIC_API_KEY is not set; subscription-based auth can be used if Claude is logged in.")
    }

    /// The model the role will run: its own, else the environment's; empty is the
    /// account's default, which no test may guess.
    public static func model(_ configured: String, environment: [String: String]) -> String {
        let own = configured.trimmingCharacters(in: .whitespacesAndNewlines)
        return own.isEmpty ? (environment["ANTHROPIC_MODEL"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : own
    }

    public static func isBedrockModel(_ model: String) -> Bool {
        model.range(of: #"^\w+\.anthropic\."#, options: .regularExpression) != nil || model.hasPrefix("arn:aws:bedrock:")
    }

    // theirs: packages/adapters/claude-local/src/server/cli-capabilities.ts#minimumClaudeCliVersionForModel at dadbc495
    /// The oldest Claude Code that knows a model, where that is known.
    public static func minimumVersion(model: String) -> String? {
        var id = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if id.hasSuffix("[1m]") { id = String(id.dropLast(4)) }
        if let range = id.range(of: #"^(?:(?:us|eu|apac|global|jp|au)\.)?anthropic\."#, options: .regularExpression) { id.removeSubrange(range) }
        return ["claude-fable-5-2": "2.1.321", "claude-opus-5-5": "2.1.280", "claude-sonnet-5-5": "2.1.284", "claude-fable-5-1": "2.1.251"][id]
    }

    /// Nil when the version found is enough for the model.
    public static func versionCheck(model: String, minimum: String, found: String?) -> EnvironmentCheck? {
        if let found, Probe.version(found, atLeast: minimum) { return nil }
        return EnvironmentCheck("claude_cli_version_incompatible", .error, "\(model) requires Claude Code \(minimum) or newer on the CLI lane.",
                                detail: found.map { "Detected Claude Code \($0)." } ?? "Could not determine the installed Claude Code version.",
                                hint: "Upgrade Claude Code, then retry the test.")
    }

    // theirs: packages/adapters/claude-local/src/server/test.ts#extraArgs at dadbc495
    /// What a role's own model, effort and turns add to the words of a run.
    public static func extra(model: String, effort: String, bedrock: Bool) -> [String] {
        var out: [String] = []
        // On Bedrock only a Bedrock id names a model.
        if !model.isEmpty, !bedrock || isBedrockModel(model) { out += ["--model", model] }
        let effort = effort.trimmingCharacters(in: .whitespacesAndNewlines)
        if !effort.isEmpty { out += ["--effort", effort] }
        return out
    }

    // theirs: packages/adapters/claude-local/src/server/test.ts#testEnvironment at dadbc495
    /// The hello's one check, and what a log may say of it.
    public static func outcome(_ output: ProbeOutput, now: Date) -> (check: EnvironmentCheck, log: ProbeDiagnostic?) {
        if output.timedOut {
            return (EnvironmentCheck("claude_hello_probe_timed_out", .warn, "Claude hello probe timed out.",
                                     hint: "Retry the probe. If this persists, verify Claude can run `Respond with hello` from this directory manually."),
                    ProbeDiagnostic("Claude CLI hello probe did not finish", .timeout))
        }
        let stream = ClaudeStreamReader.read(output.stdout, folder: "/")
        switch failure(stream, output, now: now) {
        case .signIn:
            return (EnvironmentCheck("claude_hello_probe_auth_required", .warn, "Claude CLI is installed, but login is required.",
                                     hint: SafeLoginURL.hint(SafeLoginURL.found(in: output.stdout + "\n" + output.stderr))),
                    ProbeDiagnostic("Claude CLI hello probe reported login required", .authRequired))
        case .none:
            let text = stream.text
            guard Probe.saysHello(text) else {
                return (EnvironmentCheck("claude_hello_probe_unexpected_output", .warn, "Claude probe ran but did not return `hello` as expected.",
                                         hint: "Try the probe manually (`claude -p --output-format stream-json --verbose`) and prompt `Respond with hello`."),
                        ProbeDiagnostic("Claude CLI hello probe returned unexpected output", text.isEmpty ? .emptyOutput : .unexpectedOutput))
            }
            return (EnvironmentCheck("claude_hello_probe_passed", .info, "Claude hello probe succeeded."), nil)
        case .quota:
            return (EnvironmentCheck("claude_hello_probe_usage_limited", .warn, "Claude hello probe hit the subscription usage limit.",
                                     hint: "Authentication works; the account's usage window is exhausted. Wait for the limit to reset and test again."),
                    nonzero(output))
        case .transient:
            return (EnvironmentCheck("claude_hello_probe_transient_upstream", .warn,
                                     "Claude hello probe hit a transient upstream error (rate limit or overload).",
                                     hint: "This is usually temporary. Wait a moment and test again."), nonzero(output))
        case .other:
            return (EnvironmentCheck("claude_hello_probe_failed", .error, "Claude hello probe failed.",
                                     hint: "Exit code \(output.exitCode). Run `claude -p --output-format stream-json --verbose` manually in this directory and prompt `Respond with hello` to debug."),
                    nonzero(output))
        }
    }

    static func nonzero(_ output: ProbeOutput) -> ProbeDiagnostic {
        ProbeDiagnostic("Claude CLI hello probe failed", .nonzeroExit, exitCode: Double(output.exitCode))
    }

    enum Failure { case none, signIn, quota, transient, other }

    /// The one place that asks the runs' own classifier.
    static func failure(_ stream: ClaudeStreamReader, _ output: ProbeOutput, now: Date) -> Failure {
        let trace = RunTrace(result: stream.result, error: stream.error, limit: stream.limit, plain: stream.plain, stderr: output.stderr,
                             exitCode: Int32(output.exitCode), worked: stream.worked, modelText: stream.modelText)
        switch RunFailure.diagnose(trace, now: now)?.cls {
        case nil: return .none
        case .loginRequired: return .signIn
        case .quota, .quotaAction, .modelQuota: return .quota
        case .busy, .connection: return .transient
        default: return output.exitCode == 0 && !(stream.result?["is_error"] as? Bool == true) ? .none : .other
        }
    }
}
