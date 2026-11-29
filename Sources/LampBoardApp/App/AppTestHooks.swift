import AppKit
import LampBoardCore

/// The app around the Hub as a test sees and drives it (a fake home only, through
/// `GET /hub` and `POST /hub/files`): the same calls a hand makes, and what macOS
/// itself says of the result.
extension AppDelegate {

    func wireAppTests() {
        guard AppConfig.isUsingHomeOverride else { return }
        hub?.appReport = { [weak self] in self?.appReport() ?? [:] }
        hub?.appTest = { [weak self] wish in self?.applyAppTest(wish) ?? false }
    }

    private func appReport() -> [String: Any] {
        guard let panel = panelController, let hub else { return [:] }
        let window = hub.window
        var out: [String: Any] = [
            "presence": Presence.current.rawValue,
            "inDock": NSApp.activationPolicy() == .regular,
            "active": NSApp.isActive,
            "askedFront": Presence.asked,
            "hidden": NSApp.isHidden,
            "frontmost": NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
            "quitKeyActs": AppMenus.say(.quit, menuState()).keyActs,
            "frontmostPid": Int(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1),
            "language": preferences.agentLanguage?.value ?? NSNull(),
            "languages": AgentLanguage.choices(preferred: ["it-IT", "en-GB"], chosen: preferences.agentLanguage?.value ?? ItemLanguage.system).map(\.label),
            "settingsWindow": NSApp.windows.first { $0.title == "LampBoard Settings" && $0.isVisible }?.windowNumber ?? 0,
            "nodeLanguage": MobileServer.nodeSettings(preferences).language ?? NSNull(),
            "launch": launch.map { ["kind": $0.kind.rawValue, "hub": "\($0.plan.hub)", "welcome": $0.plan.welcome] as [String: Any] } ?? NSNull(),
            "hubPlace": preferences.hubPlace.rawValue,
            "hubVisible": window?.isVisible ?? false,
            "hubKey": window?.isKeyWindow ?? false,
            "fieldHasKeys": window?.firstResponder is NSText,
            "hubMinimized": window?.isMiniaturized ?? false,
            "hubOnThisSpace": window?.isOnActiveSpace ?? false,
            "hubFullScreen": window?.styleMask.contains(.fullScreen) ?? false,
            "hubFrame": window.map { NSStringFromRect($0.frame) } ?? NSNull(),
            "lightsOnly": hub.shell.isLightsOnly,
            "saysClosing": hub.shell.isSaying,
            "page": hub.model.deps.teams?.page.map { "\($0)" } ?? NSNull(),
            "panelVisible": panel.panel.isVisible,
            "panelKey": panel.panel.isKeyWindow,
            "panelHome": panel.home.rawValue,
            "lamp": panel.lamp.isVisible,
            "lightsFetched": panel.lights?.fetched ?? false,
            "lightsChanges": panel.lights?.changes ?? 0,
            "badge": NSApp.dockTile.badgeLabel ?? NSNull(),
            "dockMenu": (applicationDockMenu(NSApp)?.items ?? []).map { $0.isSeparatorItem ? "—" : $0.title },
            "quitAsks": QuitQuestion.of(quitEndings(), cause: .person).map { ["title": $0.title, "message": $0.message] as [String: Any] } ?? NSNull(),
            "welcome": NSApp.windows.contains { $0.title == "Welcome to LampBoard" && $0.isVisible },
            "windows": NSApp.windows.filter { $0.isVisible && $0.styleMask.contains(.titled) }.map(\.title),
        ]
        if reportsMenus { out["menus"] = AppMenu.report() }
        return out
    }

    private func applyAppTest(_ wish: [String: Any]) -> Bool {
        guard let panel = panelController, let hub else { return false }
        if let wanted = wish["menus"] as? Bool { reportsMenus = wanted }
        if let path = wish["choose"] as? [String] { return AppMenu.choose(path) }
        if let tag = wish["language"] as? String { preferences.agentLanguage = RowPreferences.Stamped(tag, at: Date()) }
        if let size = wish["hubSize"] as? [Double], size.count == 2 { hub.window?.setContentSize(NSSize(width: size[0], height: size[1])) }
        if let section = wish["settings"] as? String { settingsWindow.show(section: section) }
        if wish["closeWindow"] as? Bool == true { hub.window?.performClose(nil) }
        if wish["endSheet"] as? Bool == true, let sheet = hub.window?.attachedSheet { hub.window?.endSheet(sheet) }
        if wish["minimize"] as? Bool == true { hub.window?.miniaturize(nil) }
        if wish["fullScreen"] as? Bool == true { hub.window?.toggleFullScreen(nil) }
        if wish["hide"] as? Bool == true { NSApp.hide(nil) }
        if wish["unhide"] as? Bool == true { NSApp.unhide(nil) }
        if wish["lampClick"] as? Bool == true { panel.toggleDropDown() }
        if wish["hotKey"] as? Bool == true { panel.summonBar() }
        if wish["openHub"] as? Bool == true { panel.makeActions().openHub() }
        if wish["hubKey"] as? Bool == true { hub.window?.makeKey() }
        if wish["away"] as? Bool == true { panel.makeActions().toggleAway() }
        if let id = wish["notification"] as? String { notifier?.handleActivation(sessionId: id) }
        if wish["reopen"] as? Bool == true { _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: false) }
        if let title = wish["dock"] as? String {
            guard let menu = applicationDockMenu(NSApp), let at = menu.items.firstIndex(where: { $0.title == title }), menu.items[at].isEnabled
            else { return false }
            menu.performActionForItem(at: at)
        }
        if let keeps = wish["keepFloatingLights"] as? Bool {
            preferences.keepsFloatingLights = keeps
            panel.lights?.follow()
        }
        if let title = wish["closeLive"] as? String {
            NSApp.windows.first { $0.isVisible && $0.title == title && $0 !== hub.window }?.performClose(nil)
        }
        if let name = wish["wakeAlert"] as? String { Alerts.tellWhenActive(title: name, message: "") }
        if wish["showInDock"] as? Bool != nil, let wanted = wish["showInDock"] as? Bool {
            preferences.showsInDock = wanted
            Presence.set(showsInDock: wanted)
            AppMenu.install()
            panel.applyHome(showing: panel.home == .floating)
        }
        return true
    }
}
