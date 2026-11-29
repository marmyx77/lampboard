import Foundation

/// A key with its modifiers, as a menu writes it: `⇧⌘N`.
public struct AppKey: Hashable, Sendable {
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)
    }

    /// Lowercase: the shift is a modifier.
    public let key: String
    public let modifiers: Modifiers

    public init(_ key: String, _ modifiers: Modifiers = .command) {
        self.key = key
        self.modifiers = modifiers
    }

    public var label: String {
        var out = ""
        if modifiers.contains(.control) { out += "⌃" }
        if modifiers.contains(.option) { out += "⌥" }
        if modifiers.contains(.shift) { out += "⇧" }
        if modifiers.contains(.command) { out += "⌘" }
        return out + (key == "\r" ? "↩" : key == "\u{1B}" ? "⎋" : key == "\t" ? "⇥" : key.uppercased())
    }
}

/// What an entry of the menu bar does (D193). The App maps each to its action;
/// the ones AppKit's responder chain answers are said by `responder`.
public enum AppCommand: String, Sendable, CaseIterable {
    case about, checkForUpdates, settings, hide, hideOthers, showAll, quit
    case newSession, newProject, attachProject, resumePast, close
    case undo, redo, cut, copy, paste, selectAll, find, findNext, findPrevious, findSelection, searchOrAsk
    case inbox, today, column, files, openFile, shell, team, lightsOnly, floatingLights, onlyWaiting, fullScreen
    case minimize, zoom, hub, bringAllToFront
    case gettingStarted, guide, capabilities, shortcuts, legend, reportProblem

    /// Answered by what holds the keyboard, or by AppKit itself, and enabled by them.
    public var isResponders: Bool {
        switch self {
        case .hide, .hideOthers, .showAll, .close, .undo, .redo, .cut, .copy, .paste, .selectAll,
             .find, .findNext, .findPrevious, .findSelection, .fullScreen, .minimize, .zoom, .bringAllToFront: return true
        default: return false
        }
    }
}

/// The menu bar as data (D193): its menus, their entries in order, their words
/// and their keys. The App draws it; the tests read it.
public enum AppMenus {

    public enum Entry: Sendable, Equatable {
        case item(AppCommand, String, AppKey? = nil)
        case submenu(String, [Entry])
        case divider
        /// AppKit's own Services menu.
        case services
    }

    public struct Menu: Sendable, Equatable {
        public let title: String
        public let entries: [Entry]
    }

    /// Session and Project follow the selection and are built when opened
    /// (`SelectionMenus`): here they are their titles.
    public static let sessionTitle = "Session"
    public static let projectTitle = "Project"

    public static func bar(presence: AppPresence) -> [Menu] {
        [
            Menu(title: "LampBoard", entries: [
                .item(.about, "About LampBoard"),
                .item(.checkForUpdates, "Check for updates…"),
                .divider,
                .item(.settings, "Settings…", AppKey(",")),
                .divider,
                .services,
                .divider,
                .item(.hide, "Hide LampBoard", AppKey("h")),
                .item(.hideOthers, "Hide Others", AppKey("h", [.option, .command])),
                .item(.showAll, "Show All"),
                .divider,
                .item(.quit, "Quit LampBoard", presence.hasQuitKey ? AppKey("q") : nil),
            ]),
            Menu(title: "File", entries: [
                .item(.newSession, "New session…", AppKey("n")),
                .item(.newProject, "New project…", AppKey("n", [.shift, .command])),
                .item(.attachProject, "Attach a project…"),
                .item(.resumePast, "Resume a past conversation…"),
                .divider,
                .item(.close, "Close", AppKey("w")),
            ]),
            Menu(title: "Edit", entries: [
                .item(.undo, "Undo", AppKey("z")),
                .item(.redo, "Redo", AppKey("z", [.shift, .command])),
                .divider,
                .item(.cut, "Cut", AppKey("x")),
                .item(.copy, "Copy", AppKey("c")),
                .item(.paste, "Paste", AppKey("v")),
                .item(.selectAll, "Select All", AppKey("a")),
                .divider,
                .submenu("Find", [
                    .item(.find, "Find…", AppKey("f")),
                    .item(.findNext, "Find Next", AppKey("g")),
                    .item(.findPrevious, "Find Previous", AppKey("g", [.shift, .command])),
                    .item(.findSelection, "Use Selection for Find", AppKey("e")),
                ]),
                .item(.searchOrAsk, "Search or ask…", AppKey("k")),
            ]),
            Menu(title: "View", entries: [
                .item(.inbox, "Inbox"),
                .item(.today, "Today"),
                .divider,
                .item(.column, "Show the column", AppKey("s", [.control, .command])),
                .item(.files, "Show the files"),
                .item(.openFile, "Show the open file"),
                .item(.shell, "Show the shell"),
                .item(.team, "Show the team"),
                .divider,
                .item(.lightsOnly, "Show lights only", AppKey("l", [.control, .command])),
                .item(.floatingLights, "Floating lights"),
                .item(.onlyWaiting, SettingsCatalog.item(.onlyWaiting).label),
                .divider,
                .item(.fullScreen, "Enter Full Screen", AppKey("f", [.control, .command])),
            ]),
            Menu(title: sessionTitle, entries: []),
            Menu(title: projectTitle, entries: []),
            Menu(title: "Window", entries: [
                .item(.minimize, "Minimize", AppKey("m")),
                .item(.zoom, "Zoom"),
                .divider,
                .item(.hub, "Open the Hub", AppKey("1")),
                .divider,
                .item(.bringAllToFront, "Bring All to Front"),
            ]),
            Menu(title: "Help", entries: [
                .item(.gettingStarted, SettingsCatalog.item(.gettingStarted).label),
                .item(.guide, "LampBoard guide"),
                .item(.capabilities, "What LampBoard can do…"),
                .item(.shortcuts, "Keyboard shortcuts"),
                .item(.legend, "What the lights mean…"),
                .divider,
                .item(.reportProblem, "Report a problem…"),
            ]),
        ]
    }

