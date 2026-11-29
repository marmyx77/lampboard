import AppKit
import LampBoardCore
import SwiftUI

/// One conversation's menu wherever it is drawn (D193): the menu bar's Session,
/// the column's line, the project page's node, the header of the centre, the
/// panel's line. What it can do now, and doing it on that conversation alone.
@MainActor
struct SessionMenuContext {
    let session: SessionState
    /// The project's row it belongs to, hidden and resting ones too.
    let row: ColumnRow?
    /// The conversation of that project that directs its team, if one does.
    let director: String?
    let panel: PanelController
    let actions: RowActions

    /// A row of this conversation alone, for what acts on it and not on its project.
    private let alone: ColumnRow
    private let member: RowSession?

    init(session: SessionState, row: ColumnRow?, director: String?, panel: PanelController, actions: RowActions) {
        self.session = session
        self.row = row
        self.director = director
        self.panel = panel
        self.actions = actions
        member = row?.members.first { $0.id == session.id }
        alone = ColumnRow(id: session.id, workspace: session.workspace, sessions: [session], alias: member?.name)
    }

    /// The same from the conversation alone: its row looked for among all of them.
    init(session: SessionState, director: String?, panel: PanelController, actions: RowActions) {
        let rendering = ColumnLayout.render(panel.store.state, options: panel.columnOptions.everything)
        self.init(session: session, row: (rendering.rows + (rendering.resting?.rows ?? [])).first { $0.sessions.contains { $0.id == session.id } },
                  director: director, panel: panel, actions: actions)
    }

    var isDirector: Bool { director == session.id }

    private func place(_ step: Int) -> Int? {
        row.flatMap { HubRows.offset(of: session.id, step: step, stored: $0.members.map(\.id), director: director) }
    }

    var state: RowMenuState {
        let preferences = panel.preferences
        let target = actions.liveTarget(session)
        let key = session.workspace.key
        let offer = actions.governorOffer(alone)
        var state = RowMenuState(
            isRemote: session.workspace.isRemote, compact: false, alias: nil, folder: session.workspace.name,
            status: session.status, isHidden: preferences.hiddenWorkspaces.contains(key),
            isCalm: preferences.calmBlinkWorkspaces.contains(key), isMuted: preferences.mutedWorkspaces.contains(key),
            isFocused: preferences.focusedSession == session.id, notificationsEnabled: preferences.notificationsEnabled,
            hostsNewConversation: alone.hostsNewConversation, repository: nil, pinned: [], attachCommand: target?.command,
            modelOffer: offer?.title, canMoveHere: actions.canMoveHere(session),
            elsewhere: target == nil ? TrafficLightRow.elsewhere(session) : nil, canEnd: actions.canEnd(session),
            canFork: actions.canFork(session), accounts: actions.accounts(),
            startsIn: preferences.sessionPermissions)
        state.canMoveUp = place(-1) != nil
        state.canMoveDown = place(1) != nil
        return state.lowered(offer?.isOn == true)
    }

    var entries: [MenuEntry] { Menus.conversation(state, isDirector: isDirector) }

    func perform(_ command: MenuCommand) {
        switch command {
        case .sessionView: actions.openPlancia(alone)
        case .open: actions.showElsewhere(alone)
        case .moveHere: actions.moveHere(alone)
        case .newConversation: actions.newConversation(alone)
        case .start(let plan): actions.fork(session, plan)
        case .endSession: if let member { actions.terminateSession(member) } else { actions.endSession(alone) }
        case .rename: if let member { actions.renameSession(member) }
        case .focus: actions.toggleFocus(alone)
        case .peek: actions.peek(alone)
        case .markUnread: actions.markUnread(alone)
        case .moveUp: if let row, let member, let by = place(-1) { actions.moveSession(row, member, by) }
        case .moveDown: if let row, let member, let by = place(1) { actions.moveSession(row, member, by) }
        case .copyAttach: if let target = actions.liveTarget(session) { actions.copyCommand(target.command) }
        case .toggleModel: actions.toggleModel(alone)
        case .removeRow: if let member { actions.dismissSession(member) }
        default: break
        }
    }
}

/// The menu itself, as SwiftUI draws it.
struct ConversationMenu: View {
    let context: SessionMenuContext?
    /// Read as the view is made and not as it is drawn: made of the same conversation, it
    /// is not drawn again, and its menu went on saying where it no longer runs.
    private let entries: [MenuEntry]

    init(context: SessionMenuContext?) {
        self.context = context
        entries = context?.entries ?? []
    }

    var body: some View {
        if let context { MenuEntriesView(entries: entries) { context.perform($0) } }
    }
}
