// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/opencode-local/src/server/test.ts (`testEnvironment`) and
// parse.ts (`createOpenCodeJsonlParser`'s answer and errors,
// `openCodeErrorStatusCodes`) at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: pure parts; nothing the agent printed reaches a check; a role that names
// no model runs its own default. See Ported/PAPERCLIP.md.
import Foundation

/// opencode's environment test, its pure part (T-L11).
public enum OpenCodeEnvironmentTest {

    /// An empty key the role sets is a mistake: it takes the machine's away.
    public static func keyCheck(role: [String: String]) -> EnvironmentCheck? {
        guard let key = role["OPENAI_API_KEY"], ProbeEnvironment.blank(key) else { return nil }
        return EnvironmentCheck("opencode_openai_api_key_missing", .warn, "OPENAI_API_KEY override is empty.",
                                hint: "The OPENAI_API_KEY override is empty. Set a valid key or remove the override.")
    }

    /// `provider/model`, a line each, of `opencode models`.
    public static func models(_ stdout: String) -> [String] {
        var seen = Set<String>()
        return stdout.split(whereSeparator: \.isNewline).compactMap { line in
            let id = line.split(separator: " ").first.map(String.init) ?? ""
            return isModel(id) && seen.insert(id).inserted ? id : nil
        }
    }

    public static func isModel(_ id: String) -> Bool {
        guard let slash = id.firstIndex(of: "/") else { return false }
        return slash != id.startIndex && id.index(after: slash) != id.endIndex && !id.contains(" ")
    }

    static func notFound(_ text: String) -> Bool { text.range(of: "ProviderModelNotFoundError", options: .caseInsensitive) != nil }

    static let unavailable = EnvironmentCheck("opencode_hello_probe_model_unavailable", .warn,
                                              "The configured model was not found by the provider.",
                                              hint: "Run `opencode models` and choose an available provider/model ID.")

    /// What `opencode models` said, against the model the role names (empty: none).
    public static func modelChecks(_ output: ProbeOutput, model: String) -> [EnvironmentCheck] {
        let found = models(output.stdout)
        guard !output.timedOut, output.exitCode == 0 else {
            if notFound(output.stdout + "\n" + output.stderr) { return [unavailable] }
            return [EnvironmentCheck("opencode_models_discovery_failed", model.isEmpty ? .warn : .error, "OpenCode model discovery failed.",
                                     hint: "Run `opencode models` manually to verify provider auth and config.")]
        }
        var out: [EnvironmentCheck] = []
        if !found.isEmpty {
            out.append(EnvironmentCheck("opencode_models_discovered", .info, "Discovered \(found.count) model(s) from OpenCode providers."))
        } else if !model.isEmpty {
            out.append(EnvironmentCheck("opencode_models_empty", .error, "OpenCode returned no models.",
                                        hint: "Run `opencode models` and verify provider authentication."))
        }
        guard !model.isEmpty else { return out }
        out.append(isModel(model) && found.contains(model)
            ? EnvironmentCheck("opencode_model_configured", .info, "Configured model: \(model)")
            : EnvironmentCheck("opencode_model_invalid", .error, "The configured model is not one OpenCode lists.",
                               hint: "Run `opencode models` and choose a currently available provider/model ID."))
        return out
    }

    public static func arguments(model: String) -> [String] { ["run", "--format", "json"] + (model.isEmpty ? [] : ["--model", model]) }

    // theirs: packages/adapters/opencode-local/src/server/parse.ts#parseOpenCodeJsonl at dadbc495
    static func read(_ stdout: String) -> (summary: String, error: String?, statuses: [Int]) {
        var texts: [String] = [], errors: [String] = [], statuses: [Int] = []
        for event in ClaudeStreamReader.records(stdout) {
            switch event["type"] as? String {
            case "text": if let t = (event["part"] as? [String: Any])?["text"] as? String, !t.isEmpty { texts.append(t) }
            case "error":
                let error = event["error"] as? [String: Any] ?? [:]
                let data = error["data"] as? [String: Any] ?? [:]
                if let status = data["statusCode"] as? Int { statuses.append(status) }
                errors.append([error["message"], data["message"], error["name"], error["code"], event["message"], event["error"]]
                    .compactMap { $0 as? String }.first { !$0.isEmpty } ?? "error")
            default: break
            }
        }
        return (texts.joined(separator: "\n\n"), errors.isEmpty ? nil : errors.joined(separator: "\n"), statuses)
    }

    static let signIn = RunFailure.rx(#"(?:auth(?:entication)?\s+required|api\s*key|invalid\s*api\s*key|not\s+logged\s+in|opencode\s+auth\s+login|free\s+usage\s+exceeded)"#)

    // theirs: packages/adapters/opencode-local/src/server/test.ts#testEnvironment at dadbc495
    public static func outcome(_ output: ProbeOutput) -> (check: EnvironmentCheck, log: ProbeDiagnostic?) {
        func nonzero(_ label: ProbeDiagnostic.Label = .nonzeroExit) -> ProbeDiagnostic {
            ProbeDiagnostic("OpenCode hello probe failed", label, exitCode: Double(output.exitCode))
        }
        if output.timedOut {
            return (EnvironmentCheck("opencode_hello_probe_timed_out", .warn, "OpenCode hello probe timed out.",
                                     hint: "Retry the probe. If this persists, run OpenCode manually in this working directory."),
                    ProbeDiagnostic("OpenCode hello probe did not finish", .timeout))
        }
        let read = read(output.stdout)
        if output.exitCode == 0, read.error == nil {
            guard Probe.saysHello(read.summary) else {
                return (EnvironmentCheck("opencode_hello_probe_unexpected_output", .warn, "OpenCode probe ran but did not return `hello` as expected.",
                                         hint: "Run `opencode run --format json` manually and prompt `Respond with hello` to inspect output."),
                        ProbeDiagnostic("OpenCode hello probe returned unexpected output", read.summary.isEmpty ? .emptyOutput : .unexpectedOutput))
            }
            return (EnvironmentCheck("opencode_hello_probe_passed", .info, "OpenCode hello probe succeeded."), nil)
        }
        let evidence = [read.error ?? "", output.stdout, output.stderr].joined(separator: "\n")
        if notFound(evidence) { return (unavailable, nonzero()) }
        if read.statuses.contains(401) || RunFailure.matches(signIn, evidence) {
            return (EnvironmentCheck("opencode_hello_probe_auth_required", .warn, "OpenCode is installed, but provider authentication is not ready.",
                                     hint: "Run `opencode auth login` or set provider credentials, then retry the probe."), nonzero(.authRequired))
        }
        return (EnvironmentCheck("opencode_hello_probe_failed", .error, "OpenCode hello probe failed.",
                                 hint: "Exit code \(output.exitCode). Run `opencode run --format json` manually in this working directory to debug."), nonzero())
    }
}
