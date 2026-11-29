// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/probe-env.ts at dadbc495,
// `buildLocalAdapterTestProbeEnv`. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: no Windows interpreter; a folder of the PATH that is not absolute is
// skipped; what the program needs to start at all (its home, its locale) is taken
// from the trusted side by name. See Ported/PAPERCLIP.md.
import Foundation

/// Which program an environment test runs, and with which variables (T-L14).
/// Two inputs, never mixed: the **trusted** environment is this process's own;
/// the **role's** is what a role's configuration says, which an agent may have
/// written. Everything is denied that is not named here.
public enum ProbeEnvironment {

    /// What a test may take from the role's side: an agent's account and its sign-in.
    static let allowed = ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN", "ANTHROPIC_BASE_URL",
                          "ANTHROPIC_MODEL", "ANTHROPIC_SMALL_FAST_MODEL", "CLAUDE_CONFIG_DIR", "CLAUDE_CODE_USE_BEDROCK",
                          "ANTHROPIC_BEDROCK_BASE_URL", "AWS_BEARER_TOKEN_BEDROCK", "AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY",
                          "AWS_SESSION_TOKEN", "AWS_PROFILE", "AWS_REGION", "AWS_DEFAULT_REGION",
                          "CODEX_HOME", "OPENAI_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY"]
    /// Read from the trusted side alone, in either case.
    static let proxies = ["HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY"]
    /// What a program needs of the trusted side to start: where its home is, how
    /// it writes, where its temporary files go. The keychain and the sign-in of a
    /// subscription hang from these, so a test without them tests another account.
    static let base = ["HOME", "USER", "LOGNAME", "SHELL", "LANG", "LC_ALL", "LC_CTYPE", "TMPDIR", "PATH",
                       "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_RUNTIME_DIR", "DBUS_SESSION_BUS_ADDRESS"]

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

    /// The child's whole environment: the trusted base and proxies, then what the
    /// role may say.
    public static func child(role: [String: String], trusted: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        for key in base where !blank(trusted[key]) { out[key] = trusted[key] }
        for key in proxies.flatMap({ [$0, $0.lowercased()] }) where !blank(trusted[key]) { out[key] = trusted[key] }
        for key in allowed {
            // A key of the role's in another case is the same key.
            let value = role[key] ?? role.sorted { $0.key < $1.key }.first { $0.key.uppercased() == key }?.value
            if !blank(value) { out[key] = value }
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
