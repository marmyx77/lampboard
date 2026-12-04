import Foundation

/// What the chart and a role's page say of a role (approved mock 4): the lamp,
/// the words beside it, the holds as a list.
public enum CrewWords {

    /// The lamps of a role: a session's, and those only a role has.
    public enum Lamp: String, Sendable, CaseIterable {
        case idle, working, awaiting, waiting, paused, stopped, ghost, off, ready
    }

    /// The colour of the words.
    public enum Tone: String, Sendable { case plain, held, working, awaiting, failed }

    public struct State: Equatable, Sendable {
        public var lamp: Lamp
        public var text: String
        public var tone: Tone
        public init(_ lamp: Lamp, _ text: String, _ tone: Tone = .plain) { self.lamp = lamp; self.text = text; self.tone = tone }
    }

    /// How to write a moment, in the person's own clock.
    public struct Clock: Sendable {
        public var zone: TimeZone
        public init(zone: TimeZone = .current) { self.zone = zone }

        func format(_ date: Date, _ pattern: String) -> String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = zone
            f.dateFormat = pattern
            return f.string(from: date)
        }
        public func hm(_ date: Date) -> String { format(date, "HH:mm") }
        public func hms(_ date: Date) -> String { format(date, "HH:mm:ss") }

        /// «today 02:00», «Yesterday 17:40», «Friday 18:02», «12 November 09:10».
        public func day(_ date: Date, now: Date) -> String {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
            if days == 0 { return "today " + hm(date) }
            if days == 1 { return "Yesterday " + hm(date) }
            if (2..<7).contains(days) { return format(date, "EEEE HH:mm") }
            return format(date, "d MMMM HH:mm")
        }

        /// «today 12:10», «Monday 00:00» within the week; a date when it is later.
        public func next(_ date: Date, now: Date) -> String {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            if calendar.isDate(date, inSameDayAs: now) { return "today " + hm(date) }
            return date.timeIntervalSince(now) < 7 * 86_400 ? format(date, "EEEE HH:mm") : format(date, "d MMMM HH:mm")
        }

