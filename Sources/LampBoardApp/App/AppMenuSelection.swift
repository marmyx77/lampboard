import AppKit
import LampBoardCore

/// Session and Project in the menu bar (D193): what is chosen in the Hub, read
/// when the menu opens and read again when an entry is chosen, so that nothing
/// acts on a conversation the person has since left.
extension AppDelegate {

    // MARK: - Session

    func fillSession(_ menu: NSMenu) -> [MenuAction] {
        guard let hub, hub.isOpen else { return heading(AppMenus.hubFirst, in: menu) }
        guard let session = hub.sessionChosen, let panel = panelController else { return heading(SelectionMenus.noSession, in: menu) }
        let context = SessionMenuContext(session: session, panel: panel)
        return add(SelectionMenus.session(context.state), to: menu, id: session.id, context: context)
    }

    private func add(_ lines: [SelectionMenus.Line], to menu: NSMenu, id: String, context: SessionMenuContext) -> [MenuAction] {
        menu.autoenablesItems = false
        var targets: [MenuAction] = []
        for line in lines {
            switch line.entry {
            case .divider: menu.addItem(.separator())
            case .heading(let title): targets += heading(title, in: menu)
            case .submenu(let title, _):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                let inner = NSMenu(title: title)
                targets += add(line.inner, to: inner, id: id, context: context)
                item.submenu = inner
                menu.addItem(item)
            case .item(let command, let title, let checked, let enabled, _):
                let target = MenuAction { [weak self] in self?.perform(command, on: id) }
                targets.append(target)
                menu.addItem(Self.item(title, target, enabled: enabled, checked: checked, why: line.why))
            }
        }
        return targets
    }

    /// Carried out on the conversation the menu was opened on, if it is still
    /// the chosen one and still there.
    private func perform(_ command: MenuCommand, on id: String) {
        guard let hub, let panel = panelController, let session = hub.sessionChosen, session.id == id else {
            Diagnostics.log("menu: \(command) not done, \(id.prefix(8)) is no longer chosen")
            return NSSound.beep()
        }
        SessionMenuContext(session: session, panel: panel).perform(command, hub: hub)
    }

    // MARK: - Project

    func fillProject(_ menu: NSMenu) -> [MenuAction] {
        guard let hub, hub.isOpen else { return heading(AppMenus.hubFirst, in: menu) }
        guard let ref = hub.projectChosen else { return heading(SelectionMenus.noProject, in: menu) }
        return add(SelectionMenus.project(projectState(ref, hub: hub)), to: menu, ref: ref)
    }

    private func projectState(_ ref: HubProjectRef, hub: HubWindowController) -> SelectionMenus.Project {
        let teams = hub.model.deps.teams
        let team = teams?.team(ref)
        let here = store.state.sessions.values.filter { $0.workspace.path == ref.root && $0.workspace.host == ref.host }
            .sorted { $0.updatedAt > $1.updatedAt }
        let director = team?.live.directorSession
        let ordered = ProjectPage.conversations(here.map(\.id), director: director)
        return SelectionMenus.Project(
            host: ref.host, accounts: NewSession.Account.found(in: AppConfig.homeDirectory.path),
            conversations: ordered.compactMap { id in store.state.sessions[id].map { (id, $0.displayName) } },
            hasTeam: team != nil, teamIsStopped: team?.live.projectStopped == true, teamHost: team?.host ?? nil,
            teamHostIsConnected: (team?.host ?? nil).map { $0 == "test" || fleet.lampdHealthy.contains($0) } ?? false,
            isAttached: hub.model.deps.projects.attached.contains { $0.path == ref.root && $0.host == ref.host })
    }

    private func add(_ lines: [SelectionMenus.ProjectLine], to menu: NSMenu, ref: HubProjectRef) -> [MenuAction] {
        menu.autoenablesItems = false
        var targets: [MenuAction] = []
        for line in lines {
            switch line.shape {
            case .divider: menu.addItem(.separator())
            case .heading(let title): targets += heading(title, in: menu)
            case .submenu(let title, let inner):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                let built = NSMenu(title: title)
                targets += add(inner, to: built, ref: ref)
                item.submenu = built
                menu.addItem(item)
            case .item(let act, let title):
                let target = MenuAction { [weak self] in self?.perform(act, on: ref) }
                targets.append(target)
                menu.addItem(Self.item(title, target, enabled: line.why == nil, checked: false, why: line.why))
            }
        }
        return targets
    }

