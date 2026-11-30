import Foundation

/// An old card says so, and is never withdrawn (A-A06, D366): read on the page from what its row
/// carries, its last activity and whether anybody is on it.
extension InboxItem {

    public struct Age: Equatable, Sendable {
        public var stale: AttentionAge.Stale
        public var chip: String
        public var why: String?
    }

    public var age: Age? {
        guard isOpen, let facts else { return nil }
        let said = facts.thread?.map(\.message.at).max()
        let since = max(facts.openedAt, said ?? facts.openedAt)
        // Nobody on it: no conversation to go to, and no role.
        let nobody = facts.route?.kind == ItemRoute.State.none && facts.session == nil
        let card = AttentionCard(id: row.id, source: .interaction, dedupKey: row.id, audience: nobody ? .pool : .person("you", reason: "asked"), activityAt: since)
        let days = Int(here.now.timeIntervalSince(since) / 86_400)
        switch AttentionAge.stale(card, since: since, now: here.now) {
        case .unowned?: return Age(stale: .unowned, chip: "Nobody on it for \(days) days", why: "Nobody took it in 7 days, so it came to you.")
        case .aged?: return Age(stale: .aged, chip: "Nothing for \(days) days", why: "Nothing has happened on it for \(days) days. It stays until you close it.")
        default: return nil
        }
    }
}
