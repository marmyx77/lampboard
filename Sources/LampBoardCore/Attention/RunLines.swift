import Foundation

/// Done › Runs (A-A30): the runs that went wrong, as rows a page of Done carries, so that the
/// apps read them by the road every other page of Done takes. What each says is `RunHistory`'s.
public enum RunLines {

    /// The view of `DoneQuery` that asks for them.
    public static let view = "runs"

    /// What a machine says it takes, in `payload.can`.
    public static let word = "runs"

    /// - Parameters:
    ///   - titles: each task's title, by its id.
    ///   - projects: each task's project, by its id.
    public static func page(_ runs: [RunHistory.Run], tasks: [String: String], titles: [String: String], projects: [String: String],
                            query: DoneQuery) -> DonePage {
        let before = query.before.flatMap(DonePage.cursor).map { RunHistory.Cursor(at: Date(timeIntervalSince1970: $0.at), id: $0.id) }
        let page = RunHistory.page(runs, tasks: tasks, before: before, limit: min(DoneQuery.maxLimit, max(1, query.limit ?? 50)))
        let rows = page.lines.compactMap { line -> RegistroInboxJSON.RowPayload? in
            let project = projects[line.task] ?? ""
            guard query.project.map({ $0 == project }) ?? true else { return nil }
            return row(line, title: titles[line.task] ?? line.task, project: project)
        }
        return DonePage(rows: rows, next: page.next.map { "\($0.at.timeIntervalSince1970)|\($0.id)" }, total: rows.count)
    }

    /// One run as a row: why it stopped, and what came of it.
    static func row(_ line: RunHistory.Line, title: String, project: String) -> RegistroInboxJSON.RowPayload? {
        let facts: [String: Any] = ["openedAt": line.at.timeIntervalSince1970, "owner": project, "ownerName": project, "verbs": [String](), "hand": false,
                                    "result": "\(line.reason) · \(line.outcome)", "settled": ["by": "rule", "at": line.at.timeIntervalSince1970]]
        let json: [String: Any] = ["id": "run-" + line.run, "section": "history", "mark": "grey", "title": title, "project": project, "account": "personal",
                                   "count": 1, "time": line.at.timeIntervalSince1970, "maybeAnswered": false, "directorUnseen": false, "facts": facts,
                                   "place": ["kind": "know", "view": view, "group": view]]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return (try? JSONSerialization.data(withJSONObject: json)).flatMap { try? decoder.decode(RegistroInboxJSON.RowPayload.self, from: $0) }
    }
}
