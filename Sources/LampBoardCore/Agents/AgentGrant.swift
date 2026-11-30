#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// What the person lets run (D262): a role by one agent, with what it is given; a folder's
/// agent as its files are. Pure: the files are read, and the grant kept, by `lampd`.
public struct AgentGrant: Codable, Equatable, Sendable {
    public var adapter: TaskAdapter
    /// The executable, and what was in it.
    public var command: String?
    public var digest: String?
    public var settings: [String: Engine.JSON]
    public var configDir: String?

    public init(adapter: TaskAdapter, command: String? = nil, digest: String? = nil, settings: [String: Engine.JSON] = [:], configDir: String? = nil) {
        self.adapter = adapter
        self.command = command
        self.digest = digest
        self.settings = settings
        self.configDir = configDir
    }

    /// All of it, in a word that is another when any of it is.
    public var fingerprint: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(self)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Claude Code as every role was run before anybody was asked: its tools are the same
    /// short list whatever runs it, and nothing here widens them.
    public var isOrdinary: Bool { adapter == .claude && settings.isEmpty }

    /// What the person reads before and after.
    public var words: String {
        var out = [adapter.rawValue]
        if let command { out.append(command) }
        if let digest { out.append("as it is (\(digest.prefix(12)))") }
        if !settings.isEmpty {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            out.append("settings " + ((try? encoder.encode(settings)).map { String(decoding: $0, as: UTF8.self) } ?? "?"))
        }
        if let configDir { out.append("account \(configDir)") }
        return out.joined(separator: ", ")
    }

    /// Why this is not what was let run, or nil.
    /// - Parameter kept: the fingerprint of what was, and its words.
    public func refusal(kept: (fingerprint: String, words: String)?, who: String) -> String? {
        guard let kept else { return isOrdinary ? nil : "\(who) is not yours to be run by \(words) yet" }
        return kept.fingerprint == fingerprint ? nil : "\(who) would be run by \(words); you let it be run by \(kept.words)"
    }

    /// What an agent may start by itself (D263): Claude Code or Codex in its sandbox, with a
    /// closed list of what a spec carries. Anything that runs a program, asks an address, uses
    /// another account or widens what an agent may do is the person's to start.
    public static func startableByAgents(_ spec: TaskSpec) -> String? {
        guard spec.adapter == .claude || spec.adapter == .codex else { return "\(spec.adapter.rawValue) is the person's to start" }
        let allowed: Set<String> = spec.adapter == .codex ? ["search", "fastMode", "readOnly", "network"] : []
        if let other = (spec.settings ?? [:]).filter({ $0.value != .null }).keys.sorted().first(where: { !allowed.contains($0) }) {
            return "settings.\(other) is the person's to ask"
        }
        // Another account, Claude's or Codex's, is the person's (E-C1).
        if spec.configDir != nil { return "configDir is the person's to ask" }
        return nil
    }
}
