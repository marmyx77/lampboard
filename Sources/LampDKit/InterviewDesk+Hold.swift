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
        if let held = InterviewHold.of(status: record?.status.rawValue, reason: record?.reason, stopped: stopped, paused: paused, account: account,
                                       resumesAt: record.flatMap { resumes($0) }) { return held }
        return waiting(i, account: account)
    }

    /// A queued run lampd does not start, said with lampd's reason (J2): the service's own word on
    /// it, or, when no look of the service has come to it, that the service has not started it.
    func waiting(_ i: Interview, account: String?) -> InterviewHold? {
        guard let (run, why) = ((try? Store.open(paths).read { tx -> (Engine.Run, String?)? in
            guard let run = try tx.openRuns(of: i.task).first(where: { $0.state == .queued }) else { return nil }
            return (run, try TaskExecutor.lastWait(tx, run.id))
        }) ?? nil) else { return nil }
        if let why, why != TaskExecutor.handedOver { return InterviewHold(kind: .other, reason: why, account: account) }
        guard now().timeIntervalSince(run.queuedAt ?? run.createdAt) > Self.notLooked else { return nil }
        return InterviewHold(kind: .other, reason: "lampd's service has not started it yet: is lampd running on this machine?", account: account)
    }

    /// How long a queued first run waits for the service's look before the chat says it has not come.
    static let notLooked: TimeInterval = 120

    /// Where its role's run stands (J2): «reading» only while one is queued or going.
    func run(_ i: Interview, held: Bool) -> InterviewRun {
        let (record, runs) = ((try? Store.open(paths).read { tx in
            (try tx.record(i.task), try tx.all(Engine.Run.self, where: "execution = ?", [.text(i.task)], order: "n"))
        }) ?? nil) ?? (nil, [])
        let code = runs.reversed().lazy.compactMap { $0.failure?.code?.rawValue ?? $0.errorCode }.first
        return InterviewRun.of(status: record?.status.rawValue, run: runs.last?.state.rawValue, code: code, held: held,
                               detail: runs.last.flatMap { $0.errorCode == code ? $0.detail : nil })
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
