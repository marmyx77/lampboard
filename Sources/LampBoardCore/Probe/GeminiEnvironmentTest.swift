// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/gemini-local/src/server/test.ts at dadbc495 (`testEnvironment`:
// the credentials looked for, the hello's words, quota before a timeout, sign-in,
// failure). MIT, Copyright (c) 2025 Paperclip AI. Changed: pure parts; nothing the
// agent printed reaches a check; the hello asks with Gemini's own approvals, so it
// changes nothing. See Ported/PAPERCLIP.md.
// T-L10.
import Foundation

/// Gemini CLI's environment test, its pure part (T-L10).
public enum GeminiEnvironmentTest {

    /// The names of the variables it signs in with; their values are never read here but for being empty.
    public static func authCheck(role: [String: String], host: [String: String]) -> EnvironmentCheck {
        func set(_ env: [String: String], _ key: String) -> Bool { !ProbeEnvironment.blank(env[key]) }
        // A key the role sets, even empty, is the role's: the machine's does not stand in for it.
        func machine(_ key: String) -> Bool { role[key] == nil && set(host, key) }
        let own = set(role, "GEMINI_API_KEY") || set(role, "GOOGLE_API_KEY")
        let gca = role["GOOGLE_GENAI_USE_GCA"] == "true" || (role["GOOGLE_GENAI_USE_GCA"] == nil && host["GOOGLE_GENAI_USE_GCA"] == "true")
        guard own || gca || machine("GEMINI_API_KEY") || machine("GOOGLE_API_KEY") else {
            return EnvironmentCheck("gemini_api_key_missing", .info, "No explicit API key detected. Gemini CLI may still authenticate via `gemini auth login` (OAuth).",
                                    hint: "If the hello probe fails with an auth error, set GEMINI_API_KEY or GOOGLE_API_KEY for the role, or run `gemini auth login`.")
        }
        let source = gca ? "Google account login (GCA)" : own ? "the role's settings" : "this machine's environment"
        return EnvironmentCheck("gemini_api_key_present", .info, "Gemini API credentials are set for CLI authentication.", detail: "Detected in \(source).")
    }

    /// The hello's words: the run's own, with nothing done without asking.
    public static func arguments(model: String) -> [String] {
        var spec = TaskSpec(id: "hello", adapter: .gemini, folder: "/", instructions: Probe.prompt, model: model.trimmingCharacters(in: .whitespaces).nilIfEmpty)
        spec.settings = ["approvalMode": .string("default")]
        return GeminiInvocation.arguments(spec, prompt: Probe.prompt, resume: nil)
    }

    // theirs: packages/adapters/gemini-local/src/server/test.ts#testEnvironment at dadbc495
    public static func outcome(_ output: ProbeOutput) -> (check: EnvironmentCheck, log: ProbeDiagnostic?) {
        let stream = GeminiStreamReader.read(output.stdout)
        if GeminiFailure.quotaSpent(stream.result, stdout: output.stdout, stderr: output.stderr) {
            return (EnvironmentCheck("gemini_hello_probe_quota_exhausted", .warn,
                                     output.timedOut ? "Gemini CLI is retrying after quota exhaustion."
                                         : "Gemini CLI authentication is configured, but the current account or API key is over quota.",
                                     hint: "The configured Gemini account or API key is over quota. Check ai.google.dev usage/billing, then retry the probe."),
                    ProbeDiagnostic("Gemini CLI hello probe hit its quota", output.timedOut ? .timeout : .nonzeroExit, exitCode: Double(output.exitCode)))
        }
        if output.timedOut {
            return (EnvironmentCheck("gemini_hello_probe_timed_out", .warn, "Gemini hello probe timed out.",
                                     hint: "Retry the probe. If this persists, verify Gemini can run `Respond with hello.` from this directory manually."),
                    ProbeDiagnostic("Gemini CLI hello probe did not finish", .timeout))
        }
        if output.exitCode == 0 {
            guard Probe.saysHello(stream.summary) else {
                return (EnvironmentCheck("gemini_hello_probe_unexpected_output", .warn, "Gemini probe ran but did not return `hello` as expected.",
                                         hint: "Try `gemini --output-format json \"Respond with hello.\"` manually to inspect full output."),
                        ProbeDiagnostic("Gemini CLI hello probe returned unexpected output", stream.summary.isEmpty ? .emptyOutput : .unexpectedOutput))
            }
            return (EnvironmentCheck("gemini_hello_probe_passed", .info, "Gemini hello probe succeeded."), nil)
        }
        if GeminiFailure.signInWanted(stream.result, stdout: output.stdout, stderr: output.stderr, exitCode: output.exitCode) {
            return (EnvironmentCheck("gemini_hello_probe_auth_required", .warn, "Gemini CLI is installed, but authentication is not ready.",
                                     hint: "Run `gemini auth` or configure GEMINI_API_KEY / GOOGLE_API_KEY for the role or on this machine, then retry the probe."),
                    ProbeDiagnostic("Gemini CLI hello probe failed", .authRequired, exitCode: Double(output.exitCode)))
        }
        return (EnvironmentCheck("gemini_hello_probe_failed", .error, "Gemini hello probe failed.",
                                 hint: "Run `gemini --output-format json \"Respond with hello.\"` manually in this working directory to debug."),
                ProbeDiagnostic("Gemini CLI hello probe failed", .nonzeroExit, exitCode: Double(output.exitCode)))
    }
}
