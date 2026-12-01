// The stranded reconcile's classes ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/recovery/service.ts at dadbc495 (`classifyContinuationFailure`, the
// stranded continuation's bounds). MIT, Copyright (c) 2025 Paperclip AI. Changed: the bounds
// are counted on lampd's own claims of the item in the hour; the notice is a card for the
// person. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// Work left with no path after a run that did not end well is taken up by the class of that
/// end (E-R20): what no try helps is the person's at once, with its notice; a passing fault three
/// times at most, a minute apart and twice that each time; anything else once; a deliberate wait
/// on the repair ladder. A run that showed progress a moment ago is left a while.
extension RecoveryDesk {

    enum Stranded: Equatable { case go, wait(Date), block(String, attempts: Int) }

    static let progressGrace: TimeInterval = 15 * 60

    // theirs: server/src/services/recovery/service.ts#classifyContinuationFailure at dadbc495
    static func stranded(_ tx: StoreTransaction, run id: String, project: String, item: String) throws -> Stranded {
        guard let run = try tx.get(Engine.Run.self, id), run.state != .succeeded else { return .go }
        // Recent visible progress: given its while before it is called stranded.
        if let ended = run.endedAt, tx.at.timeIntervalSince(ended) < progressGrace,
           try !tx.query("SELECT 1 FROM runEvents WHERE run = ? AND kind = ? LIMIT 1", [.text(id), .text(StoreTransaction.progressKind)]).isEmpty {
            return .wait(ended.addingTimeInterval(progressGrace))
        }
        let kind = ContinuationClass.of(run.errorCode, category: run.failure?.category)
        let spent = try attempts(tx, project: project, item: item)
        let words = run.failure?.detail ?? run.detail ?? run.errorCode ?? run.state.rawValue
        switch kind {
        case .never: return .block("its last run ended in a way no new try changes: \(words)", attempts: spent)
        case .transient, .plain, .deliberateWait:
            if spent >= kind.attempts { return .block("taken up \(spent) time\(spent == 1 ? "" : "s") and it stops the same way: \(words)", attempts: spent) }
            guard spent > 0, kind.base > 0 else { return .go }
            let last = try tx.query("SELECT max(at) AS at FROM recoveryClaims WHERE project = ? AND item = ?", [.text(project), .text(item)]).first?["at"]?.text.flatMap(EngineRowCodec.date)
            let delay = kind == .deliberateWait ? (DispositionRepair.timing(spent + 1, fingerprint: "\(item):\(id)")?.delay ?? kind.base) : kind.base * pow(2, Double(spent - 1))
            if let last, last.addingTimeInterval(delay) > tx.at { return .wait(last.addingTimeInterval(delay)) }
            return .go
        }
    }

    /// The notice: one card for the person, and the record that it is theirs now, once a run.
    static func strandedNotice(_ tx: StoreTransaction, project: String, role: String, item: String, run: String, why: String, attempts: Int) throws {
        let fingerprint = "stranded:\(run)"
        guard try actions(tx, "project = ? AND item = ? AND fingerprint = ?", [.text(project), .text(item), .text(fingerprint)]).isEmpty else { return }
        let title = item
        var card = RegistroItem(id: "stranded-\(item)-\(Int(tx.at.timeIntervalSince1970))", kind: .problem, title: "\(role)'s work stopped: \(title)",
                                detail: "\(item) has nobody to take it on: \(why). lampd will not take it up again by itself; lampd work assign, or lampd task resume, when it can go on.",
                                owner: ItemOwner(project: project, role: role), account: "", author: "lampd",
                                source: ItemSource(text: why, via: ItemSource.executor), createdAt: tx.at, identityKey: "executor:stranded:\(project)/\(item)")
        card.edition = 1
        card.related = [item]
        try tx.post(RegistroEvent(at: tx.at, .created(card)))
        var action = RecoveryAction(id: "ra-" + UUID().uuidString.lowercased(), project: project, item: item, role: role, cause: .continuationFailed, fingerprint: fingerprint,
                                    owner: .person, nextAction: "the person says how it goes on", maxAttempts: max(1, attempts), run: run, offersRetry: true, at: tx.at)
        action.attempts = max(1, attempts)
        action.card = card.id
        try upsert(tx, action)
    }
}
