// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/modules/agent-lifecycle/domain/policy.ts at dadbc495
// (`compatibilityStatus`, `assertAgentPurgeAllowed`). MIT, Copyright (c) 2025
// Paperclip AI. Changed: the table itself is the contract's (`RoleState`). See
// Ported/PAPERCLIP.md.
import Foundation

/// The life of a role of a team (T-L01): asked for, prepared, tried, ready; paused
/// and back; ended. The table is `RoleState`'s, in the engine's contract.
public enum RoleLifecycle {

    public typealias State = RoleState
    public typealias Command = RoleState.Command

    /// The role's work, beside its life.
    public enum Work: String, Codable, Sendable, CaseIterable { case idle, running, error }

    /// What a person reads of both.
    public enum Status: String, Codable, Sendable, CaseIterable {
        case pendingApproval = "pending_approval"
        case idle, running, error, paused, terminated
    }

    public struct Conflict: Error, Equatable, CustomStringConvertible {
        public var description: String
        public init(_ description: String) { self.description = description }
    }

    // theirs: server/src/modules/agent-lifecycle/domain/policy.ts#transition at dadbc495
    /// The next state, the same one, or why not.
    /// - Parameter back: where a resume goes when it is complete.
    public static func transition(_ state: State, _ command: Command, back: State = .ready) -> Result<State, Conflict> {
        switch state.after(command, resumeState: back) {
        case .to(let next): return .success(next)
        case .same: return .success(state)
        case .refused(let why): return .failure(Conflict(why))
        }
    }

    // theirs: server/src/modules/agent-lifecycle/domain/policy.ts#compatibilityStatus at dadbc495
    public static func status(_ state: State, work: Work = .idle) -> Status { Status(rawValue: state.shown(execution: work.rawValue)) ?? .idle }

    // theirs: server/src/modules/agent-lifecycle/domain/policy.ts#assertAgentPurgeAllowed at dadbc495
    /// A role is taken off the books only once it is over.
    public static func purgeRefusal(_ state: State) -> Conflict? {
        state.mayBePurged ? nil : Conflict("a role is removed for good only after its end is complete")
    }

    /// The commands that take a role from one state to another, the fewest there
    /// are, two at most: a hold met on the way is a move of its own.
    public static func path(from: State, to: State) -> [(command: Command, back: State)]? {
        if from == to { return [] }
        let commands: [Command] = [.approve, .reject, .pause, .resume, .terminate, .complete]
        func steps(_ state: State) -> [(Command, State, State)] {
            commands.flatMap { command -> [(Command, State, State)] in
                [State.ready, .preparing, .verifying].compactMap { back in
                    if case .to(let next) = state.after(command, resumeState: back) { return (command, back, next) }
                    return nil
                }
            }
        }
        if let one = steps(from).first(where: { $0.2 == to }) { return [(one.0, one.1)] }
        for first in steps(from) {
            if let second = steps(first.2).first(where: { $0.2 == to }) { return [(first.0, first.1), (second.0, second.1)] }
        }
        return nil
    }
}

extension RoleState {
    /// Something is to be done before it stands still.
    public var isPending: Bool { isWorkPending }
    /// It is ending or ended: no hold, no run, no name in the team.
    public var isEnding: Bool { [.terminating, .cleaningUp, .terminated, .rejected].contains(self) }
}
