import Foundation

/// What a machine says of a team, as the phone's pages read it (D311): the engine's
/// own answers (`CrewTeam`, `CrewRolePage`, `SpendAnswer`, the goals) turned into
/// Pocket's facts in this one place; and the asks each press becomes. A verb with no
/// ask has no road: it is drawn off, with why.
extension Pocket {

    /// Why a verb cannot be asked of a machine at all.
    public static func noRoad(_ verb: Verb) -> String? {
        switch verb {
        case .signIn: return "The sign-in page is opened on the machine itself"
        case .clearError: return "Cleared on the Mac"
        case .pauseAll, .resumeAll: return "Paused one by one from here"
        case .add, .askForChanges, .notAdded, .undoNotAdded: return "Answered in the Inbox"
        case .runRoutine, .pauseRoutine, .resumeRoutine: return "Not on this machine's road yet"
        default: return nil
        }
    }

    /// The ask a press becomes; nil when it has no road, or is drawn here alone.
    public static func ask(_ verb: Verb, project: String, roles: [Role]) -> TeamAsk? {
        func crew(_ v: CrewAsk.Verb, role: String? = nil, task: String? = nil, run: String? = nil, minutes: Int? = nil) -> TeamAsk {
            .crew(CrewAsk(v, project: project, role: role, task: task, run: run, minutes: minutes))
        }
        let owner: (String) -> String? = { task in roles.first { $0.run?.task == task || $0.line.contains { $0.task == task } }?.slug }
        switch verb {
        case .pause(let slug): return crew(.pause, role: slug)
        case .resume(let slug): return crew(.resume, role: slug)
        case .runNow(let slug): return crew(.wake, role: slug)
        case .testAgain(let slug): return crew(.retry, role: slug)
        case .stop(let task): return crew(.stop, role: owner(task), task: task)
        case .takeOut(let task): return crew(.takeOut, role: owner(task), task: task)
        case .putBack(let task): return crew(.putBack, role: owner(task), task: task)
        case .wait(let run): return crew(.quiet, role: roles.first { $0.run?.id == run }?.slug, run: run, minutes: 30)
        case .notAProblem(let run): return crew(.quiet, role: roles.first { $0.run?.id == run }?.slug, run: run)
        case .raise(let slug, let thousands):
            guard let cap = roles.first(where: { $0.slug == slug })?.cap else { return nil }
            if let incident = cap.incident { return .spend(SpendAsk(.raise, incident: incident, amount: String(thousands * 1000))) }
            return .spend(SpendAsk(.set, cap: ["scope": "role:\(project)/\(slug)", "amount": String(thousands * 1000)]))
        case .keepPaused(let slug):
            guard let incident = roles.first(where: { $0.slug == slug })?.cap?.incident else { return nil }
            return .spend(SpendAsk(.keep, incident: incident))
        case .reading(let value):
            return .goal(GoalAsk(.set, project: project, edit: .init(current: number(value))))
        default: return nil
        }
    }

    /// A goal's sheet, as the goal's own command takes it; the revision it was read at.
    public static func ask(_ draft: GoalDraft, project: String, revision: Int) -> TeamAsk {
        .goal(GoalAsk(.set, project: project, edit: .init(text: draft.text.trimmed, measure: draft.measure.trimmed, target: draft.target.trimmed,
                                                          by: draft.by, status: draft.state.rawValue, owner: draft.owner, expect: revision)))
    }

    // MARK: - From the machine's words

    public static func hold(_ hold: RoleHold) -> Hold {
        switch hold {
        case .manual: return .manual
        case .budget: return .cap
        case .stop: return .stop
        case .projectStop: return .projectStop
        case .setup: return .setup
        }
    }

    public static func run(_ run: CrewRun, now: Date) -> Run? {
        guard run.state.isLive else { return nil }
        let quiet = run.quiet.flatMap { q -> TimeInterval? in
            guard q.level == .suspicious || q.level == .critical, let seconds = q.seconds else { return nil }
            return TimeInterval(seconds)
        }
        let live = run.live.map { $0.words ?? $0.tool.map { "\($0): \(run.live?.message ?? "")" } ?? $0.message }
        // Asked to stop a while ago and still there: it did not end.
        let stuck = run.stopAskedAt.map { now.timeIntervalSince($0) > 30 } ?? false
        return Run(id: run.run, task: run.task, title: run.title, started: run.startedAt, live: live, quiet: quiet,
                   critical: run.quiet?.level == .critical, stopAsked: run.stopAskedAt, didNotEnd: stuck)
    }

