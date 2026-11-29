// Follows Paperclip's server/src/services/question-pattern-validation.ts at dadbc495: a
// pattern never runs where it cannot be stopped. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a process of this lampd instead of a worker thread. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// The patterns of a form's answers, matched by a child of this very `lampd` that is
/// killed when its time is up: a pattern that backtracks takes nothing with it.
public enum PatternChild {

    public static let deadline: TimeInterval = 1
    /// At once, in one `lampd`.
    static let most = 4
    nonisolated(unsafe) private static var running = 0
    private static let lock = NSLock()

    // theirs: server/src/services/question-pattern-validation.ts#validateQuestionPatterns at dadbc495
    /// Why the answers are not taken, or nil. No checks, no child.
    public static func refusal(_ checks: [PatternCheck], tool: String = own, deadline: TimeInterval = deadline) -> String? {
        guard !checks.isEmpty else { return nil }
        guard enter() else { return "Question format validation is busy; try again" }
        defer { leave() }
        do {
            let out = try Command.run(tool, ["pattern"], deadline: deadline, capturingStandardError: false, input: JSONEncoder().encode(checks))
            guard out.succeeded else { return "Question format validation stopped before completion" }
            let failed = out.output.trimmed
            return failed.isEmpty ? nil : "Question \(failed) does not match the required format"
        } catch Command.Failure.timedOut {
            return "Question format validation exceeded its time limit"
        } catch {
            return "Question format validation stopped before completion"
        }
    }

    /// This very binary.
    public static var own: String {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe")) ?? CommandLine.arguments[0]
    }

    private static func enter() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard running < most else { return false }
        running += 1
        return true
    }

    private static func leave() {
        lock.lock()
        running -= 1
        lock.unlock()
    }

    /// The child's side: the first question whose text does not match, or nothing.
    public static func child(_ input: Data) -> String? {
        guard let checks = try? JSONDecoder().decode([PatternCheck].self, from: input) else { return nil }
        return checks.first { check in
            guard let pattern = try? NSRegularExpression(pattern: check.pattern) else { return true }
            return pattern.firstMatch(in: check.text, range: NSRange(check.text.startIndex..., in: check.text)) == nil
        }?.question ?? ""
    }
}
