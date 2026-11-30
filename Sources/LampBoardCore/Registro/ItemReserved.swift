import Foundation

/// The items only `lampd` writes: a cap's card, its question of a run nobody can prove. Its identity is its own id, under a
/// prefix nobody else may use, and a card is written once: said again, on any road,
/// it changes nothing.
public enum ItemReserved {
    public static let prefix = "lampd:card:"
    static let idPrefixes = ["budget-", "recovery-"]

    public static func key(_ id: String) -> String { prefix + id }

    /// `budget-` or `recovery-`, and a UUID.
    public static func isCard(_ id: String) -> Bool {
        idPrefixes.contains { id.hasPrefix($0) && UUID(uuidString: String(id.dropFirst($0.count))) != nil }
    }

    /// Why an agent's writing is refused, or nil.
    public static func refusal(_ item: RegistroItem) -> String? { refusal(id: item.id, identity: item.identityKey, idempotency: item.idempotencyKey) }

    public static func refusal(id: String?, identity: String?, idempotency: String? = nil) -> String? {
        if let id, isCard(id) { return "\(id) is a card of lampd's own: nobody else writes it" }
        for key in [identity, idempotency] where key?.hasPrefix(prefix) == true { return "\(key ?? "") is an identity of lampd's own: nobody else writes it" }
        return nil
    }

    /// Whether the fold takes it: of a reserved identity, the first writing of its own card and no other.
    static func admits(_ item: RegistroItem, known: Bool) -> Bool {
        let reserved = item.identityKey?.hasPrefix(prefix) == true
        if isCard(item.id) || reserved { return !known && item.identityKey == key(item.id) && isCard(item.id) && item.author == "lampd" }
        return item.idempotencyKey?.hasPrefix(prefix) != true
    }
}
