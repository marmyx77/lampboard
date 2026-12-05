// The permission rule ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/permissions.ts at dadbc495. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: bypass is granted to a role by the
// person and is not the default; Claude Code's other modes. See Ported/PAPERCLIP.md.
import Foundation

/// What the person lets a role's runs do (E-E5, E-E8, E-E11, E-E31): kept by
/// `lampd` in its own state, never read from a folder an agent writes (D226). With
/// none, a run is what it always was: edits accepted, five tools, nothing skipped.
public struct RunGrant: Codable, Equatable, Sendable {

    public enum Permissions: String, Codable, Sendable, CaseIterable {
        /// Edits accepted, the tools of today.
        case edits
        /// Read and plan, change nothing.
        case plan
        /// Claude Code's own classifier decides.
        case auto
        /// Only what is listed, and no question asked.
        case list
        /// Everything: what Claude Code calls bypassing.
        case skip
    }

    public enum Confine: String, Codable, Sendable { case none, folder }

    public var permissions: Permissions
    /// With `list`, all it may call; with `edits`, beside the tools of today.
    public var tools: [String]
    /// Folders it may work in besides its own.
    public var folders: [String]
    /// The MCP servers it has, of those its account has; nil is all of them.
    public var mcp: [String]?
    /// Whether it can write only in its folders.
    public var confine: Confine

    public init(permissions: Permissions = .edits, tools: [String] = [], folders: [String] = [], mcp: [String]? = nil, confine: Confine = .none) {
        self.permissions = permissions
        self.tools = tools
        self.folders = folders
        self.mcp = mcp
        self.confine = confine
    }

    /// Why it cannot be given, or nil. What it says reaches a command line.
    public func problem(home: String) -> String? {
        for tool in tools {
            if tool.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "a tool has no name" }
            if tool.hasPrefix("-") { return "«\(tool)» is an option, not a tool" }
            if tool.contains(",") || tool.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }) { return "«\(tool)» is not one tool" }
            if Self.name(of: tool) == "*" { return "every tool is «skip»: say it" }
        }
        if permissions == .list, tools.isEmpty { return "a list of no tools is nothing: name them" }
        if permissions == .skip || permissions == .plan || permissions == .auto, !tools.isEmpty { return "tools are listed with «edits» or «list»" }
        let home = (home as NSString).standardizingPath
        for folder in folders {
            let clean = (folder as NSString).standardizingPath
            if !folder.hasPrefix("/") || folder.unicodeScalars.contains(where: { $0.value < 0x20 }) { return "«\(folder)» is not an absolute folder" }
            if clean == "/" || clean == home || home.hasPrefix(clean + "/") { return "«\(folder)» is everything, or the whole home: name the folder" }
            if let kept = Self.kept.first(where: { clean == home + $0 || clean.hasPrefix(home + $0 + "/") }) { return "~\(kept) is the account's or lampd's own" }
        }
        for name in mcp ?? [] where name.range(of: #"^[A-Za-z0-9][A-Za-z0-9_. -]{0,63}$"#, options: .regularExpression)?.upperBound != name.endIndex { return "«\(name)» is not a server's name" }
        return nil
    }

    /// Folders under the home that hold what decides what an agent may do.
    static let kept = ["/.claude", "/.codex", "/.ssh", "/.gnupg", "/.config/lampd", "/.local/state/lampd"]

    private static func name(of tool: String) -> String { String(tool.prefix { $0 != "(" }) }

    /// A run's command line with it. Bypassing is asked for as it is, and never
    /// made a list of tools on the way: Claude Code refuses it itself where it must.
    // theirs: packages/adapters/claude-local/src/server/permissions.ts#buildClaudeExecutionPermissionArgs at dadbc495
    public func applied(to arguments: [String]) -> [String] {
        var out: [String] = [], i = 0, listed: [String] = [], refused: [String]?
        while i < arguments.count {
            switch arguments[i] {
            case "--disallowedTools" where i + 1 < arguments.count:
                refused = (refused ?? []) + arguments[i + 1].split(separator: ",").map(String.init)
                i += 2
            case "--permission-mode" where i + 1 < arguments.count: i += 2
            case "--allowedTools" where i + 1 < arguments.count:
                listed = arguments[i + 1].split(separator: ",").map(String.init)
                i += 2
            case "--dangerously-skip-permissions": i += 1
            default:
                out.append(arguments[i])
                i += 1
            }
        }
        switch permissions {
        case .skip: out.append("--dangerously-skip-permissions")
        case .edits: out += ["--permission-mode", "acceptEdits", "--allowedTools", (listed + tools.filter { !listed.contains($0) }).joined(separator: ",")]
        case .plan: out += ["--permission-mode", "plan"]
        case .auto: out += ["--permission-mode", "auto"]
        case .list: out += ["--permission-mode", "dontAsk", "--allowedTools", tools.joined(separator: ",")]
        }
        for folder in folders { out += ["--add-dir", (folder as NSString).standardizingPath] }
        // A tool it is granted is not taken away; with everything granted, nothing is (row 37).
        let granted = Set(tools.map(Self.name))
        if let left = refused?.filter({ !granted.contains($0) }), permissions != .skip, !left.isEmpty { out += ["--disallowedTools", left.joined(separator: ",")] }
        return out
    }

    /// One line, for the person.
    public var line: String {
        var out = [permissions.rawValue + (tools.isEmpty ? "" : " (\(tools.joined(separator: ", ")))")]
        if !folders.isEmpty { out.append("also in \(folders.joined(separator: ", "))") }
        if let mcp { out.append(mcp.isEmpty ? "no MCP server" : "MCP \(mcp.joined(separator: ", "))") }
        if confine == .folder { out.append("writes only there") }
        return out.joined(separator: "; ")
    }
}
