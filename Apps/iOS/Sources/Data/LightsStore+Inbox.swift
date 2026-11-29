import Foundation
import LampBoardCore

/// The Inbox on the phone (D191): every machine's read as one, and the buttons
/// under its rows, each sent to the item's machine.
extension LightsStore {

    /// The Inbox merges by source id: `source/item`. The machine that keeps the
    /// item, and the item's own id there.
    func itemTarget(_ mergedId: String) -> (source: any LightsSource, item: String)? {
        guard let slash = mergedId.firstIndex(of: "/") else { return nil }
        let id = String(mergedId[..<slash])
        guard let source = sources.first(where: { $0.id == id }) else { return nil }
        return (source, String(mergedId[mergedId.index(after: slash)...]))
    }

    /// Whether this phone may act on the item: its machine has the action key paired.
    func takesActions(onItem mergedId: String) -> Bool { itemTarget(mergedId)?.source.takesItemActions ?? false }

    /// Reads every machine's Inbox into the board. A read already out is
    /// waited for, not doubled: the tab, the pull and the foreground may all
    /// ask. `fresh` asks again after it, for a read that must follow a change.
    func loadInbox(fresh: Bool = false) async {
        if let reading = inboxReading {
            await reading.value
            guard fresh else { return }
        }
        // Another caller may have started the next read meanwhile: that one is fresh too.
        if let reading = inboxReading {
            await reading.value
            return
        }
        let reading = Task { [weak self] in
            guard let self else { return }
            let askedAt = self.inboxBoard.moves
            let payload = await self.inbox()
            self.inboxBoard.loaded(payload, askedAt: askedAt)
            // Cleared by the read itself, before anyone waiting on it resumes.
            self.inboxReading = nil
        }
        inboxReading = reading
        await reading.value
    }

    /// A button under a row. The row says at once that it is sending, then what
    /// the machine took, and leaves after `beat` without waiting for the next
    /// read, which then confirms it; a refusal stays under the row, in its words.
    func press(_ button: InboxButton, on row: RegistroInboxJSON.RowPayload, beat: TimeInterval = 1.2) async {
        let id = row.id
        // One tap, one answer: a second tap while the first is out sends nothing.
        guard inboxBoard.state(id) != .sending else { return }
        guard let verb = button.verb else { return }
        guard let target = itemTarget(id), target.source.takesItemActions else {
            inboxBoard.failed(id, "This machine takes answers only with its action key paired.")
            return
        }
        inboxBoard.sending(id)
        let action = RegistroAction(item: target.item, verb: verb, option: button.option,
                                    until: button.kind == .snooze ? InboxText.tomorrowMorning(now: clock()) : nil)
        do {
            try await target.source.act(onItem: action)
        } catch {
            inboxBoard.failed(id, error.localizedDescription)
            return
        }
        if button.stays { return await stay(id, beat: beat) }
        inboxBoard.taken(id, button.doneText)
        if beat > 0 { try? await Task.sleep(nanoseconds: UInt64(beat * 1_000_000_000)) }
        inboxBoard.leave(id, toHistory: button.leavesForHistory, now: clock())
        await loadInbox(fresh: true)
    }

    /// A verb with what it carries, from the item's page: a reply, a gift, a
    /// date, a check asked. False when the machine did not take it; why it did
    /// not is under the buttons, in its words.
    @discardableResult
    func act(_ verb: RegistroAction.Verb, on row: RegistroInboxJSON.RowPayload, text: String? = nil, until: Date? = nil,
             to: String? = nil, beat: TimeInterval = 0.8) async -> Bool {
        let id = row.id
        guard inboxBoard.state(id) != .sending else { return false }
        guard let target = itemTarget(id), target.source.takesItemActions else {
            inboxBoard.failed(id, "This machine takes answers only with its action key paired.")
            return false
        }
        let action = RegistroAction(item: target.item, verb: verb, text: text, until: until, to: to)
        if let problem = action.problem {
            inboxBoard.failed(id, "Not sent: \(problem).")
            return false
        }
        inboxBoard.sending(id)
        do {
            try await target.source.act(onItem: action)
        } catch {
            inboxBoard.failed(id, error.localizedDescription)
            return false
        }
        switch verb {
        case .did, .give, .split, .run: await stay(id, beat: beat)
        default:
            inboxBoard.leave(id, toHistory: verb != .snooze, now: clock())
            await loadInbox(fresh: true)
        }
        return true
    }

    /// The machine took it and says what came of it: read again at once, and
    /// once more a moment later, since a check or a message takes its own time.
    private func stay(_ id: String, beat: TimeInterval) async {
        inboxBoard.settled(id)
        await loadInbox(fresh: true)
        guard beat > 0 else { return }
        try? await Task.sleep(nanoseconds: UInt64(beat * 2 * 1_000_000_000))
        await loadInbox(fresh: true)
    }

    /// The item seen, its page opened: a deadline counts from here, as on the Mac.
    func seen(_ row: RegistroInboxJSON.RowPayload) async {
        guard row.section != "history", let target = itemTarget(row.id), target.source.takesItemActions else { return }
        try? await target.source.act(onItem: RegistroAction(item: target.item, verb: .seen))
    }
}
