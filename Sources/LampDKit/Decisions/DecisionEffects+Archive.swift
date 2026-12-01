// Follows Paperclip's server/src/services/decisions.ts at dadbc495 (`executeDecisionEffects`, the
// attention_archive_proposal branch) and decision-retention.ts (`archiveReviewedManifest`). MIT,
// Copyright (c) 2025 Paperclip AI. Changed: the person may leave out cards that were proposed, and
// only those; a card put away is the person's yes on the agent's proposal. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

extension DecisionEffects {

    // theirs: server/src/services/decision-retention.ts#archiveReviewedManifest at dadbc495
    /// Every card the person kept ticked, each exactly as it was proposed, in one write; when one
    /// of the set moved, none, and it says which. What was left out stays where it is.
    func archive(_ effect: DecisionEffect, _ shots: [String: ItemSnapshot], _ tx: StoreTransaction) throws -> EffectOutcome {
        let offered = effect.cards.map(\.item)
        let left = (DecisionDesk.values(decision.inputs)[InboxTidy.leftOut] ?? "").split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty }
        do { _ = try InboxGarden.accepted(left, offered: offered) } catch let no as InboxGarden.NotOffered {
            return .failed(InboxTidy.Denial.notOffered.rawValue, ["message": .string("\(InboxTidy.Denial.notOffered.line) \(no.why)")])
        }
        var moved: [String] = []
        for card in effect.cards {
            guard let entry = state[card.item], let signed = shots[card.item], signed.print != nil else { moved.append(card.item); continue }
            let current = ItemSnapshot(entry, work: try tx.get(Engine.Work.self, card.item), pinned: true)
            if current.moved(from: signed) || InboxTidy.refusal(card: entry) != nil { moved.append(card.item) }
        }
        if !moved.isEmpty {
            let names = moved.map { id in state[id].map { "«\($0.item.title)» (\(id))" } ?? id }
            return .failed(InboxTidy.Denial.stale.rawValue, ["message": .string("\(InboxTidy.Denial.stale.line) Changed since: \(names.joined(separator: ", ")). Propose again on how they are now."),
                                                             "moved": .array(moved.map(Engine.JSON.string))])
        }
        let chosen = effect.cards.filter { !left.contains($0.item) }
        let proposer = decision.role.map { "\(decision.project)/\($0)" } ?? "a conversation of \(decision.project)"
        for card in chosen {
            try tx.post(RegistroEvent(at: now, .tidied(item: card.item, by: decision.decidedBy ?? "lampd", run: decision.run, why: card.reason, how: ItemArchive.proposal + proposer)))
        }
        var result: [String: Engine.JSON] = ["archived": .array(chosen.map { .string($0.item) }),
                                             "note": .string("\(chosen.count) put away" + (left.isEmpty ? "" : ", \(left.count) left out by the person"))]
        if !left.isEmpty { result["leftOut"] = .array(left.map(Engine.JSON.string)) }
        return .done(result)
    }
}
