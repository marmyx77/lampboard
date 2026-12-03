// Follows Paperclip (github.com/paperclipai/paperclip) at dadbc495:
// server/src/services/stalled-review-decisions.ts, `stalledReviewDecisionService.decide`, with the
// review state of a work product (packages/shared/src/types/work-product.ts). MIT, Copyright (c)
// 2025 Paperclip AI. Changed: the person's word is on the piece of work and on what it made at
// once; changes wake its role with the note; changes and a send-back leave the work in progress,
// its role's, as the execution policy's changes do (issue-execution-policy.ts). See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// The person's word on work handed over to be looked at (A-A18) and on what it made (A-W02):
/// approved, changes asked with a note, or sent back. One write: the work, its products, the
/// note, and the wake of its role.
public struct ReviewVerdict {
    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    public enum Action: String, Sendable, CaseIterable { case approve, changes, back }

    public struct Refused: Error, Equatable, CustomStringConvertible { public let description: String }

    /// - Parameter by: the person's device, or `you` from their terminal.
    /// - Returns: what was done, in a line.
    // theirs: server/src/services/stalled-review-decisions.ts#stalledReviewDecisionService.decide at dadbc495
    @discardableResult
    public func decide(_ item: String, _ action: Action, note: String?, by: String, now: Date) throws -> String {
        let note = note?.trimmed.nilIfEmpty
        if action == .changes, note == nil { throw Refused(description: "say what to change: a request for changes has a note") }
        guard let entry = RegistroStore(paths: paths).state()[item] else { throw Refused(description: "no such item: \(item)") }
        guard Store.exists(paths) else { throw Refused(description: "\(item) has nothing waiting for a look") }
        let store = try Store.open(paths)
        // Its one request asks the person: the verdict is the answer to it (A-I27). Then what it left in review takes the verdict.
        var answered: String?
        if let asked = try store.read({ try Self.persons(item, $0) }) {
            let words = try answer(asked, action, note: note, by: by, now: now)
            answered = words
            let state = try store.read { try $0.get(Engine.Work.self, item)?.state }
            if state != .inReview { return words + (state.map { "; \(item) is \($0.rawValue)" } ?? "") }
        }
        let said = try store.write { tx -> String in
            let work = try tx.get(Engine.Work.self, item)
            let products = try tx.all(Engine.Product.self, where: "item = ?", [.text(item)], order: "createdAt, id")
            let event: ProductState.Event = action == .approve ? .approve : .askChanges
            let looked = products.filter { [.readyForReview, .changesRequested, .approved].contains($0.state) && ProductState.moves[event]?[$0.state] != nil }
            if let work {
                guard work.state == .inReview else { throw Refused(description: "\(item) is \(work.state.rawValue), not in review: nothing was done") }
                // Looked after elsewhere, it is answered there: only a stalled review takes a verdict here (A-A18).
                // theirs: server/src/services/stalled-review-decisions.ts#stalledReviewDecisionService.decide (reviewAttention.state !== "stalled") at dadbc495
                if answered == nil, let found = try ReviewPath.of(tx, item: item, now: now) { throw Refused(description: "\(item) is looked after already: \(found.words). Nothing was done.") }
                // Its own rule, read in this write (A-I27).
                if let why = WorkReviewRule.refusal(.person, try WorkReviewDesk.standing(tx, item)) { throw Refused(description: "\(why) (\(WorkReviewRule.code))") }
            } else if looked.isEmpty {
                throw Refused(description: "\(item) has no work in review and nothing it made waits for a look")
            }
            var done: [String] = []
            // Changes, or sent back: it stays in progress, its role's, and the run woken for it has it in hand (CheckoutDesk.claimed).
            // theirs: server/src/services/issue-execution-policy.ts (changes requested: patch.status = "in_progress", patchForPrincipal(returnAssignee)) at dadbc495
            let returns = action == .approve ? nil : work?.role ?? entry.item.owner.role
            if let work {
                let event: WorkState.Event = action == .approve ? .finish : returns == nil ? .release : .checkout
                let outcome = try tx.move(Engine.Work.self, item, seen: .inReview, version: work.version, event: event, by: "review") {
                    guard event == .checkout else { return }
                    $0.role = returns
                    $0.run = nil
                    $0.lockedAt = nil
                }
                // Refused by what it needs (a review the person must give, A-I41): said as it is, never as a race.
                if case .refused(_, let why) = outcome {
                    // The review the person must give, said in their words: each thing by its name, and what they can do (J4).
                    if let review = try RequiredReviewDesk.requirement(item, tx) {
                        let missing = try RequiredReviewDesk.missing(item, review, tx, TargetReader())
                        if !missing.isEmpty { throw Refused(description: RequiredReview.personWords(missing)) }
                    }
                    throw Refused(description: "«\(entry.item.title)» is not done: \(why.trimmingCharacters(in: CharacterSet(charactersIn: ". ")))." + " Nothing was changed.")
                }
                guard let moved = outcome.won else { throw Refused(description: "\(item) was moved a moment ago: look again") }
                if moved.state == .done { try CheckoutDesk.done(tx, item) }
                done.append("\(item) is \(moved.state.rawValue)")
            }
            for product in looked {
                guard case .moved = try tx.move(Engine.Product.self, product.id, seen: product.state, version: product.version, event: event, by: "review") else { continue }
                done.append("\(product.id) is \(ProductState.moves[event]![product.state]!.rawValue)")
            }
            // The note is the person's word on the item; the wake carries where it is, never its text.
            let message = "m-" + UUID().uuidString.lowercased()
            if let note {
                try tx.post(RegistroEvent(at: now, .said(item: item, message: ItemMessage(id: message, by: "you", text: note, at: now, device: by, what: nil), back: nil)))
            }
            if action == .approve, entry.isOpen { try tx.post(RegistroEvent(at: now, .closed(item: item, reason: .done, by: by))) }
            if action != .approve, let role = work?.role ?? entry.item.owner.role {
                let text = action == .changes ? "The person asked for changes on \(item): their note is on it (lampd item show --item \(item))."
                    : "The person sent \(item) back to you: go on with it."
                var payload: [String: Engine.JSON] = ["text": .string(text), "action": .string(action.rawValue)]
                if note != nil { payload["message"] = .string(message) }
                let wake = WakeDesk.make(.init(project: entry.item.owner.project, role: role), .changesRequested, source: .onDemand, item: item,
                                         payload: .object(payload), by: .person, by, key: "review:\(item):\(action.rawValue):\(Int(now.timeIntervalSince1970 * 1000))", at: tx.at)
                try WakeDesk.request(tx, wake)
                done.append("\(role) is woken")
            }
            return done.joined(separator: "; ")
        }
        _ = try? store.flush([.registro])
        return ([answered].compactMap { $0 } + [said]).joined(separator: "; ")
    }

