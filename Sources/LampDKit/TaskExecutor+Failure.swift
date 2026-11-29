import Foundation
import LampBoardCore

/// What a run that failed leaves the person (D215): one item per account for
/// what only they clear, one for a spent window, one for a failure nobody can
/// name. Nothing is started again by it.
extension TaskExecutor {

    /// The task held, and why; nil when the failure holds nothing.
    func hold(_ failure: TaskFailure, record: TaskRecord, now: Date) -> String? {
        let why = failure.detail
        switch failure.code ?? Self.code(failure) {
        case .loginRequired:
            write(signIn(failure, record: record, now: now), now: now)
        case .accountAction, .quotaAction, .modelQuota:
            write(account(failure, record: record, now: now), now: now)
        case .quota:
            _ = try? writePark(.init(kind: .quotaExhausted, reason: "the provider said the quota is spent", resumesAt: failure.resetsAt),
                               record: record, now: now)
        case .modelNotFound, .configuration, .couldNotStart, .networkAction:
            write(configuration(failure, record: record, now: now), now: now)
        default:
            return nil
        }
        return why
    }

    /// What the next try would fail on the same way (E-F13): one item of its role,
    /// or of its task, with what is to be done; nothing is tried again.
    private func configuration(_ failure: TaskFailure, record: TaskRecord, now: Date) -> RegistroItem {
        let who = record.team.map { "\($0.role)" } ?? "Task \(record.id)"
        let remedy = RunWords.remedy(failure, spec: record.spec)
        var item = RegistroItem(
            id: "setup-\(record.id)-\(Int(now.timeIntervalSince1970))", kind: .onlyYou, title: "\(who) cannot run: \(remedy.title)",
            detail: "\(failure.detail). \(remedy.say) Nothing tries it again by itself: lampd task resume --id \(record.id) to go on.",
            owner: ItemOwner(project: Self.project(record), role: record.team?.role), account: TaskRunner.account(record.spec), author: "lampd",
            source: ItemSource(text: failure.detail, via: "executor"), createdAt: now, identityKey: Self.setupKey(record), gesture: true)
        item.step = remedy.step
        return item
    }

    static func setupKey(_ record: TaskRecord) -> String { "executor:setup:" + (record.team.map { "\($0.project)/\($0.role)" } ?? record.id) }

    /// Another adapter says a category: a quota with no reset is the person's (E-F8).
    static func code(_ failure: TaskFailure) -> RunErrorClass? {
        switch failure.category {
        case .loginRequired: return .loginRequired
        case .quotaExhausted: return failure.resetsAt == nil ? .quotaAction : .quota
        default: return nil
        }
    }

    /// A failed run that holds nothing is never silent: a failure nobody can
    /// name is a problem of its account, any other of its role, or of its task.
    /// A run that passes says they are back.
    func noteFailure(_ result: TaskResult, record: TaskRecord, failed: Bool, now: Date) {
        let account = "executor:unclassified:\(Self.accountKey(record.spec))"
        let own = "executor:failed:" + (record.team.map { "\($0.project)/\($0.role)" } ?? record.id)
        let store = RegistroStore(paths: paths)
        if result.outcome == .pass {
            let open = store.state().all.filter(\.isOpen)
            let keys = Set(open.compactMap(\.item.identityKey))
            var back = [account, own].filter { keys.contains($0) }.map { RegistroEvent(at: now, .probe(identityKey: $0, ok: true)) }
            back += open.filter { $0.item.identityKey == Self.setupKey(record) }.map { RegistroEvent(at: now, .resolved(item: $0.item.id, by: "lampd", result: "It ran")) }
            if !back.isEmpty { try? store.append(back) }
            return
        }
        guard failed, let failure = result.failure else { return }
        let unnamed = failure.code == .unclassified
        let name = TaskRunner.account(record.spec)
        let title: String
        if unnamed { title = "A run on \(name) failed and nothing says why" } else {
            let who = record.team.map { "\($0.role)'s run" } ?? "Task \(record.id)"
            title = "\(who) failed: \(failure.code.map { RunWords.sentence($0, exitCode: 0, signal: nil) } ?? "its adapter said so")"
        }
        let cause = failure.cause.map { "; cause \($0)" } ?? ""
        write(RegistroItem(
            id: "failed-\(record.id)-\(Int(now.timeIntervalSince1970))", kind: .problem, title: title,
            detail: "\(failure.detail). Task \(record.id)\(cause). Nothing starts it again by itself: lampd task resume --id \(record.id).",
            owner: ItemOwner(project: Self.project(record), role: record.team?.role), account: name, author: "lampd",
            source: ItemSource(text: failure.detail, via: "executor"), createdAt: now, identityKey: unnamed ? account : own), now: now)
    }

