import Foundation
import LampBoardCore

/// Whoever asks the person about the plan a run leaves (A-I43): told when the run
/// begins and when it ends. Injected; nobody by default, and then nothing is done.
///
/// `ended` is told of every run that was told it began, at least once and maybe
/// twice: by its `exec`, whatever the end — one that failed to start, was stopped or
/// killed too — or, when `exec` itself was killed between the two, by whoever proves
/// it dead. So a pair is never left open for longer than it takes to be proved; a
/// machine nobody looks at keeps it open.
///
/// A plan the person changes while a run works is taken for the run's: nothing here
/// can tell one hand from the other.
public struct RunPlan: Sendable {
    public struct End: Sendable, Equatable {
        public var execution: String
        public var run: Int
        public var project: String
        public var role: String?
        public var session: String?
        public var at: Date
    }

    public var began: @Sendable (_ execution: String, _ run: Int, _ spec: TaskSpec) throws -> Void
    public var ended: @Sendable (_ end: End, _ spec: TaskSpec) throws -> Void

    public init(began: @escaping @Sendable (String, Int, TaskSpec) throws -> Void, ended: @escaping @Sendable (End, TaskSpec) throws -> Void) {
        self.began = began
        self.ended = ended
    }

    public static let none = RunPlan(began: { _, _, _ in }, ended: { _, _ in })
}

extension TaskExecutor {
    /// - Returns: why it could not be told: the run goes on, and says it.
    func planBegan(_ record: TaskRecord, run n: Int) -> String? {
        guard record.spec.planFile != nil else { return nil }
        do { try plan.began(record.id, n, record.spec) } catch { return "its plan could not be looked at when it began: \(error)" }
        return nil
    }

    func planEnded(_ record: TaskRecord, run n: Int, session: String?, at: Date) -> String? {
        guard record.spec.planFile != nil else { return nil }
        do {
            try plan.ended(.init(execution: record.id, run: n, project: Self.project(record), role: record.team?.role, session: session, at: at), record.spec)
        } catch { return "its plan could not be looked at when it ended: \(error)" }
        return nil
    }
}
