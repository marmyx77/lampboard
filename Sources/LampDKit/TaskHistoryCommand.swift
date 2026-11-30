import Foundation
import LampBoardCore

/// `lampd task history [--before <at>,<run>] [--json]` (A-A30): the runs that went wrong.
public enum TaskHistoryCommand {
    public static func run(paths: LampDPaths, before: String?, json: Bool) -> (text: String, code: Int32) {
        var cursor: RunHistory.Cursor?
        if let before {
            let parts = before.split(separator: ",", maxSplits: 1).map(String.init)
            guard parts.count == 2, let at = EngineRowCodec.date(parts[0]) else { return ("--before is <moment>,<run>, as a page's last line says it", 64) }
            cursor = .init(at: at, id: parts[1])
        }
        guard Store.exists(paths), let store = try? Store.open(paths) else { return (json ? "{\"lines\":[]}" : "no run", 0) }
        let (runs, tasks) = ((try? store.read { tx -> ([RunHistory.Run], [String: String]) in
            let runs = try tx.all(Engine.Run.self, order: "createdAt DESC LIMIT \(InboxCounts.runsMost * 10)").map {
                RunHistory.Run(id: $0.id, task: $0.execution, state: $0.state, errorFamily: $0.errorFamily, errorCode: $0.errorCode, at: $0.endedAt ?? $0.updatedAt)
            }
            var tasks: [String: String] = [:]
            for row in try tx.all(Engine.Execution.self) where row.status == "done" { tasks[row.id] = "done" }
            return (runs, tasks)
        }) ?? ([], [:]))
        let page = RunHistory.page(runs, tasks: tasks, before: cursor)
        let next = page.next.map { "\(EngineRowCodec.stamp($0.at)),\($0.id)" }
        if json {
            let lines: [[String: String]] = page.lines.map { ["run": $0.run, "task": $0.task, "at": EngineRowCodec.stamp($0.at), "reason": $0.reason, "outcome": $0.outcome] }
            let object: [String: Any] = ["lines": lines, "next": next as Any? ?? NSNull()]
            let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
            return (String(decoding: data, as: UTF8.self), 0)
        }
        let text = page.lines.map { "\(EngineRowCodec.stamp($0.at))  \($0.run)  \($0.reason)  \($0.outcome)" }
        return ((text.isEmpty ? ["nothing went wrong"] : text).joined(separator: "\n") + (next.map { "\nmore: lampd task history --before \($0)" } ?? ""), 0)
    }
}
