import Foundation
import LampBoardCore

/// The person's verdict on work in review, by every road — the Mac's link, the phone's `v1` and its
/// `lampd item approve|request-changes|send-back`, as `lampd work verdict` takes it (A-A18, A-W02).
extension ItemDesk {

    static let reviewVerbs: [RegistroAction.Verb: ReviewVerdict.Action] = [.approve: .approve, .requestChanges: .changes, .sendBack: .back]

    /// Given and written in the desk's own step: of two devices, one is first and the other is told.
    /// - Returns: why it was not taken; nil when it was.
    func review(_ action: RegistroAction, device: String, now: Date) throws -> ItemRefusal? {
        func no(_ code: ItemRefusal.Code, _ why: String) -> ItemRefusal { ItemRefusal(item: action.item, why: why, code: code) }
        if let problem = action.problem { return no(.invalid, problem) }
        guard let verdict = Self.reviewVerbs[action.verb] else { return no(.invalid, "not a verdict") }
        if let why = PersonOnly.refusal(caller(), to: "give a verdict on work in review") { return no(.invalid, why) }
        guard RegistroStore(paths: paths).state()[action.item] != nil else { return no(.notFound, "no such item: \(action.item)") }
        let store = RegistroStore(paths: paths)
        try LampDPaths.makeDirectory((store.path as NSString).deletingLastPathComponent)
        return try FileLock.with(store.path + ".desk.lock") { () -> ItemRefusal? in
            do {
                try ReviewVerdict(paths: paths).decide(action.item, verdict, note: action.text, by: device, now: now)
                return nil
            } catch let refused as ReviewVerdict.Refused {
                return no(.invalid, refused.description)
            }
        }
    }
}

/// What the store says of each item's work and of what it made, for the Inbox's rows (docs/10 `review`).
enum ReviewFacts {

    /// By item; empty when the store is not there or cannot be read, which says nothing of any item.
    static func read(_ paths: LampDPaths, now: Date = Date()) -> [String: ItemReview] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [:] }
        let state = RegistroStore(paths: paths).state()
        let read = try? store.read { tx -> [String: ItemReview] in
            var work: [String: Engine.Work] = [:]
            for row in try tx.all(Engine.Work.self) { work[row.item] = row }
            var made: [String: [Engine.Product]] = [:]
            for row in try tx.all(Engine.Product.self, order: "createdAt, id") { made[row.item, default: []].append(row) }
            // Whose run made each, for «Made»'s agent filter (A-W11).
            var roles: [String: String] = [:]
            for row in try tx.query("SELECT id, role FROM runs WHERE role IS NOT NULL AND id IN (SELECT run FROM products WHERE run IS NOT NULL)") {
                if let id = row["id"]?.text, let role = row["role"]?.text { roles[id] = role }
            }
            // What the person starred on «Made» (A-W11).
            let stars = try MadeStars.all(tx)
            let cards = try MadeStars.cards(tx)
            var out: [String: ItemReview] = [:]
            for item in Set(work.keys).union(made.keys) {
                guard var review = try ReviewPath.review(tx, work[item], products: made[item] ?? [], now: now) else { continue }
                let runs = Dictionary((made[item] ?? []).map { ($0.id, $0.run) }, uniquingKeysWith: { a, _ in a })
                for i in review.products.indices { review.products[i].by = runs[review.products[i].id].flatMap { $0 }.flatMap { roles[$0] } }
                review.starredAt = stars[item]
                // The person's word it comes from, through the work it is part of (J4).
                review.fromYou = PersonsYes.origin(tx, item, state: state)
                for i in review.products.indices { review.products[i].starredAt = cards[review.products[i].id] }
                out[item] = review
            }
            return out
        }
        return read ?? [:]
    }
}
