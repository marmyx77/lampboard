import Foundation
import LampBoardCore

/// What a cap counts, and the item a hold writes.
extension TaskExecutor {

    /// The automatic runs of an account that have spent something.
    static func automaticSpend(_ snapshot: TaskLedger.Snapshot, account: String) -> [ExecutorCaps.Spend] {
        snapshot.runs.flatMap { task, runs -> [ExecutorCaps.Spend] in
            guard snapshot.tasks[task]?.origin == .auto else { return [] }
            return runs.filter { $0.account == account }.compactMap(\.spend)
        }
    }

    /// The one item a hold writes, written.
    @discardableResult
    func writePark(_ park: ExecutorCaps.Park, record: TaskRecord, now: Date) throws -> String {
        let item = parkItem(park, record: record, now: now)
        let store = RegistroStore(paths: paths)
        try store.append([RegistroEvent(at: now, .created(item))])
        return RegistroCommand.storedId([RegistroEvent(at: now, .created(item))], echo: item.id, in: store.state())
    }

    /// The one item a hold writes: per account for a quota, per task for its own cap.
    func parkItem(_ park: ExecutorCaps.Park, record: TaskRecord, now: Date) -> RegistroItem {
        let project = Self.project(record)
        let account = TaskRunner.account(record.spec)
        let resume = "lampd task resume --id \(record.id) to go on"
        let teams = TeamsConfig.load(paths.teamsFile)
        let item: RegistroItem
        switch park.kind {
        case .quotaExhausted:
            let back = park.resumesAt.map { "Resumes at \(ISO8601DateFormatter().string(from: $0))" } ?? "No reset known: the account needs looking at"
            item = RegistroItem(
                id: "quota-\(Self.slug(Self.accountKey(record.spec)))-\(Int(now.timeIntervalSince1970))", kind: .quotaExhausted,
                title: "Tasks on \(account) are held: \(park.reason)", detail: "\(back). \(resume).",
                owner: ItemOwner(project: project, role: record.team?.role), account: account, author: "lampd",
                source: ItemSource(text: park.reason, via: "executor"), createdAt: now,
                identityKey: "executor:quota:\(Self.accountKey(record.spec))")
        case .signIn:
            // The person's alone, and the account's: straight to them, one per account.
            item = RegistroItem(
                id: "signin-\(Self.slug(Self.accountKey(record.spec)))-\(Int(now.timeIntervalSince1970))", kind: .onlyYou,
                title: "Sign in to \(account) again: its tasks are held", detail: "\(park.reason). \(resume).",
                owner: ItemOwner(project: project), account: account, author: "lampd",
                source: ItemSource(text: park.reason, via: "executor"), createdAt: now,
                identityKey: "executor:signin:\(Self.accountKey(record.spec))", gesture: true)
        case .blocked:
            // To the director in an Org chart team; a director's own task, or a
            // task in no team, reaches the person.
            let director = record.team.flatMap { teams.projects[$0.project]?.director }
            let toPerson = record.team == nil || record.team?.role == director
            item = RegistroItem(
                id: "cap-\(record.id)-\(Int(now.timeIntervalSince1970))", kind: .blocked,
                title: "Task \(record.id) is suspended: past its cap", detail: "\(park.reason). \(resume).",
                owner: ItemOwner(project: project, role: record.team?.role), account: account,
                author: record.team?.role ?? "lampd", source: ItemSource(text: park.reason, via: "executor"), createdAt: now,
                identityKey: "\(project):task-cap:\(record.id)", waiting: .budget, gesture: toPerson)
        }
        return item
    }

    static func slug(_ text: String) -> String {
        String(text.map { $0.isLetter || $0.isNumber ? $0 : "-" })
    }
}
