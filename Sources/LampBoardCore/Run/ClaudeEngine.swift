// The engine choice follows Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/acp.ts at dadbc495:
// `resolveClaudeExecutionEngine`, `resolveClaudeExecutionEngineForRun`,
// `classifyClaudeTerminalSessionFailure`, `mapClaudeAcpAuthErrorCode`. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: a role's engine is the person's word kept by
// lampd; the bridge is pinned and asked its version; the asks of a run are refused, never
// approved. See Ported/PAPERCLIP.md.
import Foundation

/// How Claude Code is run (E-E33): over the Agent Client Protocol, by the bridge
/// `claude-agent-acp`, or as the command line it always was. ACP is the default; the CLI
/// is a choice said out loud. One is never put in the other's place on the way: an ACP
/// that cannot start ends its run, and says how to choose the CLI (E-N8).
public enum ClaudeEngine: String, Codable, Sendable, CaseIterable {
    case acp, cli

    /// The setting of a spec, and of a role, that says it.
    public static let setting = "engine"
    /// The engine of a spec and a role that say none: the product's, unless lampd's own
    /// environment says another for the whole machine (`machineVariable`, which a run cannot
    /// set for lampd). The runners of the suites written for the command line set it to the CLI.
    nonisolated(unsafe) public static var fallback: ClaudeEngine =
        ClaudeEngine(rawValue: ProcessInfo.processInfo.environment[machineVariable] ?? "") ?? product
    /// lampd's own variable for the machine's default engine, passed to its runs' units.
    public static let machineVariable = "LAMPD_CLAUDE_ENGINE"
    /// What the product runs: ACP, decided by the owner on 1 December 2026 (E-E33, option B).
    public static let product: ClaudeEngine = .acp

    public struct Selection: Codable, Equatable, Sendable {
        public var engine: ClaudeEngine
        /// Said by the spec or the role, not taken by default.
        public var explicit: Bool
        public init(_ engine: ClaudeEngine, explicit: Bool) {
            self.engine = engine
            self.explicit = explicit
        }
    }

    // theirs: packages/adapters/claude-local/src/server/acp.ts#resolveClaudeExecutionEngine at dadbc495
    /// What a spec asks: its setting, else ACP.
    public static func selection(_ spec: TaskSpec) -> Selection {
        selection(spec.text(setting))
    }

    public static func selection(_ said: String?) -> Selection {
        switch said?.trimmingCharacters(in: .whitespaces).lowercased() {
        case "acp": return Selection(.acp, explicit: true)
        case "cli": return Selection(.cli, explicit: true)
        default: return Selection(fallback, explicit: false)
        }
    }

    /// How the person reads it.
    public var label: String {
        switch self {
        case .acp: return "ACP (steer, cancel a turn)"
        case .cli: return "Command line"
        }
    }

    /// Said where an ACP run cannot be, with what to do (theirs: «Repair the ACP setup, or
    /// explicitly set engine=cli»).
    public static func unavailable(_ why: String) -> String {
        "\(why) Repair the ACP engine (\(AcpBridge.install)), or choose the command line for this role: lampd role engine --engine cli."
    }
}

/// The bridge that speaks ACP for Claude Code (Zed's protocol), pinned: what a run may do
/// was read and tried on this version, and another is not run in its place.
public enum AcpBridge {
    public static let package = "@agentclientprotocol/claude-agent-acp"
    /// Published on npm on 16 November 2026, fifteen days before it was pinned.
    public static let version = "0.107.3"
    public static let program = "claude-agent-acp"
    /// How it is put where lampd looks first: lampd's installer does it, pinned by its hash.
    public static var install: String { "Scripts/acp-bridge-install.sh ~/.local/lib/lampd/acp, which Scripts/lampd-install.sh runs" }

    /// Why the version a bridge says is not the pinned one, or nil.
    public static func problem(version said: String?) -> String? {
        guard let said = said?.trimmingCharacters(in: .whitespacesAndNewlines), !said.isEmpty else {
            return "\(program) did not say its version."
        }
        return said == version ? nil : "\(program) is \(said); lampd runs \(version), the version it was tried on."
    }
}

/// What a failure the bridge reports means for a run (E-N8): a sign-in, a quota, or
/// neither. Only the provider's own quota words are a quota; a limit of turns, of the
/// context or of a budget is not.
public enum AcpFailure {
    /// The bridge's own words when the provider gives no title.
    public static let quotaFallback = "The Claude account has no available quota."

    public enum Kind: String, Equatable, Sendable { case login, quota, unknownSession, other }

    // theirs: packages/adapters/claude-local/src/server/acp.ts#classifyClaudeTerminalSessionFailure at dadbc495
    /// A JSON-RPC error of the bridge.
    public static func kind(code: Int?, message: String, resuming: Bool) -> Kind {
        let lower = message.lowercased()
        // -32000 is ACP's «authentication required».
        if code == -32000 || lower.contains("authentication required") || lower.contains("auth_required") { return .login }
        if message.contains(quotaFallback) || lower.contains("usage limit") { return .quota }
        // -32002 is «resource not found»: on a resume, the conversation.
        if resuming, code == -32002 || lower.contains("not found") { return .unknownSession }
        return .other
    }

    // theirs: packages/adapters/claude-local/src/server/acp.ts#mapClaudeAcpAuthErrorCode at dadbc495
    /// The words of the result a failed request leaves: those the command line's rules
    /// already read, so a sign-in, a quota and a lost conversation are what they are on
    /// either engine.
    public static func words(_ kind: Kind, message: String, session: String?) -> String {
        switch kind {
        case .login: return "Authentication required: not logged in · Please run /login. (\(message))"
        case .quota: return message
        case .unknownSession: return "No conversation found with session ID: \(session ?? "")"
        case .other: return "The ACP engine said: \(message)"
        }
    }
}

/// The lines the ACP engine adds to the stream the command line prints. Every raw message
/// of Claude Code is printed as it is; these say what only the protocol knows.
public enum AcpRecord {
    static let startup = "acp_startup_failure"

    /// It could not start: nothing was done (E-N8).
    public static func startupFailure(_ reason: String) -> [String: Any] { ["type": "system", "subtype": startup, "reason": reason] }

    /// The reason a line says the engine could not start, when it says so.
    public static func startupFailure(in line: String) -> String? {
        guard line.contains(startup), let record = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
              record["type"] as? String == "system", record["subtype"] as? String == startup else { return nil }
        return record["reason"] as? String ?? "the ACP engine could not start"
    }

    /// A request answered with an error and no word of Claude Code's: its result.
    public static func failedResult(_ words: String, session: String?) -> [String: Any] {
        var record: [String: Any] = ["type": "result", "subtype": "error_during_execution", "is_error": true, "result": words]
        if let session { record["session_id"] = session }
        return record
    }

    /// What the protocol said that Claude Code's own messages do not: kept whole, for the
    /// view that draws a conversation from them.
    public static func protocolLine(_ method: String, _ params: Any, answer: Any? = nil) -> [String: Any] {
        var record: [String: Any] = ["type": "acp", "method": method, "params": params]
        if let answer { record["answer"] = answer }
        return record
    }

    /// The echo of a message taken: what `RunMail.taken` reads, as on the command line.
    public static func taken(_ id: String, text: String, session: String?) -> [String: Any] {
        ["type": "user", "isReplay": true, "uuid": id, "session_id": session ?? "", "message": ["role": "user", "content": text]]
    }

    /// The answer to an interrupt, as the command line gives it.
    public static func controlResponse(_ id: String) -> [String: Any] {
        ["type": "control_response", "response": ["subtype": "success", "request_id": id]]
    }
}
