import Foundation
import LampBoardCore

/// One run of a task (§10, the `task_runs` table). Its row is written before
/// `systemd-run` is called, and each phase after it is a new line.
public struct TaskRunRecord: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable {
        /// Written before the launch: if nothing follows, the launch never said how it went.
        case launching
        case launched
        case started
        case finished
        case launchFailed = "launch_failed"
        /// `systemd-run` did not answer in time: the run may exist. Never launched again by itself.
        case launchTimedOut = "launch_timed_out"
        /// Never said it ended, long past its deadline.
        case lost

        public var isLive: Bool { self == .launching || self == .launched || self == .started }
    }

    public var task: String
    public var run: Int
    public var unit: String
    public var phase: Phase
    public var at: Date
    public var account: String
    public var outcome: TaskOutcome?
    public var failure: TaskFailure?
    public var session: String?
    public var tokens: TaskTokens?
    public var costUsd: Double?
    public var items: [String]
    public var detail: String?
    /// What the run left beside its answer.
    public var evidence: RunEvidence?

    public init(task: String, run: Int, unit: String, phase: Phase, at: Date, account: String,
                outcome: TaskOutcome? = nil, failure: TaskFailure? = nil, session: String? = nil, tokens: TaskTokens? = nil,
                costUsd: Double? = nil, items: [String] = [], detail: String? = nil, evidence: RunEvidence? = nil) {
        self.task = task
        self.run = run
        self.unit = unit
        self.phase = phase
        self.at = at
        self.account = account
        self.outcome = outcome
        self.failure = failure
        self.session = session
        self.tokens = tokens
        self.costUsd = costUsd
        self.items = items
        self.detail = detail
        self.evidence = evidence
    }

    /// The spending a cap counts: the dollars said, else the tokens counted.
    public var spend: ExecutorCaps.Spend? {
        guard phase == .finished || (phase == .lost && tokens != nil) else { return nil }
        return ExecutorCaps.Spend(at: at, usd: costUsd, tokens: tokens?.total ?? 0)
    }
}
