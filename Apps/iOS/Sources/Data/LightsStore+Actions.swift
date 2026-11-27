import Foundation
import LampBoardCore

/// What an action said, in a window's alert.
struct ActionNote: Identifiable, Equatable, Sendable {
    let id = UUID()
    let title: String
    let message: String
}

/// The actions on the machines (W3, D179): which machines can be asked, the
/// action run with its words for the person, the pastes waiting for a terminal.
extension LightsStore {

    /// The machines that take actions: a paired machine, never the demo.
    var actionSources: [(id: String, name: String)] {
        sources.compactMap { source in source.actions.map { _ in (source.id, source.displayName) } }
    }

    func actions(forSource id: String) -> MachineActions? { source(id: id)?.actions }

    /// The Inbox merges by machine name: `name/item`. The machine that keeps the
    /// item, and its own id, when this phone may act on it (D191).
    func itemActions(_ mergedId: String) -> (actions: MachineActions, item: String)? {
        guard let slash = mergedId.firstIndex(of: "/") else { return nil }
        let name = String(mergedId[..<slash])
        guard let source = sources.first(where: { $0.displayName == name }), let actions = source.actions else { return nil }
        return (actions, String(mergedId[mergedId.index(after: slash)...]))
    }

    /// What the person did to an item, from the phone: through the action key,
    /// the item's machine writes it to its Registro.
    @discardableResult
    func act(onItem mergedId: String, _ verb: RegistroAction.Verb, option: String? = nil, until: Date? = nil) async -> Bool {
        guard let (actions, item) = itemActions(mergedId) else { return false }
        let action = RegistroAction(item: item, verb: verb, option: option, until: until)
        return await perform("Sending…", title: "Inbox", { try await actions.item(action) }) != nil
    }

    func actions(for session: LightSession) -> MachineActions? { actions(forSource: session.sourceId) }

    /// A machine's sessions, as the column has them.
    func sessions(ofSource id: String) -> [LightSession] { allSessions.filter { $0.sourceId == id } }

    /// Runs `work` with `busy` said meanwhile; its answer, or its failure, in the alert.
    /// Returns what `work` returned, or `nil` when it failed.
    @discardableResult
    func perform<T>(_ busy: String, title: String, _ work: () async throws -> T,
                    said: ((T) -> String?)? = nil) async -> T? {
        // One action at a time: a second tap while the first is out would send
        // a message twice, or start a conversation twice.
        guard actionBusy == nil else { return nil }
        actionBusy = busy
        defer { actionBusy = nil }
        do {
            let value = try await work()
            if let text = said?(value) { actionNote = ActionNote(title: title, message: text) }
            return value
        } catch {
            actionNote = ActionNote(title: title, message: error.localizedDescription)
            return nil
        }
    }

    /// «Remove from the list» (L.B13): the machine takes the row off until its
    /// session speaks again; the row goes when the machine says so, and a
    /// machine that did not take it is said.
    func dismiss(_ key: String) {
        guard let source = sources.first(where: { key.hasPrefix($0.id + ":") }) else { return }
        Task { [weak self] in
            do {
                try await source.send(.dismiss(projectKey: key))
            } catch {
                self?.actionNote = ActionNote(title: "Remove from the list", message: error.localizedDescription)
            }
            await self?.refreshSource(source.id)
        }
    }

    /// Whether a row can be taken off the list: a machine that keeps it (`lampd`).
    func canDismiss(_ row: LightRow) -> Bool {
        guard let condition = states[row.sourceId]?.condition else { return false }
        return condition == .live || condition == .readingFiles
    }

    /// Text for a session's terminal, handed over when it opens.
    func queuePaste(_ text: String, into sessionId: String) {
        pendingPastes[sessionId] = (pendingPastes[sessionId] ?? "") + text
    }

    func takePaste(for sessionId: String) -> String? {
        pendingPastes.removeValue(forKey: sessionId)
    }

    /// A terminal that is not a row's (a session just started, a project's shell).
    func makeTerminal(_ live: LiveTerminal) -> TerminalTransport? {
        source(id: live.sourceId)?.makeTerminal(live.kind)
    }
}
