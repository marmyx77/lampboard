// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/codex-local/src/server/test.ts (`testEnvironment`),
// cli-version.ts, parse.ts (`createCodexJsonlParser`, the answer and the error)
// and src/index.ts (the models' floors and retirements) at dadbc495. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: pure parts; the sign-in file is looked
// for, never opened; no key is written to a file for the test; nothing the agent
// printed reaches a check; the hello runs read-only. See Ported/PAPERCLIP.md.
import Foundation

/// Codex's environment test, its pure part (T-L08).
public enum CodexEnvironmentTest {

    static let floors = ["gpt-6.2-sol": "0.169.1", "gpt-6.2-astra": "0.169.1", "gpt-6.1-sol": "0.159.0",
                         "gpt-6-sol": "0.157.0", "gpt-6-luna": "0.157.0"]
    static let retired = ["gpt-5.5": ("2026-10-14", "gpt-6.1-sol (gpt-6-luna on Free and Go plans)"),
                          "gpt-5.4": ("2026-08-31", "gpt-6-sol"), "gpt-5.4-mini": ("2026-08-31", "gpt-6-luna")]

    public static func minimumVersion(model: String) -> String? { floors[model.trimmingCharacters(in: .whitespacesAndNewlines)] }

    static func retirementHint(_ model: String) -> String? {
        retired[model].map { "OpenAI retired \(model) from Codex with ChatGPT sign-in on \($0.0). Choose \($0.1), or use an OpenAI API key; API-key sessions are not affected." }
    }

    static let upgrade = "Upgrade Codex (for example `npm install -g @openai/codex@latest`) where this agent runs, then retry the test."

