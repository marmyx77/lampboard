import Foundation
import LampBoardCore

/// The older ordinary confirmations the person is not shown (A-A23, D364): of one asker in a
/// project, to one addressee, the newest only; a settled newer one hides the older, a cancelled
/// or failed one does not. A request carries no work item of its own here: the asker is the role
/// that wrote it, on one subject; one written `parallel` is never folded.
enum AttentionRequests {

    static let governed = ["toolAction", "secretProposal", "connectionAuthorization"]

    static func older(_ paths: LampDPaths, state: RegistroState) -> Set<String> {
        guard Store.exists(paths), let store = try? Store.open(paths),
              let rows = try? store.read({ try $0.all(Engine.Request.self, where: "kind = ?", [.text(Engine.RequestKind.requestConfirmation.rawValue)]) }) else { return [] }
        func request(_ row: Engine.Request) -> RequestCollapse.Request {
            let asked = RequestDesk.request(row)
            // One asker in a project on one subject, as a newer request takes an older's place (A-I12);
            // one written `parallel` stands beside the others, so it is its own.
            let asker = "\(row.project)/\(state[row.item]?.item.author ?? "?")/\(asked?.subject ?? "")"
            var r = RequestCollapse.Request(id: row.item, item: asked?.parallel == true ? "parallel:" + row.item : asker, kind: row.kind, createdAt: row.createdAt)
            r.addressee = row.addressee
            if case .object(let fields)? = asked?.json {
                r.governed = governed.contains { key in fields[key].map { if case .null = $0 { return false }; return true } ?? false }
                r.quality = fields["qualityReview"].map { if case .object = $0 { return true }; return false } ?? false
            }
            return r
        }
        let pending = rows.filter { $0.state == .pending }.map(request)
        let settled = RequestCollapse.newestSettled(rows.filter { $0.state != .pending }.map { (request($0), $0.state) })
        let shown = Set(RequestCollapse.pending(pending, settled: settled).map(\.id))
        return Set(pending.map(\.id)).subtracting(shown)
    }
}
