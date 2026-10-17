import Foundation
import LampBoardCore

extension LightSession {

    /// A `V1Row` as the row draws it. `sourceId` is the pairing's id, never the
    /// host: the same folder on two machines is two rows.
    ///
    /// Everything the source does not say stays unsaid: no context ring without a
    /// count, no tool without a name, no failure reason on a row that did not fail.
    init(row: V1Row, sourceId: String) {
        let snapshot = row.session
        let extras = row.extras
        let status = SessionStatus(rawValue: snapshot.status) ?? .idle
        self.init(
            id: row.id,
            sourceId: sourceId,
            project: snapshot.path,
            title: snapshot.title,
            status: status,
            statusSince: snapshot.statusSince,
            updatedAt: snapshot.updatedAt,
            lastMessage: snapshot.lastMessage,
            failureReason: status == .failed ? StopReason.from(rawValue: snapshot.failureReason) : nil,
            pendingAsk: status == .awaiting ? snapshot.pendingAsk : nil,
            runningTool: status == .working ? extras.runningTool.map {
                // `v1` sends the tool's name only; its clock is the last sign of life.
                RunningTool(tool: $0, detail: nil, since: extras.stuckSince ?? snapshot.updatedAt)
            } : nil,
            waitingOn: snapshot.waitingOn,
            activeSubagents: max(0, snapshot.activeSubagents),
            unreadAnswers: max(0, snapshot.unreadAnswers ?? 0),
            context: Self.context(of: snapshot),
            agent: Agent(rawValue: snapshot.harness) ?? .claudeCode,
            cacheMinutes: extras.cacheMinutes,
            fileConflict: extras.fileConflict,
            surface: Self.surface(entrypoint: snapshot.entrypoint, origin: snapshot.origin),
            permissionMode: extras.permissionMode,
            listeners: snapshot.waitingOn.filter { AppConfig.backgroundTaskTypesThatOnlyListen.contains($0.lowercased()) }.count,
            stateBasis: extras.stateBasis,
            terminalTarget: Self.tmuxSession(extras.terminal),
            heldByMac: extras.heldByMac,
            jobId: snapshot.jobId.flatMap { BackgroundJobParser.isSafe(id: $0) ? $0 : nil },
            entrypoint: snapshot.entrypoint
        )
    }

    /// `tmux:<name>` → `<name>`, when tmux would take the name back.
    static func tmuxSession(_ terminal: String?) -> String? {
        guard let terminal, terminal.hasPrefix("tmux:") else { return nil }
        let name = String(terminal.dropFirst("tmux:".count))
        return TmuxSizeRule.isSessionName(name) ? name : nil
    }

    private static func context(of snapshot: SessionSnapshot) -> ContextGauge? {
        guard let tokens = snapshot.contextTokens, tokens >= 0, let model = snapshot.contextModel else { return nil }
        let confidence = snapshot.contextConfidence.flatMap(ContextReading.Confidence.init(rawValue:)) ?? .unknown
        return ContextGauge(tokens: tokens, model: model, window: snapshot.contextWindow, confidence: confidence)
    }

    private static func surface(entrypoint: String?, origin: String) -> String? {
        if origin == SessionOrigin.background.rawValue { return "background" }
        switch entrypoint {
        case "claude-vscode": return "VS Code"
        case "cli": return "terminal"
        case .some(let other) where !other.isEmpty: return other
        default: return origin == SessionOrigin.terminal.rawValue ? "terminal" : nil
        }
    }
}
