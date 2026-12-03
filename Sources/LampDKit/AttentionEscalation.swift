import Foundation
import LampBoardCore

/// Old cards move, never vanish (A-A06): an item given to a role nobody holds any more is
/// nobody's, and after a week goes up the ladder; a required one a role holds and has not
/// answered in a month goes up too. Up is the project's director, else the person. Each move
/// is written as a gift, with the sentence of why, said once.
public enum AttentionEscalation {

    /// What a move says on the item, so its page can tell why it came.
    public static let what = "escalated"

    /// One step: the moves due now, written.
    @discardableResult
    public static func round(paths: LampDPaths, now: Date) -> [RegistroEvent] {
        let store = RegistroStore(paths: paths)
        let events = moves(store.state(), teams: TeamsConfig.load(paths.teamsFile), live: { RoleMembers.live($0, paths: paths).filter { $0.status != .terminated }.map(\.slug) },
                           assigned: assigned(paths), now: now)
        guard !events.isEmpty else { return [] }
        do { try store.append(events) } catch {
            FileHandle.standardError.write(Data("lampd: old cards were not moved: \(error)\n".utf8))
            return []
        }
        return events
    }

    /// The moves due, worked out from the Registro: pure.
    /// - Parameter live: the roles that stand in a project now: one that has ended is gone for its work,
    ///   as one that never was, though its words keep their meaning (live 28aaee1c).
    /// - Parameter assigned: whose each piece of work is, as `project/role`, when the Registro says no gift of it.
    static func moves(_ state: RegistroState, teams: TeamsConfig, live: (String) -> [String], assigned: [String: String] = [:], now: Date) -> [RegistroEvent] {
        var out: [RegistroEvent] = []
        var standing: [String: Set<String>] = [:]
        for entry in state.all where entry.isOpen && entry.archive == nil {
            guard let to = entry.givenTo ?? assigned[entry.item.id], to != "you" else { continue }
            let project = entry.item.owner.project
            let roles = standing[project] ?? Set(live(project))
            standing[project] = roles
            let role = to.hasPrefix(project + "/") ? String(to.dropFirst(project.count + 1)) : to
            let director = teams.projects[project]?.director
            let since = max(entry.givenAt ?? entry.openedAt, entry.changedAt)
            var card = AttentionCard(id: entry.item.id, source: required(entry) ? .approval : .interaction, dedupKey: entry.item.id,
                                     audience: roles.contains(role) ? .person(to, reason: "assignee") : .pool, activityAt: since)
            card.required = required(entry)
            // Up: the director, unless it is the director's already.
            let up: AttentionCard.Audience = director.map { $0 == role ? .person("you", reason: "project_owner") : .person("\(project)/\($0)", reason: "project_owner") }
                ?? .person("you", reason: "project_owner")
            let next = AttentionAge.audience(card, since: since, escalation: up, now: now)
            guard next != card.audience else { continue }
            // Everyone's, on a machine of one person, is the director's ladder all the same.
            let target: String
            switch next {
            case .person(let who, _): target = who
            case .company, .pool:
                guard case .person(let who, _) = up else { continue }
                target = who
            }
            guard target != to else { continue }
            let why = card.audience == .pool
                ? "Nobody took it in 7 days: \(role) is not a role of \(project) any more"
                : "Unanswered for 30 days by \(role)"
            let words = why + (target == "you" ? ", so it came to you." : ", so it went to \(target).")
            out.append(RegistroEvent(at: now, .given(item: entry.item.id, to: target)))
            out.append(RegistroEvent(at: now, .said(item: entry.item.id, message: ItemMessage(
                id: "\(entry.item.id)-up-\(Int(now.timeIntervalSince1970))", by: "agent", name: "lampd", text: words, at: now, what: what), back: nil)))
        }
        return out
    }

    /// Work assigned to a role, open, as `project/role`: given by `lampd work assign` to a role whose
    /// conversation is not known yet, it has no gift in the Registro and ages all the same (A-A06).
    static func assigned(_ paths: LampDPaths) -> [String: String] {
        guard Store.exists(paths), let rows = try? Store.open(paths).read({ try $0.all(Engine.Work.self) }) else { return [:] }
        let open: Set<WorkState> = [.backlog, .todo, .inProgress, .inReview, .blocked]
        return Dictionary(rows.compactMap { row in row.role.flatMap { open.contains(row.state) ? (row.item, "\(row.project)/\($0)") : nil } },
                          uniquingKeysWith: { first, _ in first })
    }

    /// What only an answer can settle: its gate stays closed when it moves.
    static func required(_ entry: RegistroState.Entry) -> Bool {
        [.onlyYou, .roleProposal].contains(entry.item.kind) || entry.item.gesture || !entry.item.options.isEmpty
    }
}
