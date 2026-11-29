import AppKit
import LampBoardCore

/// The menu bar (D138, D194), drawn from `AppMenus` and, for Session and
/// Project, from the selection each time one opens.
///
/// It is installed whatever LampBoard is to macOS: hidden while it is an
/// accessory with no window, it still routes ⌘C and ⌘V to whatever has the keys,
/// which is why it exists at all (D138).
@MainActor
final class AppMenu: NSObject, NSMenuDelegate, NSMenuItemValidation {

    static let shared = AppMenu()

    /// What the app says of itself when a menu opens or a key is pressed; set
    /// once by whoever owns the Hub and the panel.
    var state: () -> AppMenus.State = { AppMenus.State() }
    var perform: (AppCommand) -> Void = { _ in }
    /// Fills Session and Project with what is chosen now; the targets are kept
    /// while the menu is open, since an item holds its own weakly.
    var fillSession: (NSMenu) -> [MenuAction] = { _ in [] }
    var fillProject: (NSMenu) -> [MenuAction] = { _ in [] }
    private var targets: [String: [MenuAction]] = [:]

    static func install() { shared.install() }

    /// Built again when what LampBoard is to macOS changes: ⌘Q comes and goes.
    func install() {
        let main = NSMenu()
        for menu in AppMenus.bar(presence: Presence.current) {
            let built = NSMenu(title: menu.title)
            fill(built, menu.entries)
            switch menu.title {
            case AppMenus.sessionTitle, AppMenus.projectTitle:
                built.delegate = self
                built.autoenablesItems = false
            case "Window":
                // macOS lists the open windows here by itself.
                NSApp.windowsMenu = built
            case "Help":
                NSApp.helpMenu = built
            default: break
            }
            main.addItem(Self.submenu(built))
        }
        NSApp.mainMenu = main
    }

    private func fill(_ menu: NSMenu, _ entries: [AppMenus.Entry]) {
        for entry in entries {
            switch entry {
            case .divider:
                menu.addItem(.separator())
            case .services:
                let services = NSMenu(title: "Services")
                NSApp.servicesMenu = services
                menu.addItem(Self.submenu(services))
            case .submenu(let title, let inner):
                let built = NSMenu(title: title)
                fill(built, inner)
                menu.addItem(Self.submenu(built))
            case .item(let command, let title, let key):
                let item = NSMenuItem(title: title, action: Self.selector(command), keyEquivalent: key?.key ?? "")
                item.keyEquivalentModifierMask = Self.mask(key?.modifiers ?? .command)
                item.tag = Self.finderTag(command)
                item.representedObject = command.rawValue
                item.identifier = NSUserInterfaceItemIdentifier("menu." + command.rawValue)
                if !command.isResponders { item.target = self }
                menu.addItem(item)
            }
        }
    }

    // MARK: - Choosing

    @objc private func chosen(_ sender: NSMenuItem) {
        guard let command = Self.command(of: sender) else { return }
        Diagnostics.log("menu: \(command.rawValue)")
        perform(command)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let command = Self.command(of: item) else { return true }
        let said = AppMenus.say(command, state())
        if let title = said.title { item.title = title }
        item.state = said.checked ? .on : .off
        Self.say(why: said.enabled ? nil : said.why, on: item)
        // A key pressed while the panel holds the keyboard without LampBoard in
        // front was meant for the application under it (D138): the same entry
        // clicked in the open menu acts.
        if NSApp.currentEvent?.type == .keyDown, !said.keyActs { return false }
        return said.enabled
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu.title == AppMenus.sessionTitle || menu.title == AppMenus.projectTitle else { return }
        menu.removeAllItems()
        targets[menu.title] = menu.title == AppMenus.sessionTitle ? fillSession(menu) : fillProject(menu)
    }

    /// Neither holds a key: macOS must not build them at every key press.
    func menuHasKeyEquivalent(_ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>,
                              action: UnsafeMutablePointer<Selector?>) -> Bool { false }

    // MARK: - Pieces

    static func command(of item: NSMenuItem) -> AppCommand? { (item.representedObject as? String).flatMap(AppCommand.init(rawValue:)) }

    /// Why an entry cannot be chosen: under its words where macOS draws that,
    /// else in its tooltip.
    static func say(why: String?, on item: NSMenuItem) {
        item.toolTip = why
        if #available(macOS 14.4, *) { item.subtitle = why }
    }

