import Foundation
import LampBoardCore

/// The Inbox on the phone (D191, D203): every machine's read as one, and what the
/// desk needs of the store.
extension LightsStore {

    /// Reads every machine's Inbox into the desk. A read already out is waited
    /// for, not doubled: the tab, the pull and the foreground may all ask. `fresh`
    /// asks again after it, for a read that must follow a change.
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
            let askedAt = self.inboxClock()
            let found = await self.inboxes()
            self.inboxDesk.arrived(found, of: self.sources.map(\.id), askedAt: askedAt)
            // Cleared by the read itself, before anyone waiting on it resumes.
            self.inboxReading = nil
        }
        inboxReading = reading
        await reading.value
    }

    /// Every machine's Inbox that answered, by its source's id, never by its name:
    /// two machines may both be «Linux». Asked all at once.
    func inboxes() async -> [String: RegistroInboxJSON.Payload] {
        let reads = sources.map { source in (source.id, Task { @MainActor in await source.inbox() }) }
        var found: [String: RegistroInboxJSON.Payload] = [:]
        for (id, read) in reads { if let inbox = await read.value { found[id] = inbox } }
        return found
    }

    /// What the desk reaches: the machines, this phone's rows, the clock.
    var inboxReach: InboxReach {
        var reach = InboxReach()
        reach.source = { [weak self] id in self?.source(id: id) }
        reach.now = { [weak self] in self?.inboxClock() ?? Date() }
        reach.leaves = { [weak self] in self?.launch.demoInbox.contains("still") != true }
        reach.reload = { [weak self] in await self?.loadInbox(fresh: true) }
        reach.offline = { [weak self] id in
            guard let self, let source = self.source(id: id) else { return nil }
            switch self.states[id]?.condition {
            case .unreachable?, .keyRefused?, .hostKeyChanged?: return source.displayName
            default: return self.launch.demoInbox.contains("offline") && source.kind == .node ? source.displayName : nil
            }
        }
        reach.opens = { [weak self] row, source in
            guard let self, let session = row.facts?.session else { return false }
            if self.session(session.id) != nil { return true }
            return session.folder != nil && !session.live && (self.actions(forSource: source) != nil || self.isDemo)
        }
        reach.starts = { [weak self] id in self?.actions(forSource: id) != nil || self?.isDemo == true }
        return reach
    }

    /// The Inbox's clock: a demo that stands still still counts its seconds.
    func inboxClock() -> Date { demoWorld?.inboxNow() ?? Date() }

    /// The language agents write in, as the machines say it, or as it was last chosen here.
    var agentLanguage: String { inboxDesk.payload?.language ?? savedAgentLanguage ?? "system" }

    /// Chosen here: every machine that takes it hears it, and the Mac merges it by
    /// its date. The names of those that do not take it.
    func setAgentLanguage(_ value: String) {
        saveAgentLanguage(value)
        for source in sources { Task { try? await source.send(.language(value)) } }
        Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            await loadInbox(fresh: true)
        }
    }

    /// The machines that keep an Inbox and do not take the language from here.
    var languageRefusers: [String] {
        inboxDesk.machines.filter { !($0.value.can ?? []).contains("language") }.keys.sorted().compactMap { source(id: $0)?.displayName }
    }
}
