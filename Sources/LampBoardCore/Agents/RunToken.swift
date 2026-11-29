// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/agent-auth-jwt.ts at dadbc495 (`createLocalAgentJwt`,
// `verifyLocalAgentJwt`: bound to a run and its agent, an instance, a life of two
// days). MIT, Copyright (c) 2025 Paperclip AI. Changed: a random token whose digest
// the store keeps, in place of a signed one: an agent of the same account could
// read the key it would be signed with. See Ported/PAPERCLIP.md.
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// A run's own token (E-P5, D267): made when the run starts, for that run and its role,
/// good until the run ends. What a run writes is its role's by it, and not by what it
/// says. It is kept nowhere but in the run's environment: the store has its digest.
public enum RunToken {

    public static let variable = "LAMPBOARD_RUN_TOKEN"
    static let prefix = "lbrt_"
    static let bytes = 32
    /// A run that nobody ended: its token is not good for ever.
    public static let life: TimeInterval = 48 * 3600

    public struct Record: Equatable, Sendable {
        public var run: String
        public var execution: String
        public var project: String
        public var role: String?
        /// The `lampd` that made it: another one's store does not take it.
        public var instance: String
        public var digest: String
        public var issuedAt: Date
        public var expiresAt: Date

        public init(run: String, execution: String, project: String, role: String?, instance: String, digest: String, issuedAt: Date, expiresAt: Date) {
            self.run = run
            self.execution = execution
            self.project = project
            self.role = role
            self.instance = instance
            self.digest = digest
            self.issuedAt = issuedAt
            self.expiresAt = expiresAt
        }
    }

    public enum Refusal: String, Error, Sendable {
        case malformed = "it is no token of a run"
        case unknown = "no run here has it"
        case expired = "it is past its life"
        case ended = "its run has ended"
    }

    // theirs: server/src/agent-auth-jwt.ts#createLocalAgentJwt at dadbc495
    /// A token and what the store keeps of it.
    public static func issue(run: String, execution: String, project: String, role: String?, instance: String, now: Date,
                             random: [UInt8]? = nil) -> (token: String, record: Record) {
        let material = random ?? (0..<bytes).map { _ in UInt8.random(in: .min ... .max) }
        let body = Data(material).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let token = prefix + body
        return (token, Record(run: run, execution: execution, project: project, role: role, instance: instance, digest: digest(token) ?? "",
                              issuedAt: now, expiresAt: now.addingTimeInterval(life)))
    }

    /// Nil for what is no token: never looked for.
    public static func digest(_ token: String) -> String? {
        guard token.range(of: "^lbrt_[A-Za-z0-9_-]{43}$", options: .regularExpression) == token.startIndex..<token.endIndex else { return nil }
        return SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// A name for a file of one of several, out of a text that is nobody's to read there.
    public static func fingerprint(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    // theirs: server/src/agent-auth-jwt.ts#verifyLocalAgentJwt at dadbc495
    /// - Parameters:
    ///   - find: the record a digest has in this machine's store.
    ///   - live: whether a run goes on, by its id.
    public static func verify(_ token: String, instance: String, now: Date, find: (String) -> Record?, live: (String) -> Bool) -> Result<Record, Refusal> {
        guard let digest = digest(token) else { return .failure(.malformed) }
        guard let record = find(digest), record.digest == digest, record.instance == instance else { return .failure(.unknown) }
        guard now < record.expiresAt, record.issuedAt <= now.addingTimeInterval(60) else { return .failure(.expired) }
        guard live(record.run) else { return .failure(.ended) }
        return .success(record)
    }

    /// Why what a command says of its writer is not what its token proves, or nil.
    public static func mismatch(_ record: Record, project: String?, role: String?, author: String?) -> String? {
        if let project, project != record.project { return "this run is \(record.project)'s: it does not write for \(project)" }
        guard let own = record.role else {
            return role.map { "this run has no role: it does not write as \($0)" }
        }
        if let role, role != own { return "this run is \(own)'s: it does not write as \(role)" }
        if let author, author != own { return "this run is \(own)'s: it does not sign as \(author)" }
        return nil
    }
}
