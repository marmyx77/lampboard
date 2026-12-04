import Foundation
import LampBoardCore

/// What a run that failed leaves the person (D215): one item per account for
/// what only they clear, one for a spent window, one for a failure nobody can
/// name. Nothing is started again by it.
extension TaskExecutor {

    /// The task held, and why; nil when the failure holds nothing.
    func hold(_ failure: TaskFailure, record: TaskRecord, now: Date) -> (why: String, item: RegistroItem)? {
        let why = failure.detail
        switch failure.code ?? Self.code(failure) {
        case .loginRequired: return (why, Self.edited(signIn(failure, record: record, now: now)))
        case .accountAction, .quotaAction, .modelQuota: return (why, Self.edited(account(failure, record: record, now: now)))
        case .quota:
            return (why, parkItem(.init(kind: .quotaExhausted, reason: "the provider said the quota is spent", resumesAt: failure.resetsAt), record: record, now: now))
        case .modelNotFound, .configuration, .couldNotStart, .networkAction:
            // Its step the person's «Try again» from the Mac or the phone, sealed as lampd's own (D346).
            return (why, CardProof(paths: paths).seal(Self.edited(configuration(failure, record: record, now: now))))
        default: return nil
        }
    }

    /// What the next try would fail on the same way (E-F13): one item of its role,
    /// or of its task, with what is to be done; nothing is tried again by itself. Its step
    /// is `lampd task resume`, the person's «Try again» once it is put right; a command
    /// that puts it right is said in its words, to run on that machine.
    private func configuration(_ failure: TaskFailure, record: TaskRecord, now: Date) -> RegistroItem {
        let who = record.team.map { "\($0.role)" } ?? "Task \(record.id)"
        let remedy = RunWords.remedy(failure, spec: record.spec)
        var item = RegistroItem(
            id: "setup-\(record.id)-\(Int(now.timeIntervalSince1970))", kind: .onlyYou, title: "\(who) cannot run: \(remedy.title)",
            detail: "\(failure.detail). \(remedy.say)\(remedy.step.map { " On that machine: \($0)." } ?? "") Nothing tries it again by itself: once it is put right, «Try again» starts it again.",
            owner: ItemOwner(project: Self.project(record), role: record.team?.role), account: TaskRunner.account(record.spec), author: "lampd",
            source: ItemSource(text: failure.detail, via: ItemSource.executor), createdAt: now, identityKey: Self.setupKey(record), gesture: true)
        item.step = Self.resumeStep(record.id)
        return item
    }

    /// The step that goes on with a task: `lampd task resume`, as a card's button runs it.
    static func resumeStep(_ task: String) -> String { "lampd task resume --id \(task)" }

    /// What a card says of going on: never a command (real use, 4 December 2026, item 56). The
    /// card's own step, where it has one, is its button.
    static let noAgain = "Nothing starts it again by itself."

    /// The card of a start lampd refused (its folder was not there, say).
    static func startKey(_ record: TaskRecord) -> String { "\(project(record)):start:\(record.id)" }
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
    func failureEvents(_ result: TaskResult, record: TaskRecord, failed: Bool, state: RegistroState, now: Date) -> [RegistroEvent] {
        let account = "executor:unclassified:\(Self.accountKey(record.spec))"
        let own = Self.failedKey(record)
        if result.outcome == .pass {
            let open = state.all.filter(\.isOpen)
            let keys = Set(open.compactMap(\.item.identityKey))
            // The role's card of this piece of work, and the role's own of no piece (A-A16).
            return Array(Set([account, own, Self.failedKey(record, role: true)])).sorted().filter { keys.contains($0) }.map { RegistroEvent(at: now, .probe(identityKey: $0, ok: true)) }
                // And the card that said it cannot start, once a Try again let it run (row 51).
                + open.filter { [Self.setupKey(record), Self.startKey(record)].contains($0.item.identityKey) }.map { RegistroEvent(at: now, .resolved(item: $0.item.id, by: "lampd", result: "It ran")) }
        }
        guard failed, let failure = result.failure else { return [] }
        let unnamed = failure.code == .unclassified
        let name = TaskRunner.account(record.spec)
        let title: String
        if unnamed { title = "A run on \(name) failed and nothing says why" } else {
            let who = record.team.map { "\($0.role)'s run" } ?? "Task \(record.id)"
            title = "\(who) failed: \(failure.code.map { RunWords.sentence($0, exitCode: 0, signal: nil) } ?? "its adapter said so")"
        }
        let cause = failure.cause.map { "; cause \($0)" } ?? ""
        return [RegistroEvent(at: now, .created(Self.edited(RegistroItem(
            id: "failed-\(record.id)-\(Int(now.timeIntervalSince1970))", kind: .problem, title: title,
            detail: "\(failure.detail). Task \(record.id)\(cause). \(Self.noAgain)",
            owner: ItemOwner(project: Self.project(record), role: record.team?.role), account: name, author: "lampd",
            source: ItemSource(text: failure.detail, via: ItemSource.executor), createdAt: now, identityKey: unnamed ? account : own))))]
    }

