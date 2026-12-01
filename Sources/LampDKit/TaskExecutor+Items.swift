import Foundation
import LampBoardCore

/// What a run's answer writes in the Registro.
extension TaskExecutor {

    /// The run's items, as a team's own write goes: owned by its role in its
    /// project, through the director in an Org chart; one id per run, so that
    /// a resumed run's question is a question of its own.
    static func items(_ result: TaskResult, record: TaskRecord, run: Int, teams: TeamsConfig) -> [RegistroItem] {
        result.items.map { original in
            var item = original
            item.id = "\(original.id)-\(record.id)-\(run)"
            // A turn with the provider's id is itself on every road; a command's
            // answer has none, and each run's is its own.
            item.idempotencyKey = original.idempotencyKey.map { $0.hasPrefix("said:") ? $0 : "\($0)#\(record.id)-\(run)" }
            guard let team = record.team else { return item }
            item.owner.project = team.project
            item.owner.role = team.role
            item.author = team.role
            let config = teams.projects[team.project]
            switch RegistroRouting.admit(item, mode: config?.mode ?? .flat, director: config?.director) {
            case .accepted(let accepted): return accepted
            case .toDirector(let blocked): return blocked
            }
        }
    }

    /// The item a note is on.
    static func noted(_ change: RegistroEvent.Change) -> String? {
        if case .directorNote(let item, _) = change { return item }
        return nil
    }

    /// `NOTE <item>: <text>` lines in a director's answer: its word on an open
    /// blocked item of its project, which then leaves its digest.
    static func directorNotes(_ text: String, project: String, state: RegistroState) -> [RegistroEvent.Change] {
        var out: [RegistroEvent.Change] = []
        var seen = Set<String>()
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "*`>- "))
            guard line.hasPrefix("NOTE "), let colon = line.firstIndex(of: ":") else { continue }
            let id = line[line.index(line.startIndex, offsetBy: 5)..<colon].trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "`*"))
            let note = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !note.isEmpty, let entry = state[id], entry.isOpen, entry.item.kind == .blocked,
                  entry.item.owner.project == project, seen.insert(id).inserted else { continue }
            out.append(.directorNote(item: id, text: String(note.prefix(600))))
        }
        return out
    }
}
