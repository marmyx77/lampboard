import Foundation
import LampBoardCore

/// One task the executor knows (§10, the `tasks` table): its spec, who started
/// it, the team it wakes for, and where it stands. The latest line for an id wins.
public struct TaskRecord: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        /// Written, a run on its way.
        case ready
        /// It waits on the person: no process is alive (`defer`); `task resume` starts it again.
        case deferred
        /// Held by a cap, or a quota: `task resume` starts it again.
        case suspended
        case done
        case failed
        /// Its start or its run was cut short: it may have run, it may not. Never started again by itself.
        case unknown
        /// Dropped on the person's word from its card («Drop it»): never started again, by anybody.
        case dropped
    }

    public enum Origin: String, Codable, Sendable {
        /// The person started it.
        case person
        /// A rule did: a director's wake, a timer. Counted against the cumulative cap.
        case auto
    }

    public struct TeamRef: Codable, Equatable, Sendable {
        public var project: String
        public var role: String
        public init(project: String, role: String) {
            self.project = project
            self.role = role
        }
    }

    public var id: String
    public var spec: TaskSpec
    public var origin: Origin
    public var team: TeamRef?
    public var status: Status
    public var reason: String?
    /// The items it waits on, when deferred.
    public var waitingOn: [String]
    /// A rotation: the session it left, relinked to the new one when the run ends.
    public var rotatedFrom: String?
    /// A fingerprint of CLAUDE.md and AGENTS.md when its session started (`SessionRotation`).
    public var instructionsAtStart: String?
    /// The item it works on; an older `lampd` passes over it.
    public var item: String?
    public var at: Date

    public init(id: String, spec: TaskSpec, origin: Origin, team: TeamRef? = nil, status: Status, reason: String? = nil,
                waitingOn: [String] = [], rotatedFrom: String? = nil, instructionsAtStart: String? = nil, item: String? = nil, at: Date) {
        self.id = id
        self.spec = spec
        self.origin = origin
        self.team = team
        self.status = status
        self.reason = reason
        self.waitingOn = waitingOn
        self.rotatedFrom = rotatedFrom
        self.instructionsAtStart = instructionsAtStart
        self.item = item
        self.at = at
    }
}
