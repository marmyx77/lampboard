// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495:
// server/src/services/effective-run-config-fingerprints.ts (`canonicalizeValue`,
// `canonicalizeEnvRecord`, `createEffectiveRunConfigSubcategoryFingerprints`) and the
// classification of server/src/services/heartbeat/session-fingerprint-inputs.ts. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: one category, the session's, with a subcategory
// for each thing a person changes; JSON values; no secret store, so a secret is named by the
// version its configuration says. See Ported/PAPERCLIP.md.
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// What a session was begun with (E-S3): a fingerprint for each part of it, so that a
/// change begins a fresh one and says what changed, never with which value.
public enum SessionFingerprint {

    public static let version = 1

    /// What a person changes of a role, each on its own.
    public enum Part: String, CaseIterable, Codable, Sendable {
        case adapter, model, effort, permissions, instructions, environment, skills, connections

        /// Safe to show: it says what, and no value.
        public var words: String {
            switch self {
            case .adapter: return "its agent changed"
            case .model: return "its model changed"
            case .effort: return "its effort changed"
            case .permissions: return "its permissions changed"
            case .instructions: return "its instructions changed"
            case .environment: return "its environment changed"
            case .skills: return "its skills changed"
            case .connections: return "its connections changed"
            }
        }
    }

    public typealias Value = Engine.JSON

    // MARK: canonical

    private static let sensitive = ["apikey", "api_key", "api-key", "accesstoken", "access_token", "access-token", "auth", "authorization", "bearer", "cookie", "credential",
                                    "jwt", "password", "passwd", "privatekey", "private_key", "private-key", "secret", "token"]
    private static let volatile: Set<String> = ["checkoutRunId", "executionRunId", "externalRunId", "heartbeatRunId", "invocationId", "leaseId", "providerLeaseId", "requestId",
                                               "runId", "sessionDisplayId", "sessionId", "spanId", "traceId"]
    private static let hostNoise: Set<String> = ["agentHome", "homeDir", "hostCwd", "localHome", "tempDir", "tmpDir", "userHome",
                                                "cwd", "localPath", "remoteCwd", "workspaceCwd", "workspacePath", "workspaceRemoteDir", "worktreePath"]
    private static let moments = ["created", "updated", "started", "finished", "completed", "cancelled", "resolved", "used", "heartbeat"]

    static func isNoise(_ key: String) -> Bool {
        if volatile.contains(key) || hostNoise.contains(key) { return true }
        let low = key.lowercased()
        guard low.hasSuffix("at"), !low.contains("revision"), !low.contains("version") else { return false }
        return moments.contains { low.hasSuffix($0 + "at") }
    }

    static func isSensitive(_ key: String) -> Bool {
        let low = key.lowercased()
        return sensitive.contains { low.hasSuffix($0) }
    }

    /// Written for each run by lampd or by the agent itself: no configuration.
    static let generated: Set<String> = ["LAMPBOARD_RUN_MARK", "LAMPBOARD_RUN", "LAMPBOARD_HOME", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_ENTRYPOINT", "CLAUDECODE", "INVOCATION_ID", "JOURNAL_STREAM"]

    /// The versions secrets have, by their names in the environment.
    public typealias Secrets = [String: String]

    /// With no noise, no secret and one order: what is compared.
    // theirs: server/src/services/effective-run-config-fingerprints.ts#canonicalizeValue at dadbc495
    public static func canonical(_ value: Value, secrets: Secrets = [:]) -> Value {
        switch value {
        case .object(let fields):
            var out: [String: Value] = [:]
            for (key, one) in fields {
                if key == "env" {
                    let env = environment(one, secrets: secrets)
                    if !env.isEmpty { out[key] = .object(env) }
                    continue
                }
                if isNoise(key) { continue }
                out[key] = isSensitive(key) ? .object(["type": .string("redacted"), "present": .bool(one != .null)]) : canonical(one, secrets: secrets)
            }
            return .object(out)
        case .array(let list): return .array(list.map { canonical($0, secrets: secrets) })
        default: return value
        }
    }

    /// Each variable by the hash of its value, or the version of the secret it is.
    // theirs: server/src/services/effective-run-config-fingerprints.ts#canonicalizeEnvRecord at dadbc495
    static func environment(_ value: Value, secrets: Secrets) -> [String: Value] {
        guard case .object(let fields) = value else { return [:] }
        return Dictionary(uniqueKeysWithValues: fields.filter { !generated.contains($0.key) }.map { key, one in
            if let version = secrets[key] { return (key, .object(["type": .string("secret_ref"), "version": .string(version)])) }
            if case .null = one { return (key, .object(["type": .string("plain_env"), "present": .bool(false)])) }
            return (key, .object(["type": .string("plain_env"), "present": .bool(true), "valueHash": .string(hash(text(one)))]))
        })
    }

    /// JSON with its keys in order.
    public static func text(_ value: Value) -> String {
        switch value {
        case .object(let fields): return "{" + fields.sorted { $0.key < $1.key }.map { quoted($0.key) + ":" + text($0.value) }.joined(separator: ",") + "}"
        case .array(let list): return "[" + list.map(text).joined(separator: ",") + "]"
        case .string(let s): return quoted(s)
        case .number(let n): return n.rounded() == n && abs(n) < 1e15 ? String(Int64(n)) : String(n)
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        }
    }

    private static func quoted(_ text: String) -> String {
        (try? JSONEncoder().encode([text])).map { String(String(decoding: $0, as: UTF8.self).dropFirst().dropLast()) } ?? "\"\""
    }

    static func hash(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }

    /// A part's fingerprint; one said twice the same is the same, in whatever order it was said.
    public static func of(_ part: Part, _ value: Value, secrets: Secrets = [:]) -> String {
        "v\(version):sha256:" + hash(text(.object(["version": .number(Double(version)), "part": .string(part.rawValue), "value": canonical(value, secrets: secrets)])))
    }

    public static func of(_ parts: [Part: Value], secrets: Secrets = [:]) -> [Part: String] {
        var out: [Part: String] = [:]
        for (part, value) in parts { out[part] = of(part, value, secrets: secrets) }
        return out
    }

    // MARK: compared

    /// What changed since the session began. One with nothing kept of it was begun by an
    /// older lampd, and its parts are asked of nobody: it goes on until it changes once
    /// (its model is asked still, as its run said it).
    /// - Parameter saved: nil for a session of before.
    public static func changed(saved: [Part: String]?, now: [Part: String]) -> [Part] {
        guard let saved else { return [] }
        return Part.allCases.filter { saved[$0] != now[$0] }
    }

    /// The model asked of a session whose parts are unknown: both must be said.
    // theirs: server/src/services/heartbeat/workspaces.ts (session model compatibility) at dadbc495
    public static func modelChanged(saved: String?, configured: String?) -> Bool {
        guard let saved = saved?.trimmed.nilIfEmpty, let configured = configured?.trimmed.nilIfEmpty else { return false }
        return saved != configured
    }

    public static func words(_ changed: [Part]) -> String? {
        changed.isEmpty ? nil : changed.map(\.words).joined(separator: ", ")
    }
}
