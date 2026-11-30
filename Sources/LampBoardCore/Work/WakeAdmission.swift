// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495: the order of the
// gates of `enqueueWakeup` in server/src/services/heartbeat/queue.ts (3160-3520, 5110-5180),
// `decideWakeAdmission` of server/src/modules/wake-queue/domain/policy.ts,
// `shouldDeferFollowupWakeForSameIssue` and `shouldQueueFollowupForRunningIssueWake` of
// queue.ts, and `isZombieRun` / `filterZombieCoalesceTarget` of
// server/src/services/heartbeat.ts. MIT, Copyright (c) 2025 Paperclip AI. Changed: one
// pure function over facts; a wake refused by something that passes is held, whoever
// caused it, because here each cause is one wake; issues and companies are a role's and a
// project's. See Ported/PAPERCLIP.md.
import Foundation

/// What a wake does when it comes (E-W4, E-W5): the gates in their order, each
/// answer with its reason.
public enum WakeAdmission {

    /// Why a wake waits. `promotes` names what ends the wait.
    public enum Hold: String, Codable, Sendable, CaseIterable {
        case stopped
        case budget = "budget_blocked"
        case paused
        case quota
        case running
        case gathering
        case minInterval = "min_interval"
        case cooldown
        case dailyCap = "daily_cap"
        /// The run that read it did not end well, and nothing is tried again by itself.
        case retryOff = "retry_off"
        /// The person stopped the run that read it.
        case stoppedByPerson = "stopped_by_person"
        /// Its run never started, too many times in an hour.
        case startLost = "start_lost"
        /// Behind another of the person's own, which has a run of its own.
        case behind
        /// Its piece of work is in another run's hands.
        case itemHeld = "item_held"
        /// lampd made it by itself, and starts nothing by itself yet.
        case automaticOff = "automatic_off"
        /// The run that read it was stopped for another message of the person's: it is told with that one.
        case interrupted
        /// Its piece of work waits for others.
        case dependency
        /// lampd runs no role but a team's director yet.
        case rolesOff = "roles_off"

        /// Only a new cause, or the person, takes it up again.
        public var waitsForAnother: Bool { self == .retryOff || self == .stoppedByPerson || self == .automaticOff || self == .interrupted }
    }

    public enum Skip: String, Codable, Sendable, CaseIterable {
        case projectInactive = "project_inactive"
        case itemRequired = "item_required"
        case notInvokable = "not_invokable"
        case timerDisabled = "timer_disabled"
        case onDemandDisabled = "wake_on_demand_disabled"
        case noWork = "no_work"
        case dependencyUnchanged = "dependency_unchanged"
        /// Asked by a run of another team.
        case anotherTeam = "another_team"
    }

    public enum Verdict: Equatable, Sendable {
        /// A drain is not a skip: it stays as it is.
        case keep
        case skip(Skip)
        case hold(Hold, until: Date?)
        case admit
    }

    /// What is true of the role and its project now.
    public struct Facts: Sendable, Equatable {
        /// lampd itself is closing: nothing is decided.
        public var draining = false
        public var projectActive = true
        public var itemRequired = false
        public var budget: String?
        public var budgetUntil: Date?
        /// Set when nothing here can run the role.
        public var notInvokable: String?
        public var paused: String?
        public var timerOff = false
        public var onDemandOff = false
        /// A timer, and nothing a role could act on.
        public var noWork = false
        public var stopped = false
        public var dependencyUnchanged = false
        public var cooldownUntil: Date?
        public var dailyCapUntil: Date?
        /// The account is at its provider's limit until then (E-L1).
        public var limitUntil: Date?
        public init() {}
    }