    private func perform(_ act: SelectionMenus.ProjectAct, on ref: HubProjectRef) {
        guard let hub, hub.projectChosen == ref, let teams = hub.model.deps.teams else {
            Diagnostics.log("menu: \(act) not done, \(ref.name) is no longer chosen")
            return NSSound.beep()
        }
        let model = hub.model
        hub.show()
        switch act {
        case .start(let plan):
            model.startSession(folder: ref.root, host: ref.host, keepsRunning: plan.keepsRunning,
                               permissions: plan.permissions, account: plan.account)
        case .newSessionHere: model.openNewSession?(ref.host, ref.root)
        case .open(let id): openConversation(id)
        case .resumePast: perform(AppCommand.resumePast)
        case .page: model.openProject(ref)
        case .team: model.revealTeam?(ref)
        case .addTeam: teams.open(.addTeam(ref), from: teams.page)
        case .changeTeam: teams.open(.changeTeam(ref), from: teams.page)
        case .howTeamWorks: model.openTeamHow(ref)
        case .stopTeam:
            model.openProject(ref)
            teams.stopAsk = ref
        case .resumeTeam: teams.act(TeamAction(verb: .resume, project: ref.name), ref: ref)
        case .remove: teams.projects.remove(ProjectList.key(path: ref.root, host: ref.host))
        case .keep: _ = teams.projects.add(path: ref.root, host: ref.host)
        }
    }

    // MARK: - Pieces

    private func heading(_ title: String, in menu: NSMenu) -> [MenuAction] {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
        return []
    }

    private static func item(_ title: String, _ target: MenuAction, enabled: Bool, checked: Bool, why: String?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: "")
        item.target = target
        item.isEnabled = enabled
        item.state = checked ? .on : .off
        AppMenu.say(why: why, on: item)
        return item
    }
}

/// The chosen conversation as its own menu knows it: the row it is in, its line
/// there, and the panel's own actions.
@MainActor
struct SessionMenuContext {
    let session: SessionState
    let panel: PanelController
    /// The project's row it belongs to, hidden and resting ones too.
    private let row: ColumnRow?
    /// A row of this conversation alone, for what acts on it and not on its project.
    private let alone: ColumnRow
    private let actions: RowActions

    init(session: SessionState, panel: PanelController) {
        self.session = session
        self.panel = panel
        let options = panel.columnOptions
        let rendering = ColumnLayout.render(panel.store.state, options: ColumnOptions(
            onlyWaiting: false, order: options.order, hidden: [], names: options.names,
            conversationOrder: options.conversationOrder, showsResting: true))
        row = (rendering.rows + (rendering.resting?.rows ?? [])).first { $0.sessions.contains { $0.id == session.id } }
        actions = panel.makeRowActions()
        alone = ColumnRow(id: session.id, workspace: session.workspace, sessions: [session],
                          alias: row.flatMap { $0.count > 1 ? nil : $0.alias })
    }

    private var isShared: Bool { (row?.count ?? 1) > 1 }

    var state: RowMenuState {
        let preferences = panel.preferences
        let target = actions.liveTarget(session)
        let key = session.workspace.key
        return RowMenuState(
            isRemote: session.workspace.isRemote, compact: false, alias: isShared ? nil : row?.alias, folder: session.workspace.name,
            status: session.status, isHidden: preferences.hiddenWorkspaces.contains(key),
            isCalm: preferences.calmBlinkWorkspaces.contains(key), isMuted: preferences.mutedWorkspaces.contains(key),
            isFocused: preferences.focusedSession == session.id, notificationsEnabled: preferences.notificationsEnabled,
            hostsNewConversation: alone.hostsNewConversation, repository: nil, pinned: [], attachCommand: target?.command,
            modelOffer: actions.governorOffer(alone)?.title, canMoveHere: actions.canMoveHere(session),
            elsewhere: target == nil ? TrafficLightRow.elsewhere(session) : nil, canEnd: actions.canEnd(session),
            canFork: actions.canFork(session), accounts: actions.accounts())
    }

    func perform(_ command: MenuCommand, hub: HubWindowController) {
        let member = row?.members.first { $0.id == session.id }
        switch command {
        case .sessionView: hub.show(session: session.id)
        case .open: actions.showElsewhere(alone)
        case .moveHere: actions.moveHere(alone)
        case .newConversation: actions.newConversation(alone)
        case .start(let plan): actions.fork(session, plan)
        case .endSession: actions.endSession(alone)
        // Alone in its project's row, the row's name is the one it shows.
        case .rename: if isShared, let member { actions.renameSession(member) } else { actions.rename(row ?? alone) }
        case .focus: actions.toggleFocus(alone)
        case .peek: actions.peek(alone)
        case .markUnread: actions.markUnread(alone)
        case .moveUp, .moveDown:
            let offset = command == .moveUp ? -1 : 1
            if isShared, let row, let member { actions.moveSession(row, member, offset) } else if let row { actions.move(row, offset) }
        case .copyAttach: if let target = actions.liveTarget(session) { actions.copyCommand(target.command) }
        case .toggleModel: actions.toggleModel(alone)
        case .removeRow: if let member { actions.dismissSession(member) }
        default: break
        }
    }
}