    /// A run whose process is gone and wrote nothing: not silent either.
    func noteLost(_ record: TaskRecord, _ run: TaskRunRecord, now: Date) {
        let who = record.team.map { "\($0.role)'s run" } ?? "Task \(record.id)"
        let spent = run.tokens.map { " It had spent \($0.total) tokens." } ?? ""
        write(RegistroItem(
            id: "failed-\(record.id)-\(Int(now.timeIntervalSince1970))", kind: .problem, title: "\(who) ended and said nothing",
            detail: "\(run.detail ?? "It never said it ended").\(spent) It may have done its work, or part of it. Nothing starts it again by itself: lampd task resume --id \(record.id).",
            owner: ItemOwner(project: Self.project(record), role: record.team?.role), account: TaskRunner.account(record.spec), author: "lampd",
            source: ItemSource(text: run.detail ?? "lost", via: "executor"), createdAt: now,
            identityKey: "executor:failed:" + (record.team.map { "\($0.project)/\($0.role)" } ?? record.id)), now: now)
    }

    private func write(_ item: RegistroItem, now: Date) {
        // Its latest words are the ones shown: the class may be another one by now.
        var item = item
        item.edition = 1
        try? RegistroStore(paths: paths).append([RegistroEvent(at: now, .created(item))])
    }

    /// The person's alone, and the account's: straight to them, one per account,
    /// with where to sign in or the command that does it.
    private func signIn(_ failure: TaskFailure, record: TaskRecord, now: Date) -> RegistroItem {
        let account = TaskRunner.account(record.spec)
        var item = RegistroItem(
            id: "signin-\(Self.slug(Self.accountKey(record.spec)))-\(Int(now.timeIntervalSince1970))", kind: .onlyYou,
            title: "Sign in to \(account) again: its tasks are held", detail: "\(failure.detail). lampd task resume --id \(record.id) to go on.",
            owner: ItemOwner(project: Self.project(record)), account: account, author: "lampd",
            source: ItemSource(text: failure.detail, via: "executor"), createdAt: now,
            identityKey: "executor:signin:\(Self.accountKey(record.spec))", gesture: true)
        item.link = failure.link.flatMap { ItemLink($0, title: "sign in to Claude") }
        if record.spec.adapter == .claude { item.step = Self.signInStep(record.spec.configDir) }
        return item
    }

    static func signInStep(_ configDir: String?) -> String {
        guard let configDir else { return "claude /login" }
        return "CLAUDE_CONFIG_DIR='\(configDir.replacingOccurrences(of: "'", with: #"'\''"#))' claude /login"
    }

    /// What no sign-in and no reset brings back: credits, billing, an
    /// organization. One per account, and nothing is tried again (E-F8).
    private func account(_ failure: TaskFailure, record: TaskRecord, now: Date) -> RegistroItem {
        let account = TaskRunner.account(record.spec)
        let code = failure.code ?? .quotaAction
        let what: String
        switch code {
        case .accountAction: what = "\(account) needs you: the provider refuses its sign-in"
        case .modelQuota: what = "\(account) reached a model's limit: another model, or credits"
        default: what = "Review \(account)'s billing: no reset brings its quota back"
        }
        var item = RegistroItem(
            id: "account-\(Self.slug(Self.accountKey(record.spec)))-\(Int(now.timeIntervalSince1970))", kind: .onlyYou,
            title: what, detail: "\(failure.detail). Its tasks are held and nothing tries them again: lampd task resume --id \(record.id) to go on.",
            owner: ItemOwner(project: Self.project(record)), account: account, author: "lampd",
            source: ItemSource(text: failure.detail, via: "executor"), createdAt: now,
            identityKey: "executor:account:\(Self.accountKey(record.spec))", gesture: true)
        if record.spec.adapter == .claude, code != .accountAction {
            item.link = ItemLink("https://claude.ai/settings/usage", title: "the account's usage")
        }
        return item
    }

    /// The session a task's, or a role's, next run goes on from (E26), given the
    /// text its system prompt will have.
    public static func continuity(_ runs: [TaskRunRecord], prompt: String?) -> SessionContinuity.Next? {
        SessionContinuity.next(continuityRuns(runs), prompt: SystemPrompt.fingerprint(prompt))
    }

    public static func continuity(_ runs: [TaskRunRecord]) -> SessionContinuity.Next? { SessionContinuity.next(continuityRuns(runs)) }

    private static func continuityRuns(_ runs: [TaskRunRecord]) -> [SessionContinuity.Run] {
        runs.reversed().map { .init(session: $0.session, code: $0.failure?.code, dropped: $0.evidence?.droppedSession, prompt: $0.evidence?.systemPrompt) }
    }

    /// The spec as it is run: on a fresh session when the one it names was given
    /// another system prompt. Asked where it starts, so that nobody who writes a
    /// spec can forget it.
    static func heard(_ spec: TaskSpec, bundle: String? = nil, in snapshot: TaskLedger.Snapshot) -> (spec: TaskSpec, left: String?) {
        guard spec.adapter == .claude, let session = spec.session else { return (spec, nil) }
        // The latest run that was on it; one that nobody here ran is taken as it is.
        let runs = snapshot.runs.values.flatMap { $0 }.filter { $0.session == session }
        guard let last = runs.max(by: { $0.at < $1.at }),
              last.evidence?.systemPrompt != SystemPrompt.fingerprint(spec.appendSystemPrompt) || last.evidence?.bundle != bundle else { return (spec, nil) }
        var fresh = spec
        fresh.session = nil
        return (fresh, session)
    }
}