        /// When a cap's window starts again: a month on its date («1 December»), the rest as `next`.
        public func again(_ date: Date, window: CostWindow, now: Date) -> String {
            window == .month ? format(date, "d MMMM") : next(date, now: now)
        }
    }

    // MARK: holds

    public static func hold(_ hold: RoleHold, cap: CrewCap? = nil) -> String {
        switch hold {
        case .manual: return "Paused by you"
        case .budget:
            switch cap?.policy.window {
            case .week?, .sevenDays?: return "Weekly cap reached"
            case .month?: return "Monthly cap reached"
            default: return "Cap reached"
            }
        case .stop: return "STOP is on"
        case .projectStop: return "Project paused"
        case .setup: return "Not finished"
        }
    }

    public static func holds(_ role: CrewRole) -> [(hold: RoleHold, text: String)] {
        RoleHold.allCases.filter(role.holds.contains).map { ($0, hold($0, cap: role.cap)) }
    }

    /// «Why it did not run» with no wake skipped (J5): a held role says what holds it,
    /// never that every wake of it ran.
    public static func noSkips(_ role: CrewRole) -> String {
        let held = holds(role).map(\.text)
        guard !held.isEmpty else { return "Every wake of it became a run." }
        return "Held: \(held.joined(separator: ", ")). A wake that comes now waits until that ends; none was skipped."
    }

    /// Why it does not run now, each in the person's words (J3): its cap, its account's quota,
    /// STOP, its project stopped, or paused, whoever paused it. Empty: nothing holds it.
    public static func held(_ role: CrewRole, now: Date = Date(), clock: Clock = Clock()) -> [String] {
        var out = holds(role).map(\.text)
        if let quota = role.quota {
            out.append("Its account's quota is used up: \(quota)" + (role.quotaUntil.map { ", until \(clock.next($0, now: now))" } ?? ""))
        }
        if out.isEmpty, role.state == .paused || role.state == .pausing, role.run?.state.isLive != true { out.append("Paused") }
        return out
    }

    /// Under several holds.
    public static let severalHolds = "It runs again when none of these is left. Resume takes away only yours."

    // MARK: the state

    /// - Parameters:
    ///   - needs, waiting: the title of what it waits on, of the person's or of another's.
    ///   - resting: what a role at rest says.
    public static func state(_ role: CrewRole, needs: String? = nil, waiting: String? = nil, resting: String = "resting",
                             agent: String = "the agent", machine: String = "this machine", clock: Clock = Clock()) -> State {
        switch role.state {
        case .pendingApproval: return State(.ghost, "waiting for your yes", .held)
        case .preparing: return role.error == nil ? State(.waiting, "getting ready", .held) : State(.stopped, "could not be made ready", .failed)
        case .verifying:
            if let error = role.error { return State(.stopped, "test failed · " + CrewFailure(error: error, agent: agent, machine: machine).title, .failed) }
            return role.busy ? State(.waiting, "being tested", .held) : State(.waiting, "waits for its test", .held)
        case .terminating, .cleaningUp: return State(.off, "leaving · waiting for its last run to end")
        case .terminated, .rejected: return State(.off, "left the team")
        case .resuming: return State(.waiting, "starting again…", .held)
        case .pausing where role.run?.state.isLive == true: return State(.waiting, "stopping…", .held)
        case .ready, .paused, .pausing: break
        }
        if let run = role.run, run.stopAskedAt != nil, run.state.isLive { return State(.waiting, "stopping…", .held) }
        let held = CrewWords.held(role, clock: clock)
        if !held.isEmpty { return State(.paused, held.joined(separator: " + "), .held) }
        if let run = role.run, run.state.isLive {
            guard let quiet = CrewWords.quiet(run) else { return State(.working, "working · " + run.title, .working) }
            return State(quiet.red ? .stopped : .working, "quiet for \(quiet.minutes) min · \(run.title)", quiet.red ? .failed : .plain)
        }
        // T-L20: its last run failed, in the engine's fixed words; a run that starts takes it out.
        if role.state == .ready, let error = role.error { return State(.stopped, "error · " + error, .failed) }
        if let needs { return State(.awaiting, "needs you · " + needs, .awaiting) }
        if let waiting { return State(.waiting, "waiting · " + waiting) }
        return State(.idle, resting)
    }

    /// What `lampd role clear` says when a task of the role, held because it could not start, is started again.
    public static let heldStarted = "its task held at its start is started again"
    /// What it says when that task did not start again, before why.
    public static let heldNotStarted = "its task held at its start did not start again"

    /// What the Hub says after «Clear error», from lampd's own words: nothing started, or the task
    /// held at its start started again (or why not), as `lampd role clear` did it.
    public static func cleared(_ words: String?) -> String {
        guard let words else { return "Idle again. Nothing was started." }
        if words.contains(heldStarted) { return "Idle again. Its task held at its start is started again." }
        if let at = words.range(of: heldNotStarted) { return "Idle again. Its task held at its start did not start again" + words[at.upperBound...] }
        return "Idle again. Nothing was started."
    }

    /// Whether a role's page offers «Clear error»: an error that holds it (T-L20, Paperclip's
    /// clear-error), with no run of it going; a role that left or is only proposed has none.
    public static func clears(_ role: CrewRole) -> Bool {
        guard role.error != nil, role.run?.state.isLive != true else { return false }
        return [.ready, .paused, .preparing, .verifying].contains(role.state)
    }

    /// The agent a role's page names in its head: the team's files as they are now (what its Settings
    /// read), else the chart the machine last sent (Mac round, 02/12).
    /// - Parameter adapter: what teams.json starts its runs on (the role page's); it wins over the file (T-L29).
    public static func agentLabel(_ live: String, file: RoleSettings.Agent?, adapter: String? = nil) -> String {
        if let adapter { return adapterLabel(adapter) }
        return AgentChoice(file ?? RoleSettings.Agent(rawValue: live) ?? .claude).label
    }

    /// The name of what a role's runs start on, as teams.json says it (T-L29): an agent by its own
    /// name, another adapter by its.
    public static func adapterLabel(_ adapter: String) -> String {
        if adapter.isEmpty { return AgentChoice(.claude).label }
        if adapter == TaskAdapter.http.rawValue { return "HTTP" }
        // An adapter that is no agent of a CLI is named as teams.json says it: Command, Process.
        if [TaskAdapter.command, .process].map(\.rawValue).contains(adapter) || RoleSettings.Agent(rawValue: adapter) == nil {
            return adapter.prefix(1).uppercased() + adapter.dropFirst()
        }
        return AgentChoice(RoleSettings.Agent(rawValue: adapter) ?? .claude).label
    }

    /// How quiet a run is, when it is worth saying.
    public static func quiet(_ run: CrewRun) -> (minutes: Int, red: Bool)? {
        guard let quiet = run.quiet, let seconds = quiet.seconds, quiet.level == .suspicious || quiet.level == .critical else { return nil }
        return (seconds / 60, quiet.level == .critical)
    }

    /// The line under a role whose boss is kept still; whose chain is broken.
    public static func bossPaused(_ role: CrewRole, names: (String) -> String = { $0 }) -> String? {
        guard role.holds.isEmpty, let boss = role.pausedBosses.first else { return nil }
        return "\(names(boss)), its boss, is paused: what it needs comes to you"
    }

    public static func lost(_ role: CrewRole) -> String? { role.chain == nil ? nil : "Has no boss: choose one before it can be given work" }

    // MARK: the cap's line

    public enum Heat: String, Sendable { case plain, hot, over }

    /// «1.2 M tokens this week of 1.5 M», «cap 400k tokens a week».
    public static func cost(_ role: CrewRole) -> (text: String, heat: Heat)? {
        guard let cap = role.cap else { return nil }
        let p = cap.policy
        let span: String
        switch p.window {
        case .fiveHours: span = "in five hours"
        case .day: span = "today"
        case .sevenDays, .week: span = "this week"
        case .month: span = "this month"
        case .lifetime: span = "so far"
        }
        guard let spent = cap.spent, spent > 0 else {
            let each = p.window == .month ? " a month" : p.window == .lifetime ? "" : p.window == .fiveHours ? " every five hours" : " a week"
            return ("cap \(amount(p.amount, p.metric))\(each)", .plain)
        }
        let heat: Heat = cap.state == "reached" ? .over : cap.state == "warning" ? .hot : .plain
        return ("\(amount(spent, p.metric)) \(span) of \(amount(p.amount, p.metric, unit: false))", heat)
    }

    public static func amount(_ n: Int, _ metric: BudgetPolicy.Metric, unit: Bool = true) -> String {
        switch metric {
        case .tokens: return TeamChange.tokens(n) + (unit ? " tokens" : "")
        case .owed, .worth: return CostTotals.dollars(n)
        case .percent: return "\(n)%"
        }
    }
}