    /// A run whose process is gone and wrote nothing: not silent either.
    func lostEvent(_ record: TaskRecord, _ run: Engine.Run, why: String, now: Date) -> RegistroEvent {
        let who = record.team.map { "\($0.role)'s run" } ?? "Task \(record.id)"
        let tokens = run.tokens ?? RunCheckpoints(paths: paths).load(run.execution, run.n)?.tokens
        let spent = tokens.map { " It had spent \($0.total) tokens." } ?? ""
        var item = Self.edited(RegistroItem(
            id: "failed-\(record.id)-\(Int(now.timeIntervalSince1970))", kind: .problem, title: "\(who) ended and said nothing",
            detail: "\(why).\(spent) It may have done its work, or part of it. Nothing starts it again by itself: «Go on from there» does.",
            owner: ItemOwner(project: Self.project(record), role: record.team?.role), account: TaskRunner.account(record.spec), author: "lampd",
            source: ItemSource(text: why, via: ItemSource.executor), createdAt: now,
            identityKey: Self.failedKey(record)))
        // «Go on from there»: the card's own step (A-A19).
        item.step = Self.resumeStep(record.id)
        // Sealed by lampd, or the card has no button and `item step` refuses it (D346, CardProof).
        return RegistroEvent(at: now, .created(CardProof(paths: paths).seal(item)))
    }

    /// The card a failed run is told on: one per role and piece of work, as theirs is one per source
    /// issue and cause, a newer run of the same agent on the same task hiding the older (A-A16); a run
    /// of no piece, one per role (keyless runs compare per agent); a task of no role, its own.
    // theirs: server/src/services/recovery/service.ts#recoveryService.strandedRecoveryActionFingerprint at dadbc495
    static func failedKey(_ record: TaskRecord, item: String? = nil, role: Bool = false) -> String {
        guard let team = record.team else { return "executor:failed:" + record.id }
        let own = "executor:failed:\(team.project)/\(team.role)"
        guard !role, let piece = item ?? record.item else { return own }
        return own + ":" + piece
    }

    /// Its latest words are the ones shown: the class may be another one by now.
    private static func edited(_ item: RegistroItem) -> RegistroItem {
        var item = item
        item.edition = 1
        return item
    }

    /// The person's alone, and the account's: straight to them, one per account,
    /// with where to sign in or the command that does it.
    private func signIn(_ failure: TaskFailure, record: TaskRecord, now: Date) -> RegistroItem {
        let account = TaskRunner.account(record.spec)
        var item = RegistroItem(
            id: "signin-\(Self.slug(Self.accountKey(record.spec)))-\(Int(now.timeIntervalSince1970))", kind: .onlyYou,
            title: "Sign in to \(account) again: its tasks are held", detail: "\(failure.detail). Its tasks are held until then.",
            owner: ItemOwner(project: Self.project(record)), account: account, author: "lampd",
            source: ItemSource(text: failure.detail, via: ItemSource.executor), createdAt: now,
            identityKey: "executor:signin:\(Self.accountKey(record.spec))", gesture: true)
        item.link = failure.link.flatMap { ItemLink($0, title: "sign in to Claude") }
        item.step = Self.signInStep(record.spec)
        return item
    }

    /// The command that signs its agent in again; nil for one that has none.
    static func signInStep(_ spec: TaskSpec) -> String? {
        let known: [TaskAdapter: (command: String, variable: String)] = [
            .claude: ("claude /login", "CLAUDE_CONFIG_DIR"), .codex: ("codex login", "CODEX_HOME"),
        ]
        guard let (command, variable) = known[spec.adapter] else { return nil }
        guard let folder = spec.configDir else { return command }
        return "\(variable)='\(folder.replacingOccurrences(of: "'", with: #"'\''"#))' \(command)"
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
            title: what, detail: "\(failure.detail). Its tasks are held and nothing tries them again.",
            owner: ItemOwner(project: Self.project(record)), account: account, author: "lampd",
            source: ItemSource(text: failure.detail, via: ItemSource.executor), createdAt: now,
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
