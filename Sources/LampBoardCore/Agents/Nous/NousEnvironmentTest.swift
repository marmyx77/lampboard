// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/hermes/src/server/test.ts at dadbc495 (`testEnvironment`:
// `checkCliVersion`, `checkModel`, `checkApiKeys`, `checkProviderConsistency`, the
// hello asked through the role's own environment). MIT, Copyright (c) 2025
// Paperclip AI. Changed: the hello is asked of every role, not only of a managed
// connection, as LampBoard asks every agent; no check of a `python3` the program
// may not use. See Ported/PAPERCLIP.md.
// E-H8.
import Foundation

/// What the environment test of a role run by Hermes Agent checks and reads. Pure.
public enum NousEnvironmentTest {

    static var code: String { NousNames.word }

    // theirs: packages/adapters/hermes/src/server/test.ts#testEnvironment (managedAiRouting) at dadbc495
    /// Its hello: one turn, no tools, the role's model and provider.
    public static func arguments(model: String, provider: String) -> [String] {
        var out = ["chat", "-Q", "-q", "Respond with hello. Do not use tools.", "--max-turns", "1"]
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !model.isEmpty, model != "auto" { out += ["-m", model] }
        if provider != "auto" { out += ["--provider", provider] }
        return out + ["--source", "tool"]
    }

    public static func outcome(_ output: ProbeOutput) -> (check: EnvironmentCheck, log: ProbeDiagnostic?) {
        if output.timedOut {
            return (EnvironmentCheck("\(code)_hello_probe_timed_out", .error, "\(NousNames.label) did not answer in time.", hint: "Run it once in a terminal in this directory.", retryable: true), nil)
        }
        let read = NousOutput.read(stdout: output.stdout, stderr: output.stderr)
        if output.exitCode == 0, Probe.saysHello(read.response ?? output.stdout) {
            return (EnvironmentCheck("\(code)_hello_probe_passed", .info, "\(NousNames.label) responded through its connection."), nil)
        }
        let errors = NousOutput.errors(output.stderr)
        let cls = NousFailure.diagnose(errors: errors, stdout: output.stdout, resumed: nil, exitCode: output.exitCode, signal: nil)
        let hint = cls == .loginRequired ? "Check its key in \(NousNames.folder)/.env or the role's own variables, then test again."
            : "Check its installation, its endpoint, its credential and its model, then test again."
        return (EnvironmentCheck("\(code)_hello_probe_failed", .error, "\(NousNames.label) could not complete a request through this connection.", hint: hint,
                                 retryable: cls == .connection || cls == .busy),
                ProbeDiagnostic("\(NousNames.label) hello failed", .unexpectedOutput, exitCode: Double(output.exitCode)))
    }

    // theirs: packages/adapters/hermes/src/server/test.ts#checkCliVersion at dadbc495
    public static func versionCheck(_ output: ProbeOutput?) -> EnvironmentCheck {
        guard let output, output.exitCode == 0, !output.timedOut else {
            return EnvironmentCheck("\(code)_version_failed", .warn, "Could not determine \(NousNames.label) version (\(NousNames.program) --version failed)",
                                    hint: "Make sure the \(NousNames.program) program is properly installed and functional")
        }
        let version = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return version.isEmpty ? EnvironmentCheck("\(code)_version_unknown", .warn, "Could not determine \(NousNames.label) version")
            : EnvironmentCheck("\(code)_version", .info, "\(NousNames.label) version: \(version.prefix(120))")
    }

    // theirs: packages/adapters/hermes/src/server/test.ts#checkModel at dadbc495
    public static func modelCheck(_ model: String) -> EnvironmentCheck {
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.isEmpty || model == "auto"
            ? EnvironmentCheck("\(code)_configured_default_model", .info, "No model specified — \(NousNames.label) will use its configured default model",
                               hint: "Set a model only if you want to override its own configuration.")
            : EnvironmentCheck("\(code)_model_configured", .info, "Model: \(model)")
    }

    static let keys = [("ANTHROPIC_API_KEY", "Anthropic"), ("OPENROUTER_API_KEY", "OpenRouter"), ("OPENAI_API_KEY", "OpenAI"), ("ZAI_API_KEY", "Z.AI"),
                       ("KIMI_API_KEY", "Kimi"), ("MINIMAX_API_KEY", "MiniMax")]

