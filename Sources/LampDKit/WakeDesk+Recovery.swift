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

    // MARK: A-M05

    /// What woke the run, rendered whole (A-M05): its reason and its work, the comments that woke it
    /// in order and whose (no other: an agent's word that woke nobody is not carried), its parts and
    /// what it waits for, and the requests about it that were answered. Read only where the run is about a piece of work.
    // theirs: packages/adapter-utils/src/server-utils.ts#renderPaperclipWakePrompt at dadbc495
    static func rendered(_ tx: StoreTransaction, run: Engine.Run, entry: RegistroState.Entry, wakes: [Engine.Wake], state: RegistroState, resumed: Bool, since: Date?) throws -> String {
        let id = entry.item.id
        let stamp = { (d: Date) in EngineRowCodec.stamp(d) }
        _ = since
        // The comments that woke it, and no other: Paperclip's wake payload carries the comments of
        // its wake (task-context.ts, the wake's commentIds), never the rest of the thread.
        let woke = Set(wakes.compactMap { RecoveryDesk.text($0, "message") })
        let words = entry.thread.filter { woke.contains($0.message.id) }.map { word -> WakeContext.Word in
            let m = word.message
            return WakeContext.Word(id: m.id, body: m.text, by: m.by == "you" ? "person" : (m.name ?? m.by), at: stamp(m.at), revision: WakePrompt.revision(m.text))
        }
        let work = try tx.get(Engine.Work.self, id)
        let done = try tx.summary(id).map { [$0] } ?? []
        let history = WakeContext.History(task: id, words: [], objective: entry.item.detail.map { .init(text: $0, source: .description, id: id, revision: WakePrompt.revision($0)) }, done: done)
        let reason = wakes.first?.reason ?? WakeReason.assigned.rawValue
        let wake = WakeContext.Wake(reason: reason, task: id, name: entry.item.title, description: entry.item.detail, status: work?.state.rawValue, words: words,
                                    history: history)
        var out = [WakePrompt.render(wake, resumed: resumed, ownsBrief: true)]
        // Its parts, and what it waits for, as they stand.
        let parts = try tx.query("SELECT item FROM workLinks WHERE other = ? AND kind = 'child_of' ORDER BY item", [.text(id)]).compactMap { $0["item"]?.text }
        if !parts.isEmpty {
            out.append("Its parts:\n" + (try parts.map { part in "- \(part): \(try tx.get(Engine.Work.self, part)?.state.rawValue ?? (state[part]?.isOpen == false ? "done" : "open"))\(state[part].map { " — " + WakePrompt.line($0.item.title) } ?? "")" }).joined(separator: "\n"))
        }
        let blockers = try tx.query("SELECT waitsFor FROM workWaits WHERE item = ? ORDER BY waitsFor", [.text(id)]).compactMap { $0["waitsFor"]?.text }
        if !blockers.isEmpty {
            let open = blockers.filter { state[$0]?.isOpen ?? true }
            out.append("It waits for: \(blockers.joined(separator: ", ")). " + (open.isEmpty ? "All of them are done: go on with it."
                : "\(open.joined(separator: ", ")) \(open.count == 1 ? "is" : "are") still open: work on what does not need \(open.count == 1 ? "it" : "them"), or say on the item that it waits."))
        }
        // The requests about it that were answered, and how.
        let answered = state.all.filter { !$0.isOpen && $0.item.related?.contains(id) == true && $0.answer != nil }.sorted { $0.askedAt < $1.askedAt }
        if !answered.isEmpty {
            out.append("Answered about it:\n" + answered.map { "- \($0.item.id) «\(WakePrompt.line($0.item.title))»: \(WakePrompt.line($0.answer ?? ""))" }.joined(separator: "\n"))
        }
        return out.joined(separator: "\n\n")
    }
}
