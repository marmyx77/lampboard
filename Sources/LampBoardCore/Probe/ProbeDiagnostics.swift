// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/probe-diagnostics.ts at dadbc495
// (`normalizeClaudeLoginUrl`, `buildClaudeLoginRequiredHint`,
// `classifyThrownErrorClass`, `logSandboxProbeDiagnostic`), and
// `extractClaudeLoginUrl` of parse.ts. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: the log's line is returned, not printed; a link whose host is written
// with an escape is refused. See Ported/PAPERCLIP.md.
import Foundation

/// A sign-in link read out of an agent's own output, which is not to be trusted:
/// only `https`, only the provider's sites, nothing after the path (T-L14).
public enum SafeLoginURL {

    static let hosts = ["anthropic.com", "claude.ai"]

    // theirs: packages/adapters/claude-local/src/server/probe-diagnostics.ts#normalizeClaudeLoginUrl at dadbc495
    public static func normalized(_ raw: String?) -> String? {
        // Foundation writes a control character as an escape; a link has none.
        guard let raw, !raw.isEmpty, !raw.unicodeScalars.contains(where: { $0.value <= 32 || $0.value == 127 }),
              var parts = URLComponents(string: raw) else { return nil }
        guard parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443, parts.query == nil, parts.fragment == nil,
              let host = parts.host?.lowercased(), let written = parts.percentEncodedHost, !written.contains("%") else { return nil }
        guard host.allSatisfy(\.isASCII), hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return nil }
        parts.scheme = "https"
        parts.host = host
        parts.port = nil
        if parts.path.isEmpty { parts.path = "/" }
        return parts.string
    }

    // theirs: packages/adapters/claude-local/src/server/probe-diagnostics.ts#buildClaudeLoginRequiredHint at dadbc495
    public static func hint(_ raw: String?) -> String {
        guard let safe = normalized(raw) else { return "Run `claude login` in this environment, then retry the probe." }
        return "Run `claude login` and complete sign-in at \(safe), then retry."
    }

    static let pattern = try? NSRegularExpression(pattern: #"https?://[^\s'"`<>()\[\]{};,!?]+[^\s'"`<>()\[\]{};,!.?:]+"#, options: [.caseInsensitive])

    // theirs: packages/adapters/claude-local/src/server/parse.ts#extractClaudeLoginUrl at dadbc495
    /// The first link of `text` that names the provider, else the first one.
    public static func found(in text: String) -> String? {
        guard let pattern else { return nil }
        let links = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]).trimmingCharacters(in: CharacterSet(charactersIn: "])}.!,?;:'\"")) }
        }
        return links.first { link in ["claude", "anthropic", "auth"].contains { link.contains($0) } } ?? links.first
    }
}

// theirs: packages/adapters/claude-local/src/server/probe-diagnostics.ts#logSandboxProbeDiagnostic at dadbc495
/// What may be said in a log of a test that went wrong: fixed words, one label
/// from a list, an exit code, the name of an error's type. Never the agent's
/// output, never an error's message.
public struct ProbeDiagnostic: Equatable, Sendable {
    public enum Label: String, Sendable, CaseIterable {
        case timeout
        case authRequired = "auth_required"
        case nonzeroExit = "nonzero_exit"
        case spawnError = "spawn_error"
        case emptyOutput = "empty_output"
        case unexpectedOutput = "unexpected_output"
    }

    static let maxErrorName = 64

    public let context: String
    public let label: Label
    public let exitCode: Int?
    public let errorName: String?

    /// - Parameter context: fixed words of this program's.
    public init(_ context: String, _ label: Label, exitCode: Double? = nil, errorName: String? = nil) {
        self.context = context
        self.label = label
        self.exitCode = exitCode.flatMap { $0.isFinite ? Int(exactly: $0.rounded(.towardZero)) : nil }
        let safe = (errorName ?? "").filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "$") }.prefix(Self.maxErrorName)
        self.errorName = safe.isEmpty ? nil : String(safe)
    }

    // theirs: packages/adapters/claude-local/src/server/probe-diagnostics.ts#classifyThrownErrorClass at dadbc495
    /// The type's name of a thrown value; nil for anything that is not an error.
    public static func errorName(_ value: Any?) -> String? {
        guard let error = value as? Error else { return nil }
        return String(describing: type(of: error))
    }

    public var line: String {
        var out = "\(context): \(label.rawValue)"
        if let exitCode { out += ", exit \(exitCode)" }
        if let errorName { out += ", \(errorName)" }
        return out
    }
}
