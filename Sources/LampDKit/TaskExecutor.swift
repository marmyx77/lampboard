import Foundation
import LampBoardCore

/// The full executor (§10, §13 step 7): a task becomes a row, then a transient
/// unit; the unit runs `lampd task exec`, which runs the adapter, writes the
/// result, the Registro's items and the team's `done`. The row is written
/// before `systemd-run`; a start that times out, or a run that never says it
/// ended, is never started again by itself. A task that waits on the person
/// keeps no process alive (`defer`); `task resume` starts it again. Above a
/// cap it is suspended with one item (`ExecutorCaps`).
public struct TaskExecutor {

    public static let unitPrefix = "lampboard-task-"
    /// The unit of a run that something else runs: `lampd team wake` said so, and `team done` ends it.
    static let externalUnit = "external"
    /// How long past its deadline a run that never said it ended is given up.
    public static let lostAfter: TimeInterval = 600

    public let paths: LampDPaths
    public var launcher: UnitLauncher
    /// The `lampd` the unit runs.
    public var selfPath: String
    public var settings: ExecutorCaps.Settings
    /// The account's windows for a task: injected, so that a test never asks the provider.
    public var windows: (TaskSpec) -> ExecutorCaps.Windows
    /// What the unit's process gets of this one's environment.
    public var environment: [String: String]
    public var deadline: TimeInterval
    /// Who asks about the plan a run leaves.
    /// What a run never sees of lampd: bubblewrap, or no grant and no steering (E-E5, E-X5).
    public var mask = RunMask.live
    public var plan = RunPlan.none
    /// What is left of a conversation, for a fresh one to start from; nil for none.
    public var history: ((String) -> String?)?
    /// The skills a task's runs have, from where the person keeps them; injected,
    /// since who gives a role its skills is not who runs it.
    public var skills: (TaskRecord) -> [RunBundle.Skill] = { _ in [] }
    /// The grace, the inactivity limit and the rest of a run's process.
    public var limits = RunLimits()
    /// Looks at a run's unit and stops it.
    public var control: UnitControl = NoUnitControl()
    /// This boot of the machine.
    public var bootId: String? = BootId.current()
    /// What systemd calls the unit this process is, when it is one.
    public var invocation: String?
    /// What can be told of the process a run spawned, when something recorded it: one that
    /// is alive, or that nobody can tell, is never called gone, whatever systemd says. Gone
    /// is no proof that the run is over: its own exec outlives it to write the end.
    public var spawned: (Engine.Run) -> RunIdentity.Verdict? = { _ in nil }
    /// Ends the process of a run that is over in fact (E-M3); another only in a check.
    public var cleanup = RunProcessCleanup.live()
    /// lampd is closing: what is queued stays queued (E-Q12).
    public var draining: () -> Bool = { EngineDrain.isOn }
    /// Why a role may not run now, as its life says (lane 3: `RoleGate`); nil when it may.
    /// What its row in the store says is asked whatever this answers.
    public var roleGate: (_ project: String, _ role: String) -> String? = { _, _ in nil }
    /// What a role reads before anything else, its own files (lane 3: `RoleFiles.preamble`),
    /// and the project's goal, said at every wake: a figure of it that moves begins no new
    /// session. Read outside every transaction.
    public var preamble: (TaskRecord) -> String? = { _ in nil }
    public var goal: (String) -> String? = { _ in nil }
    /// A task's own goal, by its item (T-G02): carried before its project's.
    public var itemGoal: (String) -> TaskGoal? = { _ in nil }
    /// The brakes there are, for retries (`RetrySwitch`); another set only in a check.
    package var brakes = RetrySwitch.built
    /// The dice of a retry's delay.
    package var dice: () -> Double = { Double.random(in: 0...1) }
    /// The agents it can run, and the private origins they may be asked at.
    /// False in a process that is not lampd's service (the Mac's link over ssh, a command line):
    /// a run is written queued and the service starts it, so its unit is the service's, made
    /// where the user's systemd is reachable (J2: over ssh there is often no XDG_RUNTIME_DIR).
    public var dispatches = true
    public var agents: Agents = .builtIn
    public var origins: Set<String> = []

    public init(paths: LampDPaths, launcher: UnitLauncher, selfPath: String, settings: ExecutorCaps.Settings = .init(),
                windows: @escaping (TaskSpec) -> ExecutorCaps.Windows, environment: [String: String] = [:],
                deadline: TimeInterval = TaskRunner.defaultDeadline) {
        self.paths = paths
        self.launcher = launcher
        self.selfPath = selfPath
        self.settings = settings
        self.windows = windows
        self.environment = environment
        self.deadline = deadline
    }

    public var ledger: TaskLedger { TaskLedger(paths: paths) }

    public enum Outcome: Equatable, Sendable {
        case launched(run: Int, unit: String)
        case refused(String)
        /// Admitted and waiting: STOP, its role, another run before it.
        case queued(run: Int, reason: String)
        /// Held by a cap or a quota: the item that says so.
        case parked(item: String, reason: String)
        case launchFailed(String)
        case launchTimedOut

        public var line: String {
            switch self {
            case .launched(let run, let unit): return "launched run \(run) as \(unit)"
            case .refused(let why): return why
            case .queued(let run, let why): return "run \(run) is queued: \(why)"
            case .parked(let item, let reason): return "suspended: \(reason) (item \(item))"
            case .launchFailed(let why): return "the launch failed: \(why)"
            case .launchTimedOut: return "systemd-run did not answer: the run may exist, and is never started again by itself"
            }
        }

        /// `lampd task start`'s exit: 0 launched, 3 held, 1 otherwise.
        public var exitCode: Int32 {
            switch self {
            case .launched: return 0
            case .parked, .queued: return 3
            default: return 1
            }
        }
    }

    /// A task id is a unit name's tail: letters, digits, `.`, `_`, `-`.
    public static func validId(_ id: String) -> Bool {
        guard (1...80).contains(id.count), let first = id.first, first.isLetter || first.isNumber else { return false }
        return id.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "." || $0 == "_" || $0 == "-" }
    }

    public static func unitName(_ id: String) -> String { unitPrefix + id }

    /// Whose spending a task's runs are: the adapter and its account.
    /// The one form of a Claude account's key, as its runs are stored and its limits read: «claude:default»,
    /// never the team's bare name «default» (J2: the role page asked by the name and found no hold).
    public static func accountKey(claude configDir: String?) -> String { CostAccounts.claude(configDir) }

    /// A team's account as its runs are stored: what its quota and caps are read by.
    public static func accountKey(team: TeamsConfig.Team) -> String { accountKey(claude: team.configDir) }

    public static func accountKey(_ spec: TaskSpec) -> String {
        // The folder and the name: adapters are often each a `run` in a folder of their own.
        func executable() -> String { (spec.command ?? "").split(separator: "/").suffix(2).joined(separator: "/") }
        switch spec.adapter {
        case .claude: return accountKey(claude: spec.configDir)
        case .command, .process: return "\(spec.adapter.rawValue):" + executable()
        case .http:
            guard case .success(let endpoint) = AgentAddress.endpoint(spec.text("url")) else { return "http:" }
            return "http:" + endpoint.origin
        default: return "\(spec.adapter.rawValue):" + TaskRunner.account(spec)
        }
    }

    /// The project a task's items belong to.
    static func project(_ record: TaskRecord) -> String {
        record.team?.project ?? (record.spec.folder as NSString).lastPathComponent
    }
}