    /// A role as its machine says it; `page` adds what waits for it, `boss` where it sits.
    public static func role(_ crew: CrewRole, page: CrewRolePage? = nil, boss: String?, machine: Machine, now: Date) -> Role {
        let life: Life
        switch crew.state {
        case .pendingApproval: life = .proposed(Proposal(item: "", why: "Waiting for your yes, in the Inbox.", does: "", agent: "", wakes: "", by: ""))
        case .preparing: life = crew.error.map { .failed(Failure(CrewFailure(error: $0, agent: "", machine: machine.name).title)) } ?? .preparing
        case .verifying:
            if let error = crew.error {
                let failure = CrewFailure(error: error, agent: "", machine: machine.name)
                life = .failed(Failure(failure.title, signIn: failure.cause == .login))
            } else {
                life = .testing(passed: [], now: crew.busy ? "being tested" : nil)
            }
        case .terminating, .cleaningUp, .terminated, .rejected: life = .leaving
        default:
            if let error = crew.error, crew.run?.state.isLive != true {
                life = .stopped(runs: 1, why: error, again: crew.retryAt)
            } else {
                life = .ready
            }
        }
        let live = crew.run.flatMap { run($0, now: now) }
        // lampd gives a role no run once it has ended: the last of its runs says how.
        let last = crew.run ?? (live == nil ? page?.runs.first : nil)
        let ended = last.flatMap { r -> Ended? in
            guard !r.state.isLive, let end = r.endedAt, r.stopBy != nil else { return nil }
            return Ended("Stopped by \(r.stopBy == "you" || r.stopBy == "mac" || r.stopBy == "phone" ? "you" : r.stopBy ?? "you") at \(Clock().hm(end))", run: r.run)
        }
        let cap = crew.cap.flatMap { c -> Cap? in
            guard c.policy.metric == .tokens else { return nil }
            return Cap(policy: c.policy.id, limit: c.policy.amount / 1000, spent: c.spent.map { $0 / 1000 }, reached: c.state == "reached", incident: c.incident, back: c.back)
        }
        let line = page?.line.map { Line($0.title, $0.why, task: $0.task) } ?? []
        return Role(crew.slug, boss: boss, machine: machine.id, life: life, holds: crew.holds.map(hold), run: live, ended: ended,
                    cap: cap, line: line)
    }

    public static func goal(_ goal: ProjectGoal) -> Goal {
        let state = Goal.State(rawValue: goal.status.rawValue) ?? .active
        return Goal(text: goal.text, measure: goal.measure, current: goal.current, target: goal.target, by: goal.by, state: state, owner: goal.owner,
                    revision: goal.revision)
    }

    /// What was spent, from the machine's report and its split by role, project and model.
    public static func usage(_ spent: SpendUsage, period: Period, split: [Grouping: [CostReport.Row]], accounts: [SpendAccount], gaps: CostQuality?,
                             zone: TimeZone = .current) -> Usage {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = "yyyy-MM-dd"
        let days = spent.days.compactMap { day in f.date(from: day.day).map { Day($0, day.tokens / 1000) } }
        var by: [Grouping: [Spent]] = [:]
        for (grouping, rows) in split {
            by[grouping] = rows.map { Spent($0.key, $0.model ?? "", $0.totals.tokens / 1000) }.sorted { $0.tokens > $1.tokens }
        }
        by[.task] = spent.tasks.map { Spent($0.title, "", $0.cost.totals.tokens / 1000) }.sorted { $0.tokens > $1.tokens }
        let total = spent.report.total
        return Usage(period: period, tokens: total.tokens / 1000, runs: spent.runs, paid: total.owedMicroUsd, paidIsPartial: !total.isPriced, days: days, by: by,
                     accounts: accounts.filter { !$0.closed }.map { Account($0.account, fee: $0.monthlyMicro.map { dollars($0) + " a month" }) },
                     gaps: (gaps?.runs ?? []).map { Gap($0.run ?? $0.id, $0.reason.words) })
    }
}
