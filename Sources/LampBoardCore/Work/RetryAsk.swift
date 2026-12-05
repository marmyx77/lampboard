// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/services/task-retry.ts `requestTaskRetry`, its refusals;
// server/src/services/agent-task-retry.ts whole. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: one pure decision over what the store holds; the receipt and the run it makes
// are one write, so there is no receipt without its run. See Ported/PAPERCLIP.md.
import Foundation

/// Somebody asks for a run to be tried again (E-T14, E-T15, E-T16): what they saw, and
/// what stands now.
public enum RetryAsk {

    /// An agent's, of one task, in a day.
    // theirs: server/src/services/agent-task-retry.ts#AGENT_TASK_RETRY_DAILY_CAP at dadbc495
    public static let agentsPerDay = 3

    public struct Receipt: Equatable, Sendable {
        public var key: String
        public var execution: String
        public var observed: String
        /// `person`, or an agent's role.
        public var actor: String
        public var run: String
        public var at: Date
        public init(key: String, execution: String, observed: String, actor: String, run: String, at: Date) {
            self.key = key; self.execution = execution; self.observed = observed; self.actor = actor; self.run = run; self.at = at
        }
    }

    public struct Facts: Equatable, Sendable {
        /// The execution's runs, oldest first.
        public var runs: [Run]
        public var sameKey: Receipt?
        /// The one that answered for the run they saw.
        public var answered: Receipt?
        /// Of agents, of this task, in the last day.
        public var agentsToday = 0
        /// The role the person let ask, for the task's project.
        public var granted: String?
        public struct Run: Equatable, Sendable {
            public var id: String
            public var state: RunState
            public init(_ id: String, _ state: RunState) { self.id = id; self.state = state }
        }
        public init(runs: [Run]) { self.runs = runs }
    }

    public enum Refusal: Error, Equatable, Sendable {
        case keyUsed
        case noSuchRun
        case newerWork(String)
        case stillGoing(String)
        case done
        case unproven
        case notGranted
        case tooMany

        public var words: String {
            switch self {
            case .keyUsed: return "this key was used for something else"
            case .noSuchRun: return "there is no such run"
            case .newerWork(let run): return "\(run) is newer: look at that one"
            case .stillGoing(let run): return "\(run) is still going"
            case .done: return "it ended well: there is nothing to try again"
            case .unproven: return "nobody can prove that it ended: «Go on from there» is the person's word on it"
            case .notGranted: return "only the person may try it again, or the role they said may"
            case .tooMany: return "it was tried again \(agentsPerDay) times in a day by its agents: the person is asked"
            }
        }

        /// No other click changes it.
        // theirs: server/src/services/task-retry.ts#taskRetryRefusal at dadbc495
        public var lasts: Bool {
            switch self {
            case .stillGoing, .tooMany, .unproven: return false
            default: return true
            }
        }
    }

    public enum Answer: Equatable, Sendable {
        /// Asked before: that one's run.
        case already(run: String)
        /// The retry that waits, now.
        case now(run: String)
        /// A run behind the one they saw.
        case make
    }

    // theirs: server/src/services/task-retry.ts#requestTaskRetry at dadbc495
    // theirs: server/src/services/agent-task-retry.ts#requestAgentTaskRetry at dadbc495
    /// - Parameter agent: the role that asks; nil for the person.
    public static func decide(execution: String, observed: String, actor: String, agent: String?, _ f: Facts) -> Result<Answer, Refusal> {
        if let agent, f.granted != agent { return .failure(.notGranted) }
        if let same = f.sameKey {
            guard same.execution == execution, same.actor == actor, same.observed == observed else { return .failure(.keyUsed) }
            return .success(.already(run: same.run))
        }
        guard let index = f.runs.firstIndex(where: { $0.id == observed }) else { return .failure(.noSuchRun) }
        if let answered = f.answered { return .success(.already(run: answered.run)) }
        if agent != nil, f.agentsToday >= agentsPerDay { return .failure(.tooMany) }
        let later = f.runs[(index + 1)...]
        // What they saw failed, and its retry counts down: that is the one they mean.
        if let waiting = later.last, waiting.state == .scheduled, later.count == 1 { return .success(.now(run: waiting.id)) }
        if let newer = later.last(where: { $0.state != .cancelled }) { return .failure(.newerWork(newer.id)) }
        switch f.runs[index].state {
        case .scheduled: return .success(.now(run: observed))
        case .succeeded: return .failure(.done)
        case .unknown: return .failure(.unproven)
        case .failed, .timedOut, .cancelled, .interrupted: return .success(.make)
        default: return .failure(.stillGoing(observed))
        }
    }
}
