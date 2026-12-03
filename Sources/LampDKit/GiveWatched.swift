import Foundation
import LampBoardCore

/// A task given with its watchdog (A-M15), as Paperclip's new issue takes one: the words made an
/// item of the role's, assigned to it, and watched by the other role with the person's words, in
/// one ask of the person's. A give without one stays a wake.
public enum GiveWatched {
    public static func run(paths: LampDPaths, project: String, role: String, text: String, watch: CrewGiveWatch, now: Date) -> TeamCommand.Output {
        let team = TeamsConfig.load(paths.teamsFile).projects[project]
        let roles = Set((team?.roles ?? []) + (team?.director.map { [$0] } ?? []))
        guard roles.contains(role) else { return .init(text: "\(role) is not a role of \(project)", code: 2) }
        guard roles.contains(watch.role) else { return .init(text: "\(watch.role) is not a role of \(project): it can watch nothing here", code: 2) }
        let words = text.trimmed
        guard !words.isEmpty else { return .init(text: "say what to do", code: 2) }
        let first = words.split(whereSeparator: \.isNewline).first.map { String($0).trimmed } ?? words
        let id = "task-\(role)-\(Int(now.timeIntervalSince1970))-\(UUID().uuidString.prefix(6).lowercased())"
        let made = RegistroItem(id: id, kind: .question, title: String(first.prefix(120)), detail: words, owner: ItemOwner(project: project, role: role),
                                account: team?.account ?? "default", author: "you", source: ItemSource(text: "Given to \(role) from its page", via: "lampd team give"),
                                createdAt: now)
        do {
            try RegistroStore(paths: paths).append(RegistroEvent(at: now, .created(made)))
            let given = try WorkCommand.assign(paths, id, to: role, backlog: false, priority: nil, .person, executor: { nil }, now: now)
            guard given.code == 0 else { return .init(text: "\(id) made, not given: \(given.text)", code: 1) }
        } catch { return .init(text: "\(error)", code: 1) }
        let watched = WatchdogCommand.run(paths: paths, item: id, role: watch.role, instructions: watch.words?.trimmed.nilIfEmpty, clear: false, now: now)
        guard watched.code == 0 else { return .init(text: "\(id) given to \(role), not watched: \(watched.text)", code: 1) }
        return .init(text: "\(id): given to \(role), watched by \(watch.role)", code: 0)
    }
}