    /// Every entry of a menu bar, its submenus' too.
    public static func items(presence: AppPresence) -> [(menu: String, command: AppCommand, title: String, key: AppKey?)] {
        func walk(_ menu: String, _ entries: [Entry]) -> [(menu: String, command: AppCommand, title: String, key: AppKey?)] {
            entries.flatMap { entry -> [(menu: String, command: AppCommand, title: String, key: AppKey?)] in
                switch entry {
                case .item(let command, let title, let key): return [(menu, command, title, key)]
                case .submenu(_, let inner): return walk(menu, inner)
                case .divider, .services: return []
                }
            }
        }
        return bar(presence: presence).flatMap { walk($0.title, $0.entries) }
    }

    // MARK: - What each entry says now

    /// What the menu bar needs to know when it opens, or when one of its keys is pressed.
    public struct State: Sendable, Equatable {
        /// The Hub is there to come back to: on screen, or minimised.
        public var hubIsOpen = false
        public var column = false, files = false, openFile = false, shell = false, team = false
        /// The project the Hub is on: its page's, or the chosen conversation's.
        public var hasProject = false
        public var home: PanelHome = .floating
        public var onlyWaiting = false
        /// Whether LampBoard is the application in front. Its panel takes the keys
        /// without coming in front (D75), and a ⌘Q pressed then was meant for the
        /// application under it (D138).
        public var appIsActive = true
        public var presence: AppPresence = .regular

        public init() {}
    }

    public struct Said: Sendable, Equatable {
        public var enabled = true
        public var checked = false
        /// The words, when they follow the state.
        public var title: String?
        /// Why it cannot be chosen now.
        public var why: String?
        /// Whether its key may act now.
        public var keyActs = true
    }

    public static let hubFirst = "Open the Hub first"
    public static let projectFirst = "Choose a project or a conversation in the Hub first"

    public static func say(_ command: AppCommand, _ state: State) -> Said {
        func column(_ shown: Bool, _ what: String) -> Said {
            Said(enabled: state.hubIsOpen, checked: false, title: (shown && state.hubIsOpen ? "Hide " : "Show ") + what,
                 why: state.hubIsOpen ? nil : hubFirst)
        }
        switch command {
        case .column: return column(state.column, "the column")
        case .files: return column(state.files, "the files")
        case .openFile: return column(state.openFile, "the open file")
        case .shell: return column(state.shell, "the shell")
        case .team: return column(state.team, "the team")
        case .lightsOnly:
            return Said(enabled: state.hubIsOpen, why: state.hubIsOpen ? nil : "Only the lights are shown now")
        case .floatingLights: return Said(checked: state.home == .floating)
        case .onlyWaiting: return Said(checked: state.onlyWaiting)
        case .resumePast:
            return Said(enabled: state.hasProject, why: state.hasProject ? nil : projectFirst)
        case .quit: return Said(keyActs: state.appIsActive && state.presence.hasQuitKey)
        default: return Said()
        }
    }
}

/// Every key LampBoard answers, and where: the menu bar's, the panel's, the
/// Hub's and the terminal's (D193). A key used twice in one place by two things
/// is one of them broken, and the menu bar's hold everywhere in LampBoard.
public enum AppShortcuts {