    /// `codex-cli 0.160.0`, and only that: not the first number of a warning.
    public static func version(in output: String) -> String? {
        let found = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("codex-cli ") }.map { String($0.dropFirst("codex-cli ".count)) }
        guard found.count == 1, Probe.version(found[0], atLeast: "0.0.0") else { return nil }
        return found[0]
    }

    // theirs: packages/adapters/codex-local/src/server/cli-version.ts#checkCodexCliVersionForModel at dadbc495
    public static func versionCheck(model: String, minimum: String, found: String?) -> EnvironmentCheck {
        if let found, Probe.version(found, atLeast: minimum) {
            return EnvironmentCheck("codex_cli_version_compatible", .info, "Codex CLI \(found) satisfies the \(minimum) minimum for \(model).")
        }
        return EnvironmentCheck("codex_cli_version_incompatible", .error, "\(model) requires Codex CLI \(minimum) or newer with ChatGPT sign-in.",
                                detail: found.map { "Detected Codex CLI \($0)." } ?? "Could not determine the installed Codex CLI version from `codex --version`.",
                                hint: upgrade)
    }

    /// - Parameter signInFile: `auth.json` is there and not empty (its size, never its content).
    public static func authCheck(role: [String: String], host: [String: String], signInFile: Bool) -> EnvironmentCheck {
        let own = !ProbeEnvironment.blank(role["OPENAI_API_KEY"])
        // A key the role sets, even empty, is the role's: the machine's does not stand in for it.
        let machine = role["OPENAI_API_KEY"] == nil && !ProbeEnvironment.blank(host["OPENAI_API_KEY"])
        if own || machine {
            return EnvironmentCheck("codex_openai_api_key_present", .info, "OPENAI_API_KEY is set for Codex authentication.",
                                    detail: "Detected in \(own ? "the role's settings" : "this machine's environment").")
        }
        if signInFile {
            return EnvironmentCheck("codex_native_auth_present", .info, "Codex is authenticated via its own auth configuration.")
        }
        return EnvironmentCheck("codex_openai_api_key_missing", .warn,
                                "OPENAI_API_KEY is not set. Codex runs may fail until authentication is configured.",
                                hint: "Run `codex login` on this machine.")
    }

    /// One small answer: no plugins, no project documents, no session kept, nothing written.
    public static func arguments(model: String, effort: String) -> [String] {
        var out = ["exec", "--json", "-c", #"sandbox_mode="read-only""#]
        if !model.isEmpty { out += ["--model", model] }
        // A word, never a piece of configuration.
        if !effort.isEmpty, effort.allSatisfy(\.isLetter) { out += ["-c", "model_reasoning_effort=\"\(effort)\""] }
        return out + ["-c", "features.plugins=false", "-c", "features.remote_plugin=false", "-c", "project_doc_max_bytes=0", "--ephemeral", "-"]
    }

    // theirs: packages/adapters/codex-local/src/server/parse.ts#parseCodexJsonl at dadbc495
    /// The last message and the last error of `codex exec --json`.
    static func read(_ stdout: String) -> (summary: String, error: String?) {
        var summary = "", error: String?
        for event in ClaudeStreamReader.records(stdout) {
            switch event["type"] as? String {
            case "error": if let m = event["message"] as? String, !m.isEmpty { error = m }
            case "turn.failed": if let m = (event["error"] as? [String: Any])?["message"] as? String, !m.isEmpty { error = m }
            case "item.completed":
                guard let item = event["item"] as? [String: Any], item["type"] as? String == "agent_message",
                      let text = item["text"] as? String, !text.isEmpty else { continue }
                summary = text
            default: break
            }
        }
        return (summary.trimmingCharacters(in: .whitespacesAndNewlines), error)
    }

    static let signIn = RunFailure.rx(#"(?:not\s+logged\s+in|login\s+required|authentication\s+required|unauthorized|invalid(?:\s+or\s+missing)?\s+api(?:[_\s-]?key)?|openai[_\s-]?api[_\s-]?key|api[_\s-]?key.*required|please\s+run\s+`?codex\s+login`?)"#)
    /// The provider's fixed sentence, and a model's id: no other text of the output passes.
    static let rejection = try? NSRegularExpression(pattern: #"The '([A-Za-z0-9._-]{1,64})' model is not supported when using Codex with a ChatGPT account\."#)

    // theirs: packages/adapters/codex-local/src/server/cli-version.ts#codexHelloProbeModelRejectionCheck at dadbc495
    static func rejectedModel(_ text: String) -> String? {
        guard let match = rejection?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    // theirs: packages/adapters/codex-local/src/server/test.ts#testEnvironment at dadbc495
    public static func outcome(_ output: ProbeOutput, version: String?) -> (check: EnvironmentCheck, log: ProbeDiagnostic?) {
        func nonzero(_ label: ProbeDiagnostic.Label = .nonzeroExit) -> ProbeDiagnostic {
            ProbeDiagnostic("Codex CLI hello probe failed", label, exitCode: Double(output.exitCode))
        }
        if output.timedOut {
            return (EnvironmentCheck("codex_hello_probe_timed_out", .warn, "Codex hello probe timed out.",
                                     hint: "Retry the probe. If this persists, verify Codex can run `Respond with hello` from this directory manually."),
                    ProbeDiagnostic("Codex CLI hello probe did not finish", .timeout))
        }
        let read = read(output.stdout)
        // The plugin catalog's sign-in is not the model's: its warnings explain nothing here.
        let stderr = output.stderr.split(whereSeparator: \.isNewline)
            .filter { $0.range(of: #"\bcodex_core_plugins(?:::|:)"#, options: .regularExpression) == nil }.joined(separator: "\n")
        if output.exitCode == 0 {
            guard Probe.saysHello(read.summary) else {
                return (EnvironmentCheck("codex_hello_probe_unexpected_output", .warn, "Codex probe ran but did not return `hello` as expected.",
                                         hint: "Try the probe manually (`codex exec --json -` then prompt: Respond with hello) to inspect full output."),
                        ProbeDiagnostic("Codex CLI hello probe returned unexpected output", read.summary.isEmpty ? .emptyOutput : .unexpectedOutput))
            }
            return (EnvironmentCheck("codex_hello_probe_passed", .info, "Codex hello probe succeeded."), nil)
        }
        let evidence = read.error.flatMap { ProbeEnvironment.blank($0) ? nil : $0 } ?? stderr
        if RunFailure.matches(signIn, evidence) {
            return (EnvironmentCheck("codex_hello_probe_auth_required", .warn, "Codex CLI is installed, but authentication is not ready.",
                                     hint: "Run `codex login` on this machine, then retry. Codex reads its own sign-in, not OPENAI_API_KEY."),
                    nonzero(.authRequired))
        }
        if let model = rejectedModel((read.error ?? "") + "\n" + stderr + "\n" + output.stdout) {
            let minimum = minimumVersion(model: model)
            let hint = retirementHint(model)
                ?? minimum.map { "\(model) needs Codex CLI \($0) or newer with ChatGPT sign-in. \(upgrade) If the CLI is already new enough, the plan does not include this model or the rollout has not reached the account; choose another model or use an OpenAI API key." }
                ?? "The ChatGPT plan does not include \(model), the rollout has not reached the account, or the installed Codex CLI is older than the model requires. \(upgrade) Otherwise choose another model or use an OpenAI API key."
            return (EnvironmentCheck("codex_hello_probe_model_rejected", .error, "The Codex backend rejected \(model) for this ChatGPT account.",
                                     detail: "The '\(model)' model is not supported when using Codex with a ChatGPT account." + (version.map { " Detected Codex CLI \($0)." } ?? ""),
                                     hint: hint), nonzero())
        }
        return (EnvironmentCheck("codex_hello_probe_failed", .error, "Codex hello probe failed.",
                                 hint: "Exit code \(output.exitCode). Run `codex exec --json -` manually in this working directory and prompt `Respond with hello` to debug."), nonzero())
    }
}