    /// The names its `.env` gives a value, never the values.
    public static func envNames(_ text: String) -> Set<String> {
        Set(text.components(separatedBy: "\n").compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty, !t.hasPrefix("#"), let eq = t.firstIndex(of: "="), eq > t.startIndex,
                  !t[t.index(after: eq)...].trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return t[..<eq].trimmingCharacters(in: .whitespaces)
        })
    }

    // theirs: packages/adapters/hermes/src/server/test.ts#checkApiKeys at dadbc495
    /// - Parameters:
    ///   - given: the variables the run is given that have a value.
    ///   - file: the names its own `.env` gives a value.
    public static func keyCheck(model: String, given: Set<String>, file: Set<String>, detected: NousProvider.Detected?) -> EnvironmentCheck {
        let found = keys.filter { given.contains($0.0) || file.contains($0.0) }.map(\.1)
        if !found.isEmpty { return EnvironmentCheck("\(code)_api_keys_found", .info, "API keys found: \(found.joined(separator: ", "))") }
        let requested = model.trimmingCharacters(in: .whitespaces)
        if let detected, detected.hasApiKey, requested.isEmpty || requested == "auto" || detected.model.lowercased() == requested.lowercased() {
            let provider = detected.provider.trimmingCharacters(in: .whitespaces)
            let hint = "Skipping the built-in API-key warning because \(NousNames.label) can use model.api_key from its own config."
            if provider.isEmpty {
                return EnvironmentCheck("\(code)_api_key_in_config", .info,
                                        "Its config includes an API key for the requested model via \(NousNames.folder)/config.yaml without an explicit provider", hint: hint)
            }
            if !NousProvider.valid.contains(provider) {
                return EnvironmentCheck("\(code)_custom_provider_config", .info,
                                        "Its config includes runtime settings for unsupported adapter provider \"\(provider)\" via \(NousNames.folder)/config.yaml",
                                        hint: "Skipping the built-in API-key warning because \(NousNames.label) can resolve this provider at runtime.")
            }
            return EnvironmentCheck("\(code)_api_key_in_config", .info, "Its config includes an API key for provider \"\(provider)\" via \(NousNames.folder)/config.yaml", hint: hint)
        }
        return EnvironmentCheck("\(code)_no_api_keys", .warn, "No LLM API keys found in environment",
                                hint: "Set API keys in the role's variables or \(NousNames.folder)/.env. It takes: " + keys.map(\.0).joined(separator: ", "))
    }

    // theirs: packages/adapters/hermes/src/server/test.ts#checkProviderConsistency at dadbc495
    public static func providerCheck(model: String, explicit: String?, detected: NousProvider.Detected?) -> EnvironmentCheck? {
        let model = model.trimmingCharacters(in: .whitespaces)
        guard !model.isEmpty, model != "auto" else { return nil }
        let (provider, from) = NousProvider.resolve(explicit: explicit, detected: detected, model: model)
        if let explicit, let own = detected?.provider, !own.isEmpty, explicit != own {
            return EnvironmentCheck("\(code)_provider_mismatch", .warn,
                                    "Provider mismatch: the role says \"\(explicit)\" but \(NousNames.folder)/config.yaml has \"\(own)\". Using the role's.",
                                    hint: "Model \"\(model)\" may not work correctly with provider \"\(explicit)\".")
        }
        if explicit == nil, from.hasPrefix("hermesConfigUnsupported:") {
            let own = from.split(separator: ":", maxSplits: 1).last.map(String.init) ?? "unknown"
            return EnvironmentCheck("\(code)_provider_unsupported", .info,
                                    "Its config uses unsupported adapter provider \"\(own)\" for model \"\(model)\" — deferring to its own detection")
        }
        if explicit == nil, from == "hermesConfigRuntime" {
            return EnvironmentCheck("\(code)_provider_runtime_config", .info,
                                    "Its config provides runtime settings for model \"\(model)\" without an explicit adapter provider — deferring to its own detection")
        }
        if explicit == nil, from != "auto" {
            return EnvironmentCheck("\(code)_provider_detected", .info, "Provider auto-detected as \"\(provider)\" (from \(from)) for model \"\(model)\"")
        }
        if explicit == nil {
            return EnvironmentCheck("\(code)_provider_unknown", .warn, "Could not determine provider for model \"\(model)\" — will use its own detection",
                                    hint: "Set a provider in the role's settings, or a matching one in \(NousNames.folder)/config.yaml.")
        }
        return nil
    }
}