    // theirs: server/src/services/issue-thread-interactions.ts#rejectRequestConfirmation, #acceptRequestConfirmation at dadbc495
    /// The one request pending on this work, a confirmation the person is asked; nil when there is none,
    /// or more than one, or it asks somebody else: those are answered where they are.
    static func persons(_ item: String, _ tx: StoreTransaction) throws -> Engine.Request? {
        let pending = try tx.all(Engine.Request.self, where: "state = 'pending'", order: "createdAt, item").filter { try RequestWakes.work(of: $0, tx)?.item == item }
        guard pending.count == 1, let row = pending.first, row.addressee == nil, row.kind == .requestConfirmation,
              try tx.get(Engine.Work.self, item)?.state == .inReview else { return nil }
        return row
    }

    /// The verdict said as the answer to that request: a yes for approve, a no with the note for the rest.
    private func answer(_ row: Engine.Request, _ action: Action, note: String?, by: String, now: Date) throws -> String {
        let reason = note ?? "Sent back to you: go on with it."
        let response: Engine.JSON = action == .approve ? .object(["decision": .string("accept")]) : .object(["decision": .string("reject"), "reason": .string(reason)])
        switch try RequestDesk(paths: paths).respond(row.item, response, device: by, now: now) {
        case .taken: return "\(row.item) is \(action == .approve ? "accepted" : "rejected")"
        case .already: throw Refused(description: "\(row.item) was answered a moment ago: look again")
        case .refused(let why): throw Refused(description: "\(row.item) is not answered: \(why). Nothing was done.")
        }
    }
}
