import Foundation
import LampBoardCore

/// `lampd inbox --counts` (A-A34): what a badge needs, with no item's words in it.
public enum InboxCountsCommand {
    public static func run(paths: LampDPaths, json: Bool, now: Date = Date()) -> (text: String, code: Int32) {
        var notRead: [String] = []
        let state = RegistroStore(paths: paths).state()
        let beat = (try? FileManager.default.attributesOfItem(atPath: paths.rowsFile)[.modificationDate]) as? Date
        if beat == nil { notRead.append("the sessions") }
        if Store.exists(paths), EngineHealth.refusal(paths) != nil { notRead.append("the engine") }
        let inbox = ItemReach.inbox(paths: paths, state: state, now: now, heartbeat: beat)
        let counts = InboxCounts.of(inbox, state: state, notRead: notRead)
        guard json else { return (counts.line, 0) }
        let data = (try? JSONEncoder.sorted.encode(counts)) ?? Data("{}".utf8)
        return (String(decoding: data, as: UTF8.self), 0)
    }
}

extension JSONEncoder {
    static var sorted: JSONEncoder { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; return e }
}
