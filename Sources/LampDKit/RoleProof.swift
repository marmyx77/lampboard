// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/agent-harness-verification.ts at dadbc495
// (`harnessVerificationDigest` and what makes a pass reusable). MIT, Copyright (c)
// 2025 Paperclip AI. Changed: one machine; the account's sign-in file by its size and
// time, never its content; a credential nobody can name makes no proof. See
// Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// What a passed test of a role proved, so that the same is not paid for twice
/// (T-L06): everything the test used, under a key of this machine's own.
public struct RoleProof: EngineRow {
    public static let table = "roleProofs"
    public static let key = ["id"]
    public static let columns: [String: Engine.Column] = ["at": .date]
    public var id: String
    public var digest: String
    public var at: Date

    // theirs: server/src/services/agent-harness-verification.ts#harnessVerificationDigest at dadbc495
    /// What a pass is of. Nil when the credential it used cannot be named, or the
    /// program cannot be found: such a pass proves nothing afterwards.
    public static func digest(_ config: ProbeConfig, trusted: [String: String], key: SymmetricKey, instructions: String?,
                              program: String?) -> String? {
        guard config.agent == .claude, let program, let tool = stamp(program) else { return nil }
        let environment = ProbeEnvironment.child(role: config.environment, trusted: trusted)
        guard let credential = credential(environment) else { return nil }
        var parts: [String] = ["role-proof-1", config.agent.rawValue, program, tool, config.folder, config.model, config.effort,
                               config.maxTurns.map(String.init) ?? "", credential, instructions ?? ""]
        parts += environment.sorted { $0.key < $1.key }.flatMap { [$0.key, $0.value] }
        // Each part with its length: no two different lists read as one.
        var data = Data()
        for part in parts { data.append(Data("\(part.utf8.count):".utf8)); data.append(Data(part.utf8)) }
        return "v1:hmac-sha256:" + HMAC<SHA256>.authenticationCode(for: data, using: key).map { String(format: "%02x", $0) }.joined()
    }

    /// Which sign-in, and which of its generations, the agent would use: a key or a
    /// token of the environment's, which the digest covers; else the account's file, by
    /// its time and size. Bedrock's keys kept elsewhere are nobody's to name.
    static func credential(_ environment: [String: String]) -> String? {
        func has(_ key: String) -> Bool { !(environment[key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
        if ClaudeEnvironmentTest.bedrock(role: [:], host: environment) {
            return has("AWS_BEARER_TOKEN_BEDROCK") || (has("AWS_ACCESS_KEY_ID") && has("AWS_SECRET_ACCESS_KEY")) ? "bedrock" : nil
        }
        for key in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN"] where has(key) { return key }
        let folder = has("CLAUDE_CONFIG_DIR") ? environment["CLAUDE_CONFIG_DIR"]! : environment["HOME"].map { $0 + "/.claude" }
        return folder.flatMap { stamp($0 + "/.credentials.json") }
    }

    /// A file as it stands: never opened.
    static func stamp(_ path: String) -> String? {
        var info = stat()
        guard stat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        #if canImport(Darwin)
        let (s, n) = (info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec)
        #else
        let (s, n) = (info.st_mtim.tv_sec, info.st_mtim.tv_nsec)
        #endif
        return "\(info.st_ino) \(info.st_size) \(s).\(n)"
    }

    /// The machine's key, made once, the account's alone: without it a digest says nothing.
    static func machineKey(_ paths: LampDPaths) throws -> SymmetricKey {
        let path = paths.stateDirectory + "/role-proof.key"
        func read() -> SymmetricKey? { FileManager.default.contents(atPath: path).flatMap { $0.count == 32 ? SymmetricKey(data: $0) : nil } }
        if let key = read() { return key }
        try LampDPaths.makeDirectory(paths.stateDirectory)
        return try FileLock.with(path + ".lock") {
            if let key = read() { return key }
            let key = SymmetricKey(size: .bits256)
            try AtomicFile.write(key.withUnsafeBytes { Data($0) }, to: path)
            return key
        }
    }
}
