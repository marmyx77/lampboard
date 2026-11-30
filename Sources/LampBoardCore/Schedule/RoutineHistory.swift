// Ported from Paperclip (github.com/paperclipai/paperclip),
// ui/src/lib/routine-run-display.ts, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: LampBoard's words for why one was skipped. See Ported/PAPERCLIP.md.
import Foundation

/// What a run says of itself in a list.
public enum RoutineHistory {

    public static let limit = 50

    /// Why one that was due did not run, by the word it is kept under.
    static let skipped: [String: String] = [
        "no_external_activity": "Skipped: nothing changed since the last one",
        "paused": "Skipped: it was paused",
        "stopped": "Skipped: STOP was on",
        "project_paused": "Skipped: the project was paused",
        "asleep": "Skipped: the machine was off at that time",
        "running": "Skipped: the one before was still going",
    ]

    static func words(_ value: RoutineValue) -> String {
        if case .text(let s) = value { return "\"\(s)\"" }
        return value.words
    }

    /// The line under a run: why it failed, why it was skipped, or its values.
    // theirs: ui/src/lib/routine-run-display.ts#runRowSubtitle at dadbc495
    public static func subtitle(state: RoutineRunState, reason: String?, values: [String: RoutineValue]?, variables: [RoutineVariable]) -> String {
        let reason = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        if state == .failed { return reason.flatMap { $0.isEmpty ? nil : $0 } ?? "Run failed" }
        if state == .skipped, let said = reason.flatMap({ skipped[$0] }) { return said }
        return variables.compactMap { v in values?[v.name].map { "\(v.name)=\(words($0))" } }.joined(separator: ", ")
    }

    /// A trigger's name, when it is more than its kind said again.
    // theirs: ui/src/lib/routine-run-display.ts#dedupedTriggerLabel at dadbc495
    public static func label(_ label: String?, kind: String?) -> String? {
        guard let label = label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty, label != kind else { return nil }
        return label
    }

    /// The word a list shows for a run.
    public enum Word: String, Codable, Sendable { case waiting, running, finished, silent = "did_not_report", joined, skipped, failed, notStarted = "not_started", refused, test }

    public static func word(_ state: RoutineRunState, item: String?, live: Bool) -> Word {
        switch state {
        case .received: return .waiting
        case .itemCreated: return live ? .running : .waiting
        case .coalesced: return .joined
        case .skipped: return .skipped
        case .completed: return .finished
        case .failed: return item == nil ? .notStarted : .failed
        }
    }
}
