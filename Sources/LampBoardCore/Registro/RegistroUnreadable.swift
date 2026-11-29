import Foundation

/// A line of the Registro that this `lampd` cannot read — damaged, or written by
/// a newer one — is not an item gone in silence (A-I35): an item it would have
/// made is listed, with nothing in it that could run or be answered to anybody.
public enum RegistroUnreadable {

    /// The problem's key: one for the machine.
    public static let key = "registro:unreadable"

    /// What stands for a line that says it makes an item, or nil.
    /// - Parameter line: the line's bytes, as they are.
    public static func event(_ line: Data) -> RegistroEvent? {
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let event = object["event"] as? [String: Any],
              let change = event["change"] as? [String: Any],
              let created = change["created"] as? [String: Any],
              let raw = (created["_0"] ?? created["item"]) as? [String: Any],
              let id = raw["id"] as? String, !id.isEmpty, id.count <= 200 else { return nil }
        let at = date(event["at"]) ?? date(raw["createdAt"]) ?? Date(timeIntervalSince1970: 0)
        let owner = raw["owner"] as? [String: Any]
        let title = (raw["title"] as? String).map(Untrusted.line).flatMap { $0.isEmpty ? nil : $0 }
        var item = RegistroItem(
            id: id, kind: .question, title: "Cannot be read: " + String((title ?? id).prefix(200)),
            detail: "Its line in the Registro cannot be read by this lampd. It is kept as it was written; nothing of it runs, and an answer here reaches nobody.",
            owner: ItemOwner(project: owner?["project"] as? String ?? "?"), account: raw["account"] as? String ?? "default", author: "lampd",
            source: ItemSource(text: "a line that cannot be read", via: unreadable), createdAt: at)
        // The person's: no agent, no default, no deadline.
        item.gesture = true
        return RegistroEvent(at: at, .created(item))
    }

    public static let unreadable = "unreadable"

    private static func date(_ value: Any?) -> Date? { (value as? String).flatMap { ISO8601DateFormatter().date(from: $0) } }

    /// The problem the lines make, or nil for none; `probe` says whether one that
    /// is open is still so.
    /// - Parameter newer: of the lines, those a newer `lampd` wrote.
    public static func events(skipped: Int, newer: Int, state: RegistroState, now: Date) -> [RegistroEvent] {
        let open = state.all.first { $0.isOpen && $0.item.identityKey == key }
        guard skipped > 0 else { return open == nil ? [] : [RegistroEvent(at: now, .probe(identityKey: key, ok: true))] }
        // The number is in the title: a problem told again has its latest title, and its first detail.
        let lines = "\(skipped) line\(skipped == 1 ? "" : "s") of the Registro"
        let title = newer == skipped ? lines + " written by a newer lampd" : lines + " cannot be read" + (newer > 0 ? ", \(newer) of a newer lampd" : "")
        let detail = "They are kept as they are. An item one of them makes is listed as «Cannot be read»; what one says of another item is not seen."
        // The same number is the same problem: looked at again, said once.
        if let open, open.asked.question == ItemAsked.words(title) {
            return [RegistroEvent(at: now, .probe(identityKey: key, ok: false))]
        }
        var item = RegistroItem(
            id: "registro-unreadable-\(Int(now.timeIntervalSince1970))", kind: .problem, title: title, detail: detail,
            owner: ItemOwner(project: "lampd"), account: "default", author: "lampd", source: ItemSource(text: detail, via: "registro"),
            createdAt: now, identityKey: key, probeEvery: 10 * 60)
        item.edition = 1
        return [RegistroEvent(at: now, .created(item))]
    }
}
