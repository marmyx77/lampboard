// Follows Paperclip's packages/adapter-utils/src/server-utils.ts at dadbc495, the recovery
// contract of `renderPaperclipWakePrompt`. MIT, Copyright (c) 2025 Paperclip AI. Changed:
// LampBoard's words and verbs; who is asked is a role or the person. See Ported/PAPERCLIP.md.
import Foundation

/// What a run started to recover another reads, by cause (A-M17): its own contract in the
/// place of the general one, and the work first.
public enum RecoveryWords {

    public static let leadWithWork = "Do not narrate the recovery in your answer — at most one short sentence; lead with the work."

    public enum Cause: Sendable, Equatable {
        case processLost, missingState, providerQuota, silent, workspace, stranded

        /// The contract's `errorCode`s and Paperclip's names, read into the six.
        public init(_ name: String) {
            switch name {
            case "process_lost": self = .processLost
            case "successful_run_missing_state", "successful_run_missing_issue_disposition": self = .missingState
            case "provider_quota": self = .providerQuota
            case "codex_output_inactivity_monitor", "output_inactivity": self = .silent
            case "workspace_validation_failed": self = .workspace
            default: self = .stranded
            }
        }
    }

    public struct Recovery: Sendable, Equatable {
        public var cause: String
        public var failure: String?
        public var owner: String?
        public var attempt: Int?
        public var maxAttempts: Int?
        public var nextAction: String?

        public init(cause: String, failure: String? = nil, owner: String? = nil, attempt: Int? = nil, maxAttempts: Int? = nil, nextAction: String? = nil) {
            self.cause = cause
            self.failure = failure
            self.owner = owner
            self.attempt = attempt
            self.maxAttempts = maxAttempts
            self.nextAction = nextAction
        }
    }

    // theirs: packages/adapter-utils/src/server-utils.ts#renderPaperclipWakePrompt at dadbc495
    public static func contract(_ r: Recovery) -> String {
        let cause = Cause(r.cause), owner = r.owner ?? "who had it"
        var lines = ["Recovery contract: your job is to RECOVER this task, not to do the work. Do not produce the deliverable yourself.",
                     "Cause-specific instruction: \(instruction(cause, r, owner))"]
        if cause != .missingState {
            lines.append("Say how it ended in lampd item resolve's --result. Anything you write on the item is at most three lines (cause → what you did → hand-back). "
                         + "No headings, no run-by-run narrative.")
        }
        lines.append("In order of preference: (1) send it back to \(owner) with what to do again; (2) fix the runtime, the adapter or the folder, then send it back; "
                     + "(3) give it to another role with the right work; (4) hand it to the person, as an item.")
        let line = WakePrompt.line
        lines += ["- recovery cause: \(line(r.cause))", "- failure summary: \(line(r.failure ?? "unknown"))", "- original owner: \(line(owner))",
                  "- recovery attempt: \(r.attempt.map(String.init) ?? "unknown")\(r.maxAttempts.map { "/\($0)" } ?? "")", "- next action: \(line(r.nextAction ?? "unknown"))"]
        return lines.joined(separator: "\n")
    }

    /// The same cause's instruction for its own owner going on with its own work: no contract
    /// to recover somebody else's, the work first (A-M17).
    public static func continuing(_ r: Recovery) -> String {
        let cause = Cause(r.cause)
        var lines = [instruction(cause, r, r.owner ?? "you")]
        if cause != .missingState, !lines[0].contains(leadWithWork) { lines.append(leadWithWork) }
        if let attempt = r.attempt { lines.append("- attempt: \(attempt)\(r.maxAttempts.map { "/\($0)" } ?? "")") }
        return lines.joined(separator: "\n")
    }

    private static func instruction(_ cause: Cause, _ r: Recovery, _ owner: String) -> String {
        switch cause {
        case .processLost:
            return "Your previous run on this task was lost (\(r.failure ?? "no failure summary available")). Try again — resume from durable progress; "
                + "don't redo completed steps. " + leadWithWork
        case .missingState:
            return "Your run completed but left no final disposition. Say how the work stands and settle it (done, waiting on the person with its item, blocked with who removes it). "
                + "Do not start new work."
        case .providerQuota:
            return "Check that the wait for the provider's reset is written, with its time, or say that it is not, then stop. Do not take over the task."
        case .silent:
            return "Your run was stopped because it was silent for too long, likely during a long quiet build or test. Go again from durable progress."
        case .workspace:
            return "Recover the folder (worktree, branch, link), then hand the task back to \(owner) for the actual work. Do not do the deliverable work."
        case .stranded:
            return "Fix the underlying problem (sign-in, configuration, adapter, budget…) so the task can run again, then hand it back to \(owner). "
                + "You DO NOT do the work. Doing it yourself needs a note that says why no owner's road works."
        }
    }

    /// For an owner whose work was given back: one line, and the work.
    public static func restored() -> String { leadWithWork }
}
