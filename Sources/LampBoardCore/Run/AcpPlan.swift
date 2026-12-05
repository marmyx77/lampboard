// The session parameters follow Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/acp.ts at dadbc495, `buildClaudeAcpConfig`
// (the model, the permission mode, the session's options). MIT, Copyright (c) 2025
// Paperclip AI. Changed: read from the very command line the CLI engine runs, after every
// grant and skill has written on it; a word the bridge cannot be given refuses the run; no
// ask is ever approved. See Ported/PAPERCLIP.md.
import Foundation

/// What an ACP session of Claude Code is asked (E-N8), read from the command line a run
/// would have on the CLI engine. Whatever wrote on that line — a role's grant, its skills,
/// its folders, its MCP servers — is what the session gets: the same words, never more.
/// A word it cannot give the bridge is not dropped: the run is refused.
public struct AcpPlan: Equatable, Sendable {

    /// The modes of a session, as the bridge names them.
    public enum Mode: String, Equatable, Sendable {
        case `default`, acceptEdits, plan, auto, bypassPermissions
    }

    public var mode: Mode = .default
    /// The tools that run without asking, beside what the account's settings allow.
    public var allowedTools: [String] = []
    public var directories: [String] = []
    public var mcpConfig: String?
    public var strictMcp = false
    public var resume: String?
    public var model: String?
    public var effort: String?
    public var maxTurns: Int?
    public var appendSystemPrompt: String?
    /// The settings Claude Code loads (`ClaudeSetup`); nil is all of them, as the bridge has it.
    public var settingSources: [String]?
    /// Tools taken away beside those the bridge takes.
    public var disallowedTools: [String] = []
    /// Its words come as stream-json lines, and more may follow (`RunMail`).
    public var streamInput = false

    public init() {}

    public struct Refusal: Error, Equatable, CustomStringConvertible {
        public var word: String
        public var description: String { "the ACP engine is not given «\(word)»: it is not run" }
    }

    /// Words of the command line that ask for nothing a session holds.
    static let plain: Set<String> = ["-p", "--print", "--verbose", "--replay-user-messages"]

    /// - Throws: `Refusal` at the first word it cannot give.
    public static func read(_ arguments: [String]) throws -> AcpPlan {
        var plan = AcpPlan(), i = 0
        func value() throws -> String {
            guard i + 1 < arguments.count else { throw Refusal(word: arguments[i]) }
            i += 1
            return arguments[i]
        }
        while i < arguments.count {
            let word = arguments[i]
            switch word {
            case _ where plain.contains(word): break
            case "--output-format": guard try value() == "stream-json" else { throw Refusal(word: "\(word) \(arguments[i])") }
            case "--input-format":
                switch try value() {
                case "stream-json": plan.streamInput = true
                case "text": plan.streamInput = false
                default: throw Refusal(word: "\(word) \(arguments[i])")
                }
            case "--permission-mode":
                let said = try value()
                // dontAsk: nothing that is not allowed is asked, and every ask is refused.
                if said == "dontAsk" { plan.mode = .default } else if let mode = Mode(rawValue: said) { plan.mode = mode } else { throw Refusal(word: "\(word) \(said)") }
            case "--dangerously-skip-permissions": plan.mode = .bypassPermissions
            case "--allowedTools", "--allowed-tools":
                plan.allowedTools += try value().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            case "--add-dir": plan.directories.append(try value())
            case "--mcp-config":
                guard plan.mcpConfig == nil else { throw Refusal(word: "\(word) twice") }
                plan.mcpConfig = try value()
            case "--strict-mcp-config": plan.strictMcp = true
            case "--resume": plan.resume = try value()
            case "--model": plan.model = try value()
            case "--effort": plan.effort = try value()
            case "--max-turns":
                guard let turns = Int(try value()), turns > 0 else { throw Refusal(word: "--max-turns \(arguments[i])") }
                plan.maxTurns = turns
            case "--append-system-prompt": plan.appendSystemPrompt = try value()
            case "--setting-sources":
                let said = try value().split(separator: ",", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
                guard said.allSatisfy({ ["user", "project", "local"].contains($0) }) else { throw Refusal(word: "\(word) \(arguments[i])") }
                plan.settingSources = said
            case "--disallowedTools", "--disallowed-tools":
                plan.disallowedTools += try value().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            default: throw Refusal(word: word)
            }
            i += 1
        }
        // The last word of the CLI wins where a grant rewrote it; skip is never both.
        if arguments.contains("--dangerously-skip-permissions") { plan.mode = .bypassPermissions }
        return plan
    }

    /// Tools a session over the bridge has that the command line's `-p` has not (read off
    /// Claude Code 2.1.333's init on both engines, 1 December 2026): taken away, so a run on
    /// ACP can do nothing it could not do on the command line. Switching its own mode is one.
    public static let notOnTheCommandLine = ["EnterPlanMode", "ExitPlanMode", "SendToProject", "SendToProjectContext"]

    /// Only the raw messages the command line prints: no partial message, no stream event.
    public static let rawMessages: [[String: String]] = ["system", "assistant", "user", "result", "rate_limit_event"].map { ["type": $0] }

    /// `session/new` and `session/resume`'s `_meta`: what Claude Code is started with.
    /// - Parameter mcpServers: the servers of the MCP file, already read.
    public func meta(mcpServers: [String: Any]?) -> [String: Any] {
        var options: [String: Any] = [
            // One more call a turn the command line does not make: not asked.
            "promptSuggestions": false,
            // Bypass is in a session's modes only when it is the run's: the agent cannot reach it.
            "allowDangerouslySkipPermissions": mode == .bypassPermissions,
        ]
        if let model { options["model"] = model }
        if let effort { options["effort"] = effort }
        if let maxTurns { options["maxTurns"] = maxTurns }
        if !allowedTools.isEmpty { options["allowedTools"] = allowedTools }
        if !directories.isEmpty { options["additionalDirectories"] = directories }
        if let mcpServers { options["mcpServers"] = mcpServers }
        if strictMcp { options["strictMcpConfig"] = true }
        if let settingSources { options["settingSources"] = settingSources }
        options["disallowedTools"] = Self.notOnTheCommandLine + disallowedTools.filter { !Self.notOnTheCommandLine.contains($0) }
        var meta: [String: Any] = ["claudeCode": ["options": options, "emitRawSDKMessages": Self.rawMessages]]
        if let appendSystemPrompt { meta["systemPrompt"] = ["append": appendSystemPrompt] }
        return meta
    }

    /// Whether the mode a message says the session is in is the one asked. Anything else —
    /// wider or narrower — ends the run: a grant is never changed on the way.
    public func holds(mode said: String) -> Bool { said == mode.rawValue }
}

/// The answer to an ask for permission: refused, as the command line refuses it when
/// nobody is there (E-E5). The bridge's own option to refuse once, else cancelled.
public enum AcpPermission {
    public static func refusal(_ params: [String: Any]) -> [String: Any] {
        let options = params["options"] as? [[String: Any]] ?? []
        if let reject = options.first(where: { $0["kind"] as? String == "reject_once" }) ?? options.first(where: { ($0["kind"] as? String)?.hasPrefix("reject") == true }),
           let id = reject["optionId"] as? String {
            return ["outcome": ["outcome": "selected", "optionId": id]]
        }
        return ["outcome": ["outcome": "cancelled"]]
    }
}
