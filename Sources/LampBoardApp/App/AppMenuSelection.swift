import AppKit
import LampBoardCore

/// Session and Project in the menu bar (D194): what is chosen in the Hub, read
/// when the menu opens and read again when an entry is chosen, so that nothing
/// acts on a conversation the person has since left.
extension AppDelegate {

    // MARK: - Session

    func fillSession(_ menu: NSMenu) -> [MenuAction] {
        guard let hub, hub.isOpen else { return heading(AppMenus.hubFirst, in: menu) }
        guard let session = hub.sessionChosen, let context = conversationMenu(session) else { return heading(SelectionMenus.noSession, in: menu) }
        return add(SelectionMenus.session(context.state, isDirector: context.isDirector), to: menu) { [weak self] in
            self?.perform($0, on: session.id)
        }
    }

    private func conversationMenu(_ session: SessionState) -> SessionMenuContext? {
        panelController.map { panel in
            SessionMenuContext(session: session, director: hub?.model.deps.teams?.directors.contains(session.id) == true ? session.id : director(beside: session),
                               panel: panel, actions: panel.makeRowActions())
        }
    }

    /// The conversation that directs the team of a session's project.
    private func director(beside session: SessionState) -> String? {
        store.state.sessions.values.first { $0.workspace.key == session.workspace.key && hub?.model.deps.teams?.directors.contains($0.id) == true }?.id
    }

    /// Carried out on the conversation the menu was opened on, if it is still
    /// the chosen one and still there.
    private func perform(_ command: MenuCommand, on id: String) {
        guard let hub, let session = hub.sessionChosen, session.id == id, let context = conversationMenu(session) else {
            Diagnostics.log("menu: \(command) not done, \(id.prefix(8)) is no longer chosen")
            return NSSound.beep()
        }
        if command == .sessionView { return hub.show(session: id) }
        context.perform(command)
    }

    // MARK: - Project

    func fillProject(_ menu: NSMenu) -> [MenuAction] {
        guard let hub, hub.isOpen else { return heading(AppMenus.hubFirst, in: menu) }
        guard let ref = hub.projectChosen, let context = ProjectMenuContext(ref, model: hub.model) else {
            return heading(SelectionMenus.noProject, in: menu)
        }
        return add(SelectionMenus.project(context.state), to: menu) { [weak self] in self?.perform($0, on: ref) }
    }

    private func perform(_ command: MenuCommand, on ref: HubProjectRef) {
        guard let hub, hub.projectChosen == ref, let context = ProjectMenuContext(ref, model: hub.model) else {
            Diagnostics.log("menu: \(command) not done, \(ref.name) is no longer chosen")
            return NSSound.beep()
        }
        hub.show()
        if case .openConversation(let id) = command { return openConversation(id) }
        context.perform(command)
    }

    private func add(_ lines: [SelectionMenus.Line], to menu: NSMenu, perform: @escaping (MenuCommand) -> Void) -> [MenuAction] {
        menu.autoenablesItems = false
        var targets: [MenuAction] = []
        for line in lines {
            switch line.entry {
            case .divider: menu.addItem(.separator())
            case .heading(let title): targets += heading(title, in: menu)
            case .submenu(let title, _):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                let inner = NSMenu(title: title)
                targets += add(line.inner, to: inner, perform: perform)
                item.submenu = inner
                menu.addItem(item)
            case .item(let command, let title, let checked, let enabled, _):
                let target = MenuAction { perform(command) }
                targets.append(target)
                menu.addItem(Self.item(title, target, enabled: enabled, checked: checked, why: line.why))
            }
        }
        return targets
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