    public enum Place: String, Sendable, CaseIterable {
        case menuBar = "Anywhere in LampBoard"
        case hub = "The Hub"
        case panel = "The panel, while it has the keys"
        case terminal = "A session's terminal"
        case everywhere = "Any application, when chosen in Settings"
    }

    public struct Use: Sendable, Equatable {
        public let place: Place
        public let key: AppKey
        public let does: String
        /// The menu bar's entry that does the same thing, so the same key is no collision.
        public let same: AppCommand?

        public init(_ place: Place, _ key: AppKey, _ does: String, same: AppCommand? = nil) {
            self.place = place
            self.key = key
            self.does = does
            self.same = same
        }
    }

    /// What LampBoard answers outside the menu bar.
    public static let others: [Use] = [
        Use(.hub, AppKey("n"), "New session… (the toolbar's button)", same: .newSession),
        Use(.hub, AppKey("n", [.shift, .command]), "New project… (the toolbar's button)", same: .newProject),
        Use(.hub, AppKey("k"), "Search or ask…", same: .searchOrAsk),
        Use(.hub, AppKey("l", [.shift, .command]), "Close the Hub, back to the column of lights"),
        Use(.hub, AppKey("\r", .command), "Show a session LampBoard only reads where it runs"),
        Use(.panel, AppKey("k"), "Search, in the panel's own bar", same: .searchOrAsk),
        Use(.panel, AppKey(","), "Settings…", same: .settings),
        Use(.panel, AppKey("n"), "New session…", same: .newSession),
        Use(.panel, AppKey("n", [.shift, .command]), "New project…", same: .newProject),
        Use(.panel, AppKey("l", [.shift, .command]), "The round: column, panel, Hub"),
        Use(.panel, AppKey("j", []), "The next row that waits"),
        Use(.panel, AppKey("k", []), "The row before"),
        Use(.panel, AppKey("o", []), "Open it"),
        Use(.panel, AppKey("e", []), "Mark it read"),
        Use(.panel, AppKey("a", []), "Allow"),
        Use(.panel, AppKey("s", []), "Always allow"),
        Use(.panel, AppKey("d", []), "Deny"),
        Use(.panel, AppKey("r", []), "Reply"),
    ] + (1...9).map { Use(.panel, AppKey(String($0), []), "Choose the option \($0)") } + [
        Use(.terminal, AppKey("c", .control), "Interrupt"),
        Use(.terminal, AppKey("d", .control), "End of input"),
        Use(.terminal, AppKey("v", .control), "Paste an image into Claude Code"),
        Use(.terminal, AppKey("\u{1B}", []), "Stop the turn"),
        Use(.terminal, AppKey("\t", .shift), "The next permission mode"),
        Use(.terminal, AppKey("o", [.option, .command]), "Option as Meta, on and off"),
        Use(.terminal, AppKey("c"), "Copy", same: .copy),
        Use(.terminal, AppKey("v"), "Paste", same: .paste),
        Use(.terminal, AppKey("a"), "Select All", same: .selectAll),
        Use(.terminal, AppKey("f"), "Find", same: .find),
        Use(.everywhere, AppKey("k", [.option, .command]), "The panel's search bar"),
        Use(.everywhere, AppKey("k", [.control, .command]), "The panel's search bar"),
    ]

    public static func all(presence: AppPresence) -> [Use] {
        AppMenus.items(presence: presence).compactMap { item in
            item.key.map { Use(.menuBar, $0, item.title, same: item.command) }
        } + others
    }

    /// Two things on one key where both are heard. The menu bar is heard in
    /// every place of LampBoard; a key of any application is heard in all of them.
    public static func collisions(presence: AppPresence, uses: [Use]? = nil) -> [String] {
        let uses = uses ?? all(presence: presence)
        var out: [String] = []
        for (index, a) in uses.enumerated() {
            for b in uses[(index + 1)...] where a.key == b.key && heardTogether(a.place, b.place) {
                if let same = a.same, same == b.same { continue }
                if a.place == .everywhere, b.place == .everywhere { continue }
                out.append("\(a.key.label): \(a.does) (\(a.place.rawValue)) and \(b.does) (\(b.place.rawValue))")
            }
        }
        return out
    }

    private static func heardTogether(_ a: Place, _ b: Place) -> Bool {
        if a == b { return true }
        if [a, b].contains(.menuBar) || [a, b].contains(.everywhere) { return true }
        // The Hub's centre is a terminal.
        return Set([a, b]) == [.hub, .terminal]
    }
}

/// Where Help leads outside the app.
public enum AppLinks {
    public static let guide = URL(string: "https://github.com/marmyx77/lampboard/blob/main/docs/guides/README.md")!
    public static let report = URL(string: "https://github.com/marmyx77/lampboard/issues/new")!
}
