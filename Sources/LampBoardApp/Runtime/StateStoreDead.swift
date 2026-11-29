import Darwin
import Foundation
import LampBoardCore

/// Its own file: `StateStore.swift` stays under the eight hundred lines this project refuses.
extension StateStore {
    /// An empty read is never taken as «nothing runs»: it erased every row on a bad one.
    /// So the last session to die without a `SessionEnd` kept its row for twelve hours,
    /// alone on the Mac. Its process is asked about instead: one that was seen running and
    /// that the system no longer knows is over.
    func forgetTheDead(now: Date) {
        let dead = state.sessions.values.filter { session in
            guard session.harness == .claudeCode, !session.workspace.isRemote, let pid = seenAlive[session.id] else { return false }
            return kill(pid_t(pid), 0) != 0 && errno == ESRCH
        }.map(\.id)
        guard !dead.isEmpty else { return }
        Diagnostics.log("died with no word: \(dead.map { $0.prefix(8) })")
        apply(.reconcile(alive: Set(state.sessions.keys).subtracting(dead), evenIfEmpty: true), now: now)
        dead.forEach { seenAlive[$0] = nil }
    }
}
