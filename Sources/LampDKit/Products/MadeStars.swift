// Follows Paperclip (github.com/paperclipai/paperclip) at dadbc495: the starred documents of
// server/src/services/company-artifacts.ts, kept per viewer and read back by when they were
// starred. MIT, Copyright (c) 2025 Paperclip AI. Changed: one person stars, and what is starred is
// an item's group on «Made», in the engine's store. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// What the person starred on «Made» (A-W11): a row of `madeStars` an item, with when.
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
        try store.write { try MadeStars.set($0, item: action.item, on: action.on ?? true) }
        return nil
    }
}
