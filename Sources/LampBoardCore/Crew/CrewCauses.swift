import Foundation

/// The engine's reasons, in a person's words: who woke a run, why one waits, why
/// one did not go. Every reason the engine has is here, so that a new one is
/// seen by its case and not by a person.
public enum CrewCauses {

    /// A role's way of waking, after who did it: «director at 09:19, a message».
    public static func reason(_ reason: WakeReason) -> String {
        switch reason {
        case .itemBlocked: return "a blocked item"
        case .problemBroken: return "something broken"
        case .problemBack: return "something back"
        case .itemPassedOn: return "an item passed on to it"
        case .itemGiven, .assigned: return "an item given to it"
        case .itemDelivered: return "an answer delivered"
        case .deadlineFell: return "a deadline that passed"
        case .personAnswered, .decisionResolved, .interactionResolved: return "your answer"
        case .interactionPending: return "a request to it"
        case .personMessage: return "your message"
        case .roleAsked: return "its own ask"
        case .digest: return "the digest"
        case .timer: return "its timer"
        case .taskResumed: return "you, to go on"
        case .taskRetry, .retryFailedRun: return "you, to try again"
        case .commented: return "a comment"
        case .blockersResolved: return "what it waited for, done"
        case .childrenCompleted: return "the work under it, done"
        case .blockerStalled: return "what it waits for, stuck"
        case .approvalApproved: return "a yes"
        case .reviewRequested: return "a review asked"
        case .approvalRequested: return "a yes asked"
        case .changesRequested: return "changes asked"
        case .continuationNeeded, .livenessContinuation, .successHandoff: return "work not finished"
        case .assignmentRecovery, .reviewParticipantRecovery, .graphBackstop, .recoveryRestored: return "work nobody had"
        case .transientRetry, .maxTurnsRetry, .providerLimitRetry, .workspaceBusyRetry, .processLostRetry: return "another try"
        case .missingComment: return "a run that said nothing"
        case .monitorDue: return "a check"
        case .watchdogReview: return "the work it watches has stopped"
        case .routine: return "a routine"
        }
    }

    /// Who asked for a wake.
    public static func actor(kind: String, name: String) -> String {
        switch kind {
        case "person": return "you"
        case "role": return name.split(separator: "/").last.map(String.init) ?? name
        default: return "LampBoard"
        }
    }

    /// Why a wake waits.
    public static func hold(_ hold: WakeAdmission.Hold?, role: String) -> String {
        switch hold {
        case nil, .gathering?: return "Starts at the next look"
        case .stopped?: return "Waits: STOP is on"
        case .budget?: return "Waits: \(role) reached its cap"
        case .paused?: return "Waits: \(role) is paused"
        case .quota?: return "Waits: the account's limit"
        case .running?: return "After the run in progress"
        case .minInterval?: return "Waits: too soon after the last run"
        case .cooldown?: return "Waits: the last runs moved nothing"
        case .dailyCap?: return "Waits: enough runs for today"
        case .retryOff?: return "Not tried again by itself: run it when you want"
        case .stoppedByPerson?: return "You stopped it: it goes when you ask"
        case .startLost?: return "Waits: it could not start, too many times"
        case .behind?: return "After what you asked before it"
        case .itemHeld?: return "Waits: its work is in another run's hands"
        case .automaticOff?: return "Waits: this team's roles do not start by themselves"
        case .interrupted?: return "Told with your next message"
        case .dependency?: return "Waits: its work waits for others"
        case .rolesOff?: return "Waits: this team's roles do not start by themselves"
        }
    }

    /// Why a wake was not a run.
    public static func skip(_ skip: WakeAdmission.Skip) -> String {
        switch skip {
        case .projectInactive: return "Its project is not active"
        case .itemRequired: return "It had no item to work on"
        case .notInvokable: return "It could not be run then"
        case .timerDisabled: return "Its timer is off"
        case .onDemandDisabled: return "It is not woken by hand"
        case .noWork: return "Nothing to do, so not woken"
        case .dependencyUnchanged: return "What it waits for had not changed"
        case .anotherTeam: return "Asked by a run of another team"
        }
    }

    public static func skip(raw: String?) -> String { raw.flatMap(WakeAdmission.Skip.init).map { skip($0) } ?? "It did not run" }
}