    /// The gates, in Paperclip's order.
    // theirs: server/src/services/heartbeat/queue.ts#enqueueWakeup at dadbc495
    // theirs: server/src/modules/wake-queue/domain/policy.ts#decideWakeAdmission at dadbc495
    public static func decide(reason: WakeReason, hasItem: Bool, _ f: Facts) -> Verdict {
        if f.draining { return .keep }
        if !f.projectActive { return .skip(.projectInactive) }
        if f.itemRequired && !hasItem { return .skip(.itemRequired) }
        if f.budget != nil { return .hold(.budget, until: f.budgetUntil) }
        if f.notInvokable != nil { return .skip(.notInvokable) }
        if f.paused != nil { return .hold(.paused, until: nil) }
        if reason == .timer {
            if f.timerOff { return .skip(.timerDisabled) }
        } else if f.onDemandOff {
            return .skip(.onDemandDisabled)
        }
        // A look at the clock, or at nothing in particular, with nothing to look at.
        if f.noWork && (reason == .timer || reason == .digest || reason == .roleAsked) { return .skip(.noWork) }
        if f.stopped { return .hold(.stopped, until: nil) }
        if f.dependencyUnchanged { return .skip(.dependencyUnchanged) }
        if let until = f.cooldownUntil { return .hold(.cooldown, until: until) }
        if let until = f.dailyCapUntil { return .hold(.dailyCap, until: until) }
        if let until = f.limitUntil { return .hold(.quota, until: until) }
        return .admit
    }
}

/// Which run a wake joins (E-W6, E-W7, E-W13).
public enum WakeJoin {

    /// A run of the role that has not ended.
    public struct Target: Equatable, Sendable {
        public var id: String
        public var state: RunState
        /// Something still holds the run: its unit, or the moment it has to show one.
        public var tracked: Bool
        public init(id: String, state: RunState, tracked: Bool = true) {
            self.id = id
            self.state = state
            self.tracked = tracked
        }
    }

    public enum Answer: Equatable, Sendable {
        /// The run takes it: it has not started, so it will read it.
        case join(String)
        /// A run is going and has not read it: it waits for the one behind.
        case behind(String)
        /// A run is going and it brings nothing: that run is its answer.
        case coalesce(String)
        /// Nobody has it: a run of its own.
        case alone
    }

    /// A running row nothing holds is no target: a wake folded into it would be
    /// lost. A run that has not started has no process to lose.
    // theirs: server/src/services/heartbeat.ts#isZombieRun at dadbc495
    public static func isZombie(_ target: Target) -> Bool { target.state.isLive && !target.tracked }
    // theirs: server/src/services/heartbeat.ts#filterZombieCoalesceTarget at dadbc495
    public static func standing(_ target: Target?) -> Target? { target.flatMap { isZombie($0) ? nil : $0 } }

    /// It runs behind the turn that is going, whatever it says: somebody's words,
    /// or a conversation of its own.
    // theirs: server/src/services/heartbeat/queue.ts#shouldDeferFollowupWakeForSameIssue at dadbc495
    public static func defers(behind state: RunState?, sameRole: Bool, comment: Bool, freshSession: Bool) -> Bool {
        sameRole && state?.isLive == true && (comment || freshSession)
    }

    /// New input a turn already going has not read: somebody's words, an answered
    /// request, or a reason that is an event.
    // theirs: server/src/services/heartbeat/queue.ts#shouldQueueFollowupForRunningIssueWake at dadbc495
    public static func followsUp(reason: WakeReason?, comment: Bool, interactionAnswered: Bool) -> Bool {
        comment || interactionAnswered || reason?.carriesNewInput == true
    }

    /// In order: the run queued, the retry scheduled, the run going.
    /// - Parameter manual: the person's own, with words: it never joins.
    public static func target(_ runs: [Target], reason: WakeReason, manual: Bool = false, comment: Bool = false,
                              interactionAnswered: Bool = false, freshSession: Bool = false) -> Answer {
        let standing = runs.filter { !isZombie($0) }
        func first(_ states: [RunState]) -> Target? { standing.first { states.contains($0.state) } }
        let live = first(RunState.live)
        if manual { return (first([.queued]) ?? first([.scheduled]) ?? live).map { .behind($0.id) } ?? .alone }
        if let one = first([.queued]) ?? first([.scheduled]) { return .join(one.id) }
        guard let live else { return .alone }
        if defers(behind: live.state, sameRole: true, comment: comment, freshSession: freshSession)
            || followsUp(reason: reason, comment: comment, interactionAnswered: interactionAnswered) { return .behind(live.id) }
        return .coalesce(live.id)
    }
}
