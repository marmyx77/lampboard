import Foundation
import LampBoardCore

/// Which agent a conversation belongs to: it tints the grip, never the lamp.
enum Agent: String, Codable, Sendable, Equatable {
    case claudeCode = "claude"
    case codex
    case command

    var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .command: return "command"
        }
    }
}

/// The tool a working turn is running, and since when.
struct RunningTool: Codable, Sendable, Equatable {
    let tool: String
    let detail: String?
    let since: Date

    /// A quarter of an hour on one tool is yellow that is not progress.
    static let stuckAfter: TimeInterval = 15 * 60
}

/// One conversation as the row draws it: the phone's view of a `V1Row` of the
/// Core (`init(row:sourceId:)`), already reduced by its source (the phone
/// receives the state, it does not compute it). Kept as a view rather than the
/// row itself: the row's machine is a pairing id here, its folder the key the
/// person's order is kept by, and the demo makes them without any protocol.
struct LightSession: Identifiable, Sendable, Equatable {
    let id: String
    /// The machine that reported it (a pairing id, never a host name).
    let sourceId: String
    /// The project folder on that machine.
    let project: String
    var title: String?
    var status: LightStatus
    var statusSince: Date
    var updatedAt: Date
    var lastMessage: String?
    var failureReason: StopReason?
    /// What it is asking: `Bash: npm publish`.
    var pendingAsk: String?
    var runningTool: RunningTool?
    /// The background work a paused turn is waiting on: `shell`, `monitor`, …
    var waitingOn: [String] = []
    var activeSubagents: Int = 0
    /// Answers nobody has read since the person last looked (R3c).
    var unreadAnswers: Int = 0
    var context: ContextGauge?
    var agent: Agent = .claudeCode
    /// Minutes the prompt cache stays warm (v1 `cacheMinutes`), when known.
    var cacheMinutes: Int?
    /// Another conversation is editing the same file (v1 `fileConflict`).
    var fileConflict: String?
    /// Where it runs: `terminal`, `VS Code`, `background`.
    var surface: String?
    /// The permission mode it runs in: `default`, `acceptEdits`, `plan`, …
    var permissionMode: String?
    /// Registered listeners (monitors) that only listen.
    var listeners: Int = 0
    /// How the state was learned when no hook of the session reached its source
    /// (`V1StateBasis`): a row read from the session's own file cannot show amber,
    /// green or red, and says so.
    var stateBasis: V1StateBasis?
    /// The tmux session a terminal attaches to, when the source names one.
    var terminalTarget: String?
    /// A permission question the Mac holds in process: answered there, not here.
    var heldByMac = false
    /// A background session's job (`claude --bg`): its terminal is `claude attach <job>` (L.A8).
    var jobId: String?
    /// How it was started, as Claude Code says: `claude-vscode` for a session VS Code hosts.
    var entrypoint: String?

    /// The machine a Mac relays this row for (its tunnel, D24), when the row is
    /// not the Mac's own: the node's name as the Mac knows it. `nil` for a row
    /// of the source itself (§2.2 «Righe doppie»).
    var relayedFrom: String?

    /// The project's identity across sources: the same folder on two machines is two rows.
    var projectKey: String { Self.key(sourceId: sourceId, relayedFrom: relayedFrom, project: project) }

    /// A row's key: its source, the machine it is relayed for if any, its folder.
    static func key(sourceId: String, relayedFrom: String?, project: String) -> String {
        sourceId + ":" + (relayedFrom.map { "@" + $0 + ":" } ?? "") + project
    }

    /// The folder's last component.
    var folderName: String {
        let trimmed = project.hasSuffix("/") ? String(project.dropLast()) : project
        return trimmed.split(separator: "/").last.map(String.init) ?? trimmed
    }

    /// What the row calls a single conversation.
    var displayName: String {
        guard let title, !title.trimmingCharacters(in: .whitespaces).isEmpty else { return folderName }
        return title
    }

    /// The tool it has sat on for `RunningTool.stuckAfter`, if any.
    func stuckTool(at now: Date) -> RunningTool? {
        guard status == .working, let tool = runningTool,
              now.timeIntervalSince(tool.since) >= RunningTool.stuckAfter else { return nil }
        return tool
    }
}
