// The watchdog's scope ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/task-watchdog-scope.ts at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: lampd's verbs and their items; the run is a watchdog's by the wake it read. See
// Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A watchdog's run acts inside the work it watches, and nowhere else (A-M13): enforced at the
/// command, whatever its prompt says. Reading is anyone's; a write names items of that work.
public enum WatchdogScope {

    /// What a run may read anywhere it may read at all.
    static let reads: Set<[String]> = [["item", "show"], ["item", "list"], ["item", "stats"], ["work", "show"], ["work", "list"], ["item", "bug"]]
    /// The options that name an item a command acts on.
    static let names = ["item", "on", "cause", "with", "parent", "into", "from"]

    /// The work a run watches, when the wake it read is a watchdog's; nil for any other run.
    public static func watched(run: String?, paths: LampDPaths) -> String? {
        guard let run, Store.exists(paths), let store = try? Store.open(paths) else { return nil }
        return ((try? store.read { tx in
            try tx.all(Engine.Wake.self, where: "run = ? AND reason = ?", [.text(run), .text(WakeReason.watchdogReview.rawValue)]).first?.item
        }) ?? nil)
    }

    /// Why a watchdog's run may not do this, or nil.
    // theirs: server/src/services/task-watchdog-scope.ts#assertTaskWatchdogScope at dadbc495
    public static func refusal(_ arguments: [String], run: String?, paths: LampDPaths) -> String? {
        guard let root = watched(run: run, paths: paths), let (verb, rest) = LampDArguments.find(arguments) else { return nil }
        if reads.contains(verb.path) { return nil }
        var named: [String] = []
        for (i, word) in rest.enumerated() where word.hasPrefix("--") && names.contains(String(word.dropFirst(2))) && i + 1 < rest.count { named.append(rest[i + 1]) }
        guard !named.isEmpty, let store = try? Store.open(paths) else { return nil }
        let tree = ((try? store.read { tx in try subtree(tx, root) }) ?? nil) ?? [root]
        let watched = Set(((try? store.read { try WatchdogDesk.all($0) }) ?? []).map(\.item)).subtracting([root])
        for id in named {
            if watched.contains(id) { return "\(id) is another watchdog's work: a watchdog acts on the work it watches alone" }
            if !tree.contains(id) { return "\(id) is not part of \(root), the work this watchdog watches: it acts inside it alone (a product bug goes with lampd item bug)" }
        }
        return nil
    }

    /// The work and all its parts, down its links, a hundred deep at most.
    static func subtree(_ tx: StoreTransaction, _ root: String) throws -> Set<String> {
        var out: Set<String> = [root], next = [root], depth = 0
        while !next.isEmpty, depth < StopClassifier.maxDepth {
            depth += 1
            var found: [String] = []
            for one in next {
                found += try tx.query("SELECT item FROM workLinks WHERE other = ? AND kind = 'child_of'", [.text(one)]).compactMap { $0["item"]?.text }
            }
            next = found.filter { out.insert($0).inserted }
        }
        return out
    }
}
