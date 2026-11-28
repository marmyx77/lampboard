import Foundation
import LampBoardCore

/// The rows of another agent's sessions LampBoard started in tmux (r5.3 §21).
///
/// No hook and no transcript make them: their tmux sessions do, here as the
/// tmux places' round reads them, on another machine as its probe does. A row
/// is open while its session is there and goes when it ends; a host that has
/// not answered keeps its rows, as for every other row. The lamp rests unless
/// the agent's own state was read (opencode), and changes only forward in time,
/// so a done the person has seen stays seen.
///
/// Codex on this Mac is left out: the Codex probe already gives it its row,
/// from the rollout its process holds.
extension StateStore {

    /// Adopts and keeps them; their ids, for the age rule.
    func adoptAgentSessions(_ local: [AgentPane], at now: Date) -> Set<String> {
        var panes: [(pane: AgentPane, host: String?)] = local.filter { $0.agent != SessionAgent.codex.id }.map { ($0, nil) }
        for host in remoteHosts { panes += (remoteAgents[host] ?? []).map { ($0, host) } }
        for (pane, host) in panes {
            let row = pane.row(host: host, now: now)
            guard let known = state.sessions[row.id] else {
                apply(.adopt(row), now: now)
                Diagnostics.log("agent adopted: \(row.id.prefix(8)) \(pane.agent) in \(pane.folder)\(host.map { " on \($0)" } ?? "")")
                continue
            }
            guard known.harness == .agent, known.baseStatus != row.baseStatus, row.statusSince > known.statusSince else { continue }
            apply(.derive(sessionId: row.id, status: row.baseStatus, at: row.statusSince), now: now)
        }
        // Silence is not an end: a configured host that has not answered keeps them.
        let silent = state.sessions.values.filter { row in
            row.harness == .agent && row.workspace.host.map { remoteHosts.contains($0) && remoteSessions[$0] == nil } == true
        }.map(\.id)
        let alive = Set(panes.map(\.pane.sessionId)).union(silent)
        apply(.reconcile(alive: alive, harness: .agent, evenIfEmpty: true), now: now)
        return alive
    }
}
