import Foundation
import LampBoardCore

/// A role that is not woken because the person did not let it be run by that (D262): one item,
/// theirs, until they say.
extension TeamWaker {
    static func grantKey(_ project: String, _ role: String) -> String { "executor:agent:\(project)/\(role)" }

    static func notAllowed(paths: LampDPaths, project: String, role: String, why: String, now: Date) {
        let key = grantKey(project, role), store = RegistroStore(paths: paths)
        guard !store.state().all.contains(where: { $0.isOpen && $0.item.identityKey == key && $0.item.detail == why }) else { return }
        var item = RegistroItem(id: "agent-\(project)-\(role)-\(Int(now.timeIntervalSince1970))", kind: .onlyYou,
                                title: "\(role) of \(project) is not woken: look at what would run it", detail: why,
                                owner: ItemOwner(project: project), account: "default", author: "lampd",
                                source: ItemSource(text: why, via: "executor"), createdAt: now, identityKey: key, gesture: true)
        item.step = "lampd agents allow --project \(project) --role \(role)"
        item.edition = 1
        try? store.append([RegistroEvent(at: now, .created(item))])
    }

    /// The person let it: what was asked of them is done.
    static func allowed(paths: LampDPaths, project: String, role: String, now: Date) {
        let store = RegistroStore(paths: paths), key = grantKey(project, role)
        let open = store.state().all.filter { $0.isOpen && $0.item.identityKey == key }
        if !open.isEmpty { try? store.append(open.map { RegistroEvent(at: now, .closed(item: $0.item.id, reason: .resolved, by: "you")) }) }
    }
}
