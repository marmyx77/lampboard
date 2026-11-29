// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/codex-local/src/server/codex-args.ts
// (`buildCodexExecArgs`), packages/adapters/codex-local/src/index.ts
// (`resolveCodexLocalCliPolicy`) and packages/adapter-utils/src/
// codex-shell-environment.ts at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: the sandbox is on unless the person asked otherwise (theirs is off by
// default), only a UUID is resumed, outside a repository the check is skipped.
// See Ported/PAPERCLIP.md.
import Foundation

/// The command line of a `codex exec` run. Pure.
public struct CodexInvocation: Equatable, Sendable {
    public var arguments: [String]
    public var model: String
    public var fastApplied: Bool
    /// What was asked and is not done, in words.
    public var notes: [String]

    static let settings = [
        AgentSetting("search", .bool, "Web search"),
        AgentSetting("fastMode", .bool, "Fast mode"),
        AgentSetting("network", .bool, "Network in the sandbox"),
        AgentSetting("readOnly", .bool, "Nothing written, in the sandbox"),
        AgentSetting("bypassSandbox", .bool, "No sandbox and no approvals"),
    ]

    static func problem(_ spec: TaskSpec) -> String? {
        if spec.flag("bypassSandbox") == true, spec.flag("readOnly") == true { return "settings: no sandbox, and nothing written in it" }
        if let session = spec.session, !SessionId.isUUID(session) { return "a Codex session is a UUID" }
        if let effort = spec.effort, !CodexModels.efforts(spec.model).contains(effort) {
            return "\(spec.model ?? "Codex")'s effort is one of \(CodexModels.efforts(spec.model).joined(separator: ", "))"
        }
        return nil
    }

    // MARK: the sandbox

    /// What the extra words say of the sandbox, and whether it is left out.
    struct Policy: Equatable {
        var explicitSandbox: Bool
        var bypass: Bool
    }

    static let sandboxWord = RunFailure.rx(#"^(--sandbox(?:=|$)|-s|--profile(?:=|$)|-p|--full-auto$|--yolo$|--dangerously-bypass-approvals-and-sandbox$)"#)
    static let sandboxValue = RunFailure.rx(#"^(?:(?:--config=|-c=?)\s*)?(?:sandbox_mode|profile)\s*="#)

    // theirs: packages/adapters/codex-local/src/index.ts#resolveCodexLocalCliPolicy at dadbc495
    static func policy(extra: [String], bypass: Bool?) -> Policy {
        Policy(explicitSandbox: extra.contains { matches(sandboxWord, $0) || matches(sandboxValue, $0) }, bypass: bypass ?? false)
    }

    private static func matches(_ re: NSRegularExpression?, _ text: String) -> Bool { RunFailure.matches(re, text) }

    /// Whether a spec asks for no sandbox. A spec has no words of its own to ask it by: its
    /// settings are a closed list, each with a value that is no text (D263).
    public static func leavesSandbox(_ spec: TaskSpec) -> Bool { spec.adapter == .codex && spec.flag("bypassSandbox") == true }

    // MARK: the words

    static let skipCheck = "--skip-git-repo-check"

    // theirs: packages/adapters/codex-local/src/server/codex-args.ts#buildCodexExecArgs at dadbc495
    /// - Parameters:
    ///   - insideRepository: outside one Codex refuses to start unless it is told.
    public static func make(model: String? = nil, effort: String? = nil, search: Bool = false, fast: Bool = false, network: Bool = true,
                            bypass: Bool? = nil, extra: [String] = [], resume: String? = nil, insideRepository: Bool = true) -> CodexInvocation {
        let model = CodexModels.normalized(model)
        let fastApplied = fast && CodexModels.takesFast(model)
        let policy = policy(extra: extra, bypass: bypass)
        var out: [String] = search ? ["--search"] : []
        out += ["exec", "--json"]
        if !policy.bypass, !policy.explicitSandbox {
            out += ["-c", #"sandbox_mode="workspace-write""#, "-c", "sandbox_workspace_write.network_access=\(network)"]
        }
        // Codex refuses the word twice.
        if !insideRepository, !extra.contains(skipCheck) { out.append(skipCheck) }
        if policy.bypass { out.append("--dangerously-bypass-approvals-and-sandbox") }
        if !model.isEmpty { out += ["--model", model] }
        let effort = (effort ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !effort.isEmpty { out += ["-c", "model_reasoning_effort=\(quoted(effort))"] }
        if fastApplied { out += ["-c", #"service_tier="fast""#, "-c", "features.fast_mode=true"] }
        out += extra
        if !policy.bypass, !network { out += ["-c", "sandbox_workspace_write.network_access=false"] }
        out += resume.map { ["resume", $0, "-"] } ?? ["-"]
        let ignored = fast && !fastApplied
            ? "Fast mode is only supported on \(CodexModels.fast.joined(separator: ", ")) or manually configured model IDs: it is ignored for \(model.isEmpty ? "(default)" : model)."
            : nil
        return CodexInvocation(arguments: out, model: model, fastApplied: fastApplied, notes: ignored.map { [$0] } ?? [])
    }

    /// A spec's, with the variables its shell may see.
    /// - Parameter more: words of `lampd`'s own, never a spec's.
    public static func of(_ spec: TaskSpec, environment: [String: String], insideRepository: Bool, more: [String] = []) -> CodexInvocation {
        var out = make(model: spec.model, effort: spec.effort, search: spec.flag("search") ?? false, fast: spec.flag("fastMode") ?? false,
                       network: spec.flag("network") ?? true, bypass: spec.flag("bypassSandbox"),
                       extra: (spec.flag("readOnly") == true ? ["--sandbox", "read-only"] : []) + more,
                       resume: AgentRegistry.codex.resumable(spec.session), insideRepository: insideRepository)
        out.arguments = shell(environment) + out.arguments
        return out
    }

    /// The text as a TOML string.
    static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    // MARK: what its shell is given

    /// What a shell may need whether or not the run's environment has it.
    static let shellNames = ["PATH", "HOME", "LANG", "LANGUAGE", "LC_ALL", "LC_CTYPE", "TZ", "TMPDIR", "TEMP", "TMP", "CODEX_HOME",
                             "LAMPBOARD_RUN_ID", "LAMPBOARD_RUN_MARK", "LAMPBOARD_RUN_PROJECT", "LAMPBOARD_RUN_ROLE", RunToken.variable, "LAMPBOARD_SKILL",
                             "SSL_CERT_FILE", "SSL_CERT_DIR", "GIT_SSL_CAINFO", "NODE_EXTRA_CA_CERTS", "DENO_CERT", "REQUESTS_CA_BUNDLE", "CURL_CA_BUNDLE"]
    private static let secretName = RunFailure.rx("key|secret|token")

    // theirs: packages/adapter-utils/src/codex-shell-environment.ts#codexShellEnvironmentKeys at dadbc495
    /// Names only: a value never reaches a command line.
    static func shellKeys(_ environment: [String: String]) -> [String] {
        let own = environment.keys.filter { name in
            name.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil && !matches(secretName, name)
        }
        return Set(shellNames + own).sorted()
    }

    static func shell(_ environment: [String: String]) -> [String] {
        ["-c", "features.shell_snapshot=false", "-c", #"shell_environment_policy.inherit="all""#, "-c", "shell_environment_policy.ignore_default_excludes=true",
         "-c", "shell_environment_policy.include_only=[\(shellKeys(environment).map(quoted).joined(separator: ","))]"]
    }
}