    private static func selector(_ command: AppCommand) -> Selector {
        switch command {
        case .hide: return #selector(NSApplication.hide(_:))
        case .hideOthers: return #selector(NSApplication.hideOtherApplications(_:))
        case .showAll: return #selector(NSApplication.unhideAllApplications(_:))
        case .close: return #selector(NSWindow.performClose(_:))
        case .undo: return Selector(("undo:"))
        case .redo: return Selector(("redo:"))
        case .cut: return #selector(NSText.cut(_:))
        case .copy: return #selector(NSText.copy(_:))
        case .paste: return #selector(NSText.paste(_:))
        case .selectAll: return #selector(NSText.selectAll(_:))
        case .find, .findNext, .findPrevious, .findSelection: return #selector(NSResponder.performTextFinderAction(_:))
        case .fullScreen: return #selector(NSWindow.toggleFullScreen(_:))
        case .minimize: return #selector(NSWindow.performMiniaturize(_:))
        case .zoom: return #selector(NSWindow.performZoom(_:))
        case .bringAllToFront: return #selector(NSApplication.arrangeInFront(_:))
        default: return #selector(chosen(_:))
        }
    }

    private static func finderTag(_ command: AppCommand) -> Int {
        switch command {
        case .find: return NSTextFinder.Action.showFindInterface.rawValue
        case .findNext: return NSTextFinder.Action.nextMatch.rawValue
        case .findPrevious: return NSTextFinder.Action.previousMatch.rawValue
        case .findSelection: return NSTextFinder.Action.setSearchString.rawValue
        default: return 0
        }
    }

    private static func mask(_ modifiers: AppKey.Modifiers) -> NSEvent.ModifierFlags {
        var out: NSEvent.ModifierFlags = []
        if modifiers.contains(.control) { out.insert(.control) }
        if modifiers.contains(.option) { out.insert(.option) }
        if modifiers.contains(.shift) { out.insert(.shift) }
        if modifiers.contains(.command) { out.insert(.command) }
        return out
    }

    private static func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    // MARK: - For the tests (a fake home's `GET /live` and `GET /hub`)

    /// The key equivalents the menu holds.
    static var keys: [String] {
        (NSApp.mainMenu?.items ?? []).flatMap { $0.submenu?.items ?? [] }.map(\.keyEquivalent).filter { !$0.isEmpty }
    }

    /// Every menu as a person opening it now would see it.
    static func report() -> [[String: Any]] {
        func entries(_ menu: NSMenu) -> [[String: Any]] {
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
            return menu.items.map { item in
                if item.isSeparatorItem { return ["title": "—"] }
                var out: [String: Any] = ["title": item.title, "enabled": item.isEnabled]
                if item.state == .on { out["checked"] = true }
                if let why = item.toolTip { out["why"] = why }
                if !item.keyEquivalent.isEmpty { out["key"] = key(of: item).label }
                if let inner = item.submenu { out["items"] = entries(inner) }
                return out
            }
        }
        return (NSApp.mainMenu?.items ?? []).compactMap { item in
            item.submenu.map { ["title": $0.title, "items": entries($0)] }
        }
    }

    /// Chooses an entry by its path, as a click would: validated first, and
    /// refused when it is not enabled.
    static func choose(_ path: [String]) -> Bool {
        guard var menu = NSApp.mainMenu else { return false }
        for (index, title) in path.enumerated() {
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
            guard let at = menu.items.firstIndex(where: { $0.title == title || $0.submenu?.title == title }) else { return false }
            let item = menu.items[at]
            if index == path.count - 1 {
                guard item.isEnabled, item.submenu == nil else { return false }
                menu.performActionForItem(at: at)
                return true
            }
            guard let inner = item.submenu else { return false }
            menu = inner
        }
        return false
    }

    private static func key(of item: NSMenuItem) -> AppKey {
        var modifiers: AppKey.Modifiers = []
        let mask = item.keyEquivalentModifierMask
        if mask.contains(.control) { modifiers.insert(.control) }
        if mask.contains(.option) { modifiers.insert(.option) }
        if mask.contains(.shift) { modifiers.insert(.shift) }
        if mask.contains(.command) { modifiers.insert(.command) }
        return AppKey(item.keyEquivalent, modifiers)
    }
}
