import Foundation
import LampBoardCore

/// What holds a first task's run, and the person's way past a spent account (J7, the owner's
/// run of 3 December: the chief's task was suspended on a week at 100% while the chat said
/// «chief is reading»).
extension InterviewDesk {

    /// The hold of the first task's own run, from the ledger, STOP and the role's pause.
    func hold(_ i: Interview) -> InterviewHold? {
        let record = (try? Store.open(paths).read { try $0.record(i.task) }) ?? nil
        let stopped = RegistroSwitches(paths: paths).stopped(project: i.project)
        let paused = ((try? RoleKeeper(paths: paths, runs: NoRoleRuns(), now: now).standings(i.project)) ?? []).contains { $0.id == "\(i.project)/\(i.role)" && $0.state == .paused }
        let account = record.map { TaskRunner.account($0.spec) }
        return InterviewHold.of(status: record?.status.rawValue, reason: record?.reason, stopped: stopped, paused: paused, account: account,
                                resumesAt: record.flatMap { resumes($0) })
    }

    /// Where its role's run stands (J2): «reading» only while one is queued or going.
    func run(_ i: Interview, held: Bool) -> InterviewRun {
        let (record, runs) = ((try? Store.open(paths).read { tx in
            (try tx.record(i.task), try tx.all(Engine.Run.self, where: "execution = ?", [.text(i.task)], order: "n"))
        }) ?? nil) ?? (nil, [])
        let code = runs.reversed().lazy.compactMap { $0.failure?.code?.rawValue ?? $0.errorCode }.first
        return InterviewRun.of(status: record?.status.rawValue, run: runs.last?.state.rawValue, code: code, held: held)
    }

    /// «Try again» is the person's, on a first conversation still open (J2).
    public func mayTryAgain(_ task: String, asker: RoutineAsker) throws {
        guard asker.isPerson else { throw Problem("only the person does this") }
        guard let i = try interview(task), i.closedAt == nil else { throw Problem("\(task) is no open interview") }
    }

    /// When the account's window that holds it turns, as last read for its runs.
    private func resumes(_ record: TaskRecord) -> Date? {
        guard let kept = ExecutorWindows.load(ExecutorWindows.file(paths, account: TaskExecutor.accountKey(record.spec))),
              case .read(let session, let week) = kept.windows else { return nil }
        return (record.reason ?? "").contains("five-hour") ? session?.resetsAt : week?.resetsAt
    }

    /// The team goes on `name`, an account registered here, and every run its old account's quota
    /// held with it (J7). The ids of those, for the caller to start again.
    public func account(_ task: String, name: String, asker: RoutineAsker) throws -> [String] {
        guard asker.isPerson else { throw Problem("only the person does this") }
        guard let i = try interview(task) else { throw Problem("\(task) is no interview") }
        let moved = TeamAccount.move(paths: paths, project: i.project, name: name, now: now())
        guard moved.out.code == 0 else { throw Problem(moved.out.text) }
        return moved.held
    }

    /// The project's first conversation still open, if one is: a second start is that one (J7).
    /// One the person said no to is over: a start after it is a new one.
    func openInterview(project: String) throws -> Interview? {
        let open = try store.read { try $0.query("SELECT * FROM interviews WHERE project = ? AND closedAt IS NULL ORDER BY createdAt DESC LIMIT 1", [.text(project)]).first.flatMap(Self.interview) }
        guard let open, try wire(open.task).stage != .refused else { return nil }
        return open
    }
}
