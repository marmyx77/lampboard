import Foundation

/// One session, one row (§2.2 «Righe doppie»). A Mac shows its tunnel's rows
/// too, the ones of the nodes its hooks reach; the phone takes a node's rows
/// **from the node** when it is paired with it, and drops the copy the Mac
/// relays. A node the phone is not paired with (no `lampd` there, or never
/// added) keeps the Mac's copy, said as relayed.
enum RelayedRows {

    /// What a node the phone reads directly is called, by every name the Mac
    /// may know it by: the name given in the app, the name it gives itself, its
    /// host and the host's first label. Lowercased.
    static func names(machineName: String, sourceName: String?, host: String) -> Set<String> {
        var out: Set<String> = []
        for name in [machineName, sourceName ?? "", host, host.split(separator: ".").first.map(String.init) ?? ""] {
            let clean = name.trimmingCharacters(in: .whitespaces).lowercased()
            if !clean.isEmpty { out.insert(clean) }
        }
        return out
    }

    /// `sessions` without the relayed copies of what a direct node shows:
    /// dropped when the node itself has the session, or when the Mac names a
    /// node the phone reads directly (a session that just ended there must not
    /// come back through the Mac).
    static func visible(_ sessions: [LightSession], directNodeSources: Set<String>, directNodeNames: Set<String>) -> [LightSession] {
        let direct = Set(sessions.filter { $0.relayedFrom == nil && directNodeSources.contains($0.sourceId) }.map(\.id))
        return sessions.filter { session in
            guard let relayed = session.relayedFrom else { return true }
            if direct.contains(session.id) { return false }
            return !directNodeNames.contains(relayed.lowercased())
        }
    }
}
