import Foundation
import LampBoardCore

/// What a run that goes on from another's end reads (A-M04, A-M17): the instruction of its
/// cause in place of the general one, the work first, and the whole brief only where the
/// conversation may not have it.
extension WakeDesk {

    /// The cause a run takes up, by its lane or by the wakes it read; nil for a run of its own.
    static func recoveryCause(run: Engine.Run, wakes: [Engine.Wake]) -> String? {
        let reasons = Set(wakes.map(reason))
        if reasons.contains(.successHandoff) || reasons.contains(.missingComment) { return "successful_run_missing_state" }
        switch run.lane {
        case .restart?: return "process_lost"
        case .transient?, .preparation?, .storage?, .workspaceBusy?: return "process_lost"
        case .quota?: return "provider_quota"
        default: break
        }
        if !reasons.isDisjoint(with: [.processLostRetry, .transientRetry, .continuationNeeded, .assignmentRecovery]) { return "process_lost" }
        return nil
    }

    /// The instruction of a run's cause, with what is known of the end before it; nil for none.
    static func recoveryWords(_ tx: StoreTransaction, run: Engine.Run, wakes: [Engine.Wake], role: String) throws -> String? {
        guard let cause = recoveryCause(run: run, wakes: wakes) else { return nil }
        let previous = try run.predecessor.flatMap { try tx.get(Engine.Run.self, $0) }
            ?? wakes.compactMap { RecoveryDesk.text($0, "previousRun") }.first.flatMap { try tx.get(Engine.Run.self, $0) }
        var failure = previous.flatMap { $0.failure?.detail ?? $0.detail }
        if previous?.errorCode == RunCancellation.shutdownCode { failure = "the machine was shut down under it" }
        let recovery = RecoveryWords.Recovery(cause: cause, failure: failure, owner: role, attempt: run.lane == nil ? nil : run.attempt, nextAction: nil)
        return RecoveryWords.continuing(recovery)
    }

    /// Whether the run reads its piece of work whole: a fresh conversation, a wake that gives
    /// work, or one that takes it up after an end (theirs: selectPaperclipTaskMarkdown).
    static func readsWhole(fresh: Bool, wakes: [Engine.Wake], run: Engine.Run) -> Bool {
        if fresh { return true }
        let reasons = wakes.map(\.reason)
        return reasons.contains { WakePrompt.assigning.contains($0) } || recoveryCause(run: run, wakes: wakes) != nil
    }

    // Follows packages/adapter-utils/src/server-utils.ts (simplifiedEnglishInteractions) at dadbc495.
    /// How to write what the person is asked, when the person turned it on (A-M18).
    static let plainWords = "When you ask the person something (a question, a request, a step only they can take, its options): write it in plain, short English, "
        + "as ASD-STE100 Simplified Technical English does. Say what they need to know to decide, and what happens for each choice. "
        + "This is only for what you ask them; write the rest as you usually do."

    static func plain(_ paths: LampDPaths) -> String? { LampDConfig.load(paths.configFile).config.plainWords ? plainWords : nil }
}
