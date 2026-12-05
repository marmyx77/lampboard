import Foundation

/// Where the run of a project's first task stands, as its chat says it (J2). The chat said
/// «chief is reading» whatever became of the run: a launch that failed, a login run out, a
/// run stopped or out of time all read as reading for ever. «Reading» is said only while a
/// run is queued or going; everything else is said as what it is, with the step out of it.
public struct InterviewRun: Codable, Sendable, Equatable {

    public enum Phase: String, Codable, Sendable, CaseIterable {
        /// A run is queued, or going: the role is reading.
        case reading
        /// lampd holds it (`InterviewHold`): a spent account, a cap, a pause, STOP, the person's answer.
        case held
        /// Its run ended badly, or never started: said why, with «Try again».
        case failed
        /// Its run ended well and asked nothing: the person writes below.
        case ended
    }

    /// Why it failed, from lampd's own class of the failure, in the person's words.
    public enum Failure: String, Codable, Sendable, CaseIterable {
        /// The unit never started: nothing ran.
        case launch
        /// The account's login has to be renewed.
        case login
        /// The account had no credit left.
        case quota
        /// Somebody stopped it.
        case stopped
        /// It ran out of time.
        case timedOut
        /// It ended with an error of its own.
        case crashed
        /// lampd lost it: it may not have finished.
        case cutShort
        /// The person dropped it: nothing starts it again.
        case dropped
        /// lampd never started it.
        case notStarted
    }

    public var phase: Phase
    public var failure: Failure?
    /// For a start lampd refused: why, in a clause (its folder is not there, say), so that the
    /// chat names it rather than say the run «was stopped» (Mac round, 04/12).
    public var why: String?

    public init(phase: Phase, failure: Failure? = nil, why: String? = nil) { (self.phase, self.failure, self.why) = (phase, failure, why) }

    /// lampd's codes of a queued run it refused to start, the reason kept as its detail.
    static let refusedCodes: Set<String> = ["queued_run_claim_rejected", "workspace_validation_failed"]

    /// The run states in which the role is really reading: queued, starting, going, its end being read.
    public static let readingStates: Set<RunState> = [.queued, .launching, .launched, .launchUnsure, .running, .settling]

    /// From what lampd knows: the task's status, its last run's state, and the class of the last
    /// failure among its runs (`RunErrorClass`, or lampd's own code: `launch_failed`, `never_started`).
    /// - Parameter held: whether `InterviewHold` holds it; a hold is said before anything else.
    public static func of(status: String?, run: String?, code: String?, held: Bool, detail: String? = nil) -> InterviewRun {
        if held || status == "suspended" || status == "deferred" { return InterviewRun(phase: .held) }
        if let code, refusedCodes.contains(code), status != "done", let detail, !detail.isEmpty,
           run.flatMap(RunState.init(rawValue:)).map(readingStates.contains) != true {
            return InterviewRun(phase: .failed, failure: .launch, why: detail)
        }
        let state = run.flatMap(RunState.init(rawValue:))
        switch status {
        case nil: return InterviewRun(phase: .failed, failure: .notStarted)
        case "dropped": return InterviewRun(phase: .failed, failure: .dropped)
        case "done": return InterviewRun(phase: .ended)
        case "ready":
            guard let state else { return InterviewRun(phase: .failed, failure: .notStarted) }
            if readingStates.contains(state) { return InterviewRun(phase: .reading) }
            if state == .succeeded { return InterviewRun(phase: .ended) }
            return InterviewRun(phase: .failed, failure: failure(state, code))
        case "unknown": return InterviewRun(phase: .failed, failure: code == nil ? .cutShort : failure(state, code))
        default: return InterviewRun(phase: .failed, failure: failure(state, code))
        }
    }

    /// lampd's class of a run that did not end well, as the person hears it.
    static func failure(_ state: RunState?, _ code: String?) -> Failure {
        switch code {
        case "launch_failed", "never_started", RunErrorClass.couldNotStart.rawValue: return .launch
        case RunErrorClass.loginRequired.rawValue, RunErrorClass.accountAction.rawValue: return .login
        case RunErrorClass.quota.rawValue, RunErrorClass.quotaAction.rawValue, RunErrorClass.modelQuota.rawValue: return .quota
        case RunErrorClass.timeout.rawValue, RunErrorClass.inactivity.rawValue: return .timedOut
        default: break
        }
        switch state {
        case .timedOut?: return .timedOut
        case .cancelled?, .stopping?: return .stopped
        case .interrupted?, .unknown?: return .cutShort
        default: return .crashed
        }
    }

    public struct Words: Equatable, Sendable {
        public var title: String
        public var text: String
        /// «Try again»: lampd's retry of its run.
        public var tryAgain: Bool
        /// The account picker beside it: a login or a credit to change.
        public var pickAccount: Bool
    }

    /// What the chat says in place of «reading»; nil while it reads, or while a hold says it.
    public func words(role: String) -> Words? {
        switch phase {
        case .reading, .held: return nil
        case .ended:
            return Words(title: "\(role) finished", text: "Its run ended without asking anything. Write below, and it reads you.", tryAgain: false, pickAccount: false)
        case .failed: break
        }
        func said(_ title: String, _ text: String) -> Words {
            Words(title: title, text: text, tryAgain: failure != .dropped, pickAccount: failure == .login || failure == .quota)
        }
        switch failure ?? .crashed {
        case .launch where why != nil:
            return said("\(role) could not start", "Its run was not started: \(why ?? ""). Put it right, then try again.")
        case .launch: return said("\(role) could not start", "Its run did not start on this machine. Try again; if it fails the same way, the machine's doctor says why.")
        case .login: return said("\(role)'s login needs renewing", "Its account is signed out. Sign it in again on this machine, or pick another account, then try again.")
        case .quota: return said("\(role) has no credit left", "Its account is used up for now. Pick another account, or try again later.")
        case .stopped: return said("\(role) was stopped", "Its run was stopped before it asked anything.")
        case .timedOut: return said("\(role) ran out of time", "Its run took too long and was ended before it asked anything.")
        case .crashed: return said("\(role) stopped with an error", "Its run ended with an error before it asked anything.")
        case .cutShort: return said("\(role) was cut short", "lampd lost its run: it may not have finished.")
        case .dropped: return said("You dropped it", "Its run is not started again. Write below to talk to \(role).")
        case .notStarted: return said("\(role) has not started", "lampd has not started its run.")
        }
    }
}

extension InterviewWire {

    /// The card the chat shows for it now, from its stage and its role's run (J2).
    public enum Card: Equatable, Sendable {
        /// lampd holds its run: why, and the step.
        case held(InterviewHold)
        /// Its run failed, or ended asking nothing: why, «Try again».
        case failed(InterviewRun.Words)
        /// A run is queued or going.
        case reading
        case questions, proposal, refused
        /// What the person approved is being made.
        case creating
        case made
    }

    public var card: Card {
        switch stage {
        case .open:
            if let hold { return .held(hold) }
            if let said = run?.words(role: role) { return .failed(said) }
            return .reading
        case .questions: return .questions
        case .proposal, .aside: return .proposal
        case .refused: return .refused
        case .making:
            if let hold { return .held(hold) }
            // Its run failed while it made what was approved: said, with «Try again», never «Creating».
            if run?.phase == .failed, let said = run?.words(role: role) { return .failed(said) }
            return .creating
        case .made: return .made
        }
    }
}
