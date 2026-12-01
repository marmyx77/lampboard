// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/probe-env.ts at dadbc495,
// `buildLocalAdapterTestProbeEnv`. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: no Windows interpreter; a folder of the PATH that is not absolute is
// skipped; the trusted side is the environment a run is given, whole, as theirs is
// put under the child by its launcher. See Ported/PAPERCLIP.md.
import Foundation

/// Which program an environment test runs, and with which variables (T-L14).
/// Two inputs, never mixed: the **trusted** environment is the one a run of the role
/// is given; the **role's** is what its configuration says, which an agent may have
/// written: of that, everything is denied that is not named here.
public enum ProbeEnvironment {

    /// What a test may take from the role's side: an agent's account and its sign-in.
    static let allowed = ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN", "ANTHROPIC_BASE_URL",
                          "ANTHROPIC_MODEL", "ANTHROPIC_SMALL_FAST_MODEL", "CLAUDE_CONFIG_DIR", "CLAUDE_CODE_USE_BEDROCK",
                          "ANTHROPIC_BEDROCK_BASE_URL", "AWS_BEARER_TOKEN_BEDROCK", "AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY",
                          "AWS_SESSION_TOKEN", "AWS_PROFILE", "AWS_REGION", "AWS_DEFAULT_REGION",
                          "CODEX_HOME", "OPENAI_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY"]
        // Nous Research's agent: its own folder, and the keys of the providers it takes (E-H8).
        + [NousNames.home, "OPENROUTER_API_KEY", "ZAI_API_KEY", "KIMI_API_KEY", "MINIMAX_API_KEY"]
    // theirs: packages/adapters/claude-local/src/server/probe-env.ts#resolveTrustedExecutable at dadbc495
    /// The program on the trusted `PATH`, then in the trusted home's `.local/bin`
    /// (where the agents' installers put it). A name with a `/` is never a
    /// program here, and neither is anything in a relative folder: `.` on the
    /// PATH would run what a project's folder holds.
    public static func executable(_ name: String, trusted: [String: String], isExecutable: (String) -> Bool) -> String? {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\") else { return nil }
        let folders = (trusted["PATH"] ?? "").split(separator: ":").map(String.init)
            + [trusted["HOME"].map { $0 + "/.local/bin" }].compactMap { $0 }
        return folders.filter { $0.hasPrefix("/") }.map { ($0 as NSString).appendingPathComponent(name) }.first(where: isExecutable)
    }

    // theirs: packages/adapters/claude-local/src/server/probe-env.ts#buildLocalAdapterTestProbeEnv at dadbc495
    /// The child's whole environment: the one a run of the role is given, and over it
    /// what the role may say. A proxy, a loader or a PATH of the role's own is not.
    public static func child(role: [String: String], trusted: [String: String]) -> [String: String] {
        var out = trusted
        for key in allowed {
            // A key of the role's in another case is the same key.
            let value = role[key] ?? role.sorted { $0.key < $1.key }.first { $0.key.uppercased() == key }?.value
            // Set and empty, the machine's value is taken away: a run would not have it.
            if let value { out[key] = blank(value) ? nil : value }
        }
        return out
    }

    /// The same, as changes over what a process would inherit: every inherited
    /// variable that is not in it is taken away.
    public static func overrides(_ child: [String: String], inherited: [String: String]) -> [String: String?] {
        var out: [String: String?] = [:]
        for key in inherited.keys { out[key] = .some(nil) }
        for (key, value) in child { out[key] = .some(value) }
        return out
    }

    static func blank(_ value: String?) -> Bool { value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true }
}
