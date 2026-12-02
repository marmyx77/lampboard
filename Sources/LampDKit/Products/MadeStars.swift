// Follows Paperclip (github.com/paperclipai/paperclip) at dadbc495: the starred documents of
// server/src/services/company-artifacts.ts, kept per viewer and read back by when they were
// starred. MIT, Copyright (c) 2025 Paperclip AI. Changed: one person stars, and what is starred is
// an item's group on «Made», in the engine's store. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// What the person starred on «Made» (A-W11): a row of `madeStars` an item, with when; of
/// `productStars` one card of it (m3).
public enum MadeStars {

    // theirs: server/src/services/company-artifacts.ts#companyArtifactsService (starred documents) at dadbc495
    /// Starred, or with `on` false unstarred. Starring again keeps the first time.
    static func set(_ tx: StoreTransaction, item: String, on: Bool) throws {
        if on {
            try tx.query("INSERT INTO madeStars (item, at) VALUES (?, ?) ON CONFLICT (item) DO NOTHING", [.text(item), .text(EngineRowCodec.stamp(tx.at))])
        } else {
            try tx.query("DELETE FROM madeStars WHERE item = ?", [.text(item)])
        }
    }

    /// One card starred, or with `on` false unstarred; again keeps the first time (m3).
    static func set(_ tx: StoreTransaction, product: String, item: String, on: Bool) throws {
        if on {
            try tx.query("INSERT INTO productStars (product, item, at) VALUES (?, ?, ?) ON CONFLICT (product) DO NOTHING",
                         [.text(product), .text(item), .text(EngineRowCodec.stamp(tx.at))])
        } else {
            try tx.query("DELETE FROM productStars WHERE product = ?", [.text(product)])
        }
    }

    /// By product, with when.
    static func cards(_ tx: StoreTransaction) throws -> [String: Date] {
        var out: [String: Date] = [:]
        for row in try tx.query("SELECT product, at FROM productStars") {
            if let product = row["product"]?.text, let at = row["at"]?.text.flatMap(EngineRowCodec.date) { out[product] = at }
        }
        return out
    }

    /// By item, with when.
    static func all(_ tx: StoreTransaction) throws -> [String: Date] {
        var out: [String: Date] = [:]
        for row in try tx.query("SELECT item, at FROM madeStars") {
            if let item = row["item"]?.text, let at = row["at"]?.text.flatMap(EngineRowCodec.date) { out[item] = at }
        }
        return out
    }
}

/// The person's star, by every road: the Mac's link, the phone's words, `lampd item product star`.
extension ItemDesk {

    /// Written in the store: the person's alone, on an item this machine keeps.
    /// - Returns: why it was not taken; nil when it was.
    func star(_ action: RegistroAction, now: Date) throws -> ItemRefusal? {
        func no(_ code: ItemRefusal.Code, _ why: String) -> ItemRefusal { ItemRefusal(item: action.item, why: why, code: code) }
        if let problem = action.problem { return no(.invalid, problem) }
        // theirs: server/src/services/company-artifacts.ts#companyArtifactsService (a starred view is a user's, never an agent's) at dadbc495
        if let why = PersonOnly.refusal(caller(), to: "star what was made") { return no(.invalid, why) }
        guard RegistroStore(paths: paths).state()[action.item] != nil else { return no(.notFound, "no such item: \(action.item)") }
        let store = try Store.open(paths, now: { now })
        // A card of the item, named by `option`: starred alone (m3); none, the item whole.
        if let product = action.option {
            let mine = try store.read { tx in try tx.query("SELECT 1 FROM products WHERE id = ? AND item = ?", [.text(product), .text(action.item)]) }
            guard !mine.isEmpty else { return no(.notFound, "no such product on \(action.item): \(product)") }
            try store.write { try MadeStars.set($0, product: product, item: action.item, on: action.on ?? true) }
            return nil
        }
        try store.write { try MadeStars.set($0, item: action.item, on: action.on ?? true) }
        return nil
    }
}