/// A failed test: what is wrong, why, and what mends it (the mock's eight causes).
public struct CrewFailure: Equatable, Sendable {
    public enum Cause: String, Sendable, CaseIterable { case login, model, command, folder, slow, words, env, failed }
    /// The steps of a test, as the page lists them.
    public static let steps = ["Folder", "Program", "Account", "Model", "Says hello"]

    public var cause: Cause
    public var title: String
    /// The button that mends it; nil when nothing on this page does.
    public var fix: String?

    public init(cause: Cause, agent: String, machine: String) {
        self.cause = cause
        let agent = agent.isEmpty ? "The agent" : agent
        switch cause {
        case .login: title = "\(agent) on \(machine) is not logged in"; fix = nil
        case .model: title = "The model is not available to this account"; fix = nil
        case .command: title = "The program of \(agent) is not on \(machine)"; fix = nil
        case .folder: title = "The folder is not there"; fix = nil
        case .slow: title = "It did not answer in 45 seconds"; fix = nil
        case .words: title = "It answered something else"; fix = "Open its terminal"
        case .env: title = "The test could not run"; fix = nil
        case .failed: title = "The test did not pass"; fix = nil
        }
    }

    /// From the engine's fixed words (`RoleFailure.words`).
    public init(error: String, agent: String, machine: String) {
        guard let failure = RoleFailure.allCases.first(where: { error.contains($0.words) }) else {
            self.init(cause: .failed, agent: agent, machine: machine)
            return
        }
        self.init(failure, agent: agent, machine: machine)
    }

    public init(_ failure: RoleFailure, agent: String, machine: String) {
        let cause: Cause
        switch failure {
        case .signIn: cause = .login
        case .modelUnavailable: cause = .model
        case .commandUnavailable: cause = .command
        case .folderInvalid: cause = .folder
        case .timedOut: cause = .slow
        case .unexpectedOutput: cause = .words
        case .testFailed: cause = .failed
        case .environmentUnavailable: cause = .env
        }
        self.init(cause: cause, agent: agent, machine: machine)
    }

    /// Which step of the test it is of.
    public var step: Int {
        switch cause {
        case .folder: return 0
        case .command: return 1
        case .login: return 2
        case .model: return 3
        case .slow, .words, .env, .failed: return 4
        }
    }
}
