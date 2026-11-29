import Foundation

/// What LampBoard is to macOS (D194).
///
/// A regular app is in the Dock and in ⌘Tab, with a menu bar, from before its
/// first window to its quit. The accessory is what LampBoard was before: the
/// lamp in the menu bar, and a Dock icon only while a window of its own is open
/// (D138). Quiet is a test's: never in the Dock, never in front, nothing
/// restored, whatever opens in it.
public enum AppPresence: String, Sendable, Equatable, CaseIterable {
    case regular, accessory, quiet

    /// What an instance is, from how it was started.
    ///
    /// `asked` is `--presence <name>`, the tests' way to a regular one. A fake
    /// home, another port, no panel or the trial is a test or a picture: an
    /// instance like that in the Dock would be one more LampBoard beside the
    /// person's.
    public static func settle(asked: String?, isFakeHome: Bool, port: UInt16, defaultPort: UInt16, headless: Bool,
                              showsInDock: Bool) -> AppPresence {
        if let asked, let named = AppPresence(rawValue: asked) { return named }
        if isFakeHome || port != defaultPort || headless { return .quiet }
        return showsInDock ? .regular : .accessory
    }

    /// Whether the app is in the Dock, with a window of its own open or not.
    public func isInDock(windowOpen: Bool) -> Bool {
        switch self {
        case .regular: return true
        case .accessory: return windowOpen
        case .quiet: return false
        }
    }

    /// Whether LampBoard may come in front of other applications at all.
    public var activates: Bool { self != .quiet }

    /// The lamp in the menu bar is the only way in without a Dock icon.
    public var needsLamp: Bool { self == .accessory }

    /// ⌘Q belongs to the app with a menu bar; an accessory's stays without one,
    /// as D138 left it.
    public var hasQuitKey: Bool { self == .regular }
}

/// Who started this run (D194).
public enum LaunchKind: String, Sendable, Equatable {
    /// The Dock, Finder, Spotlight, `open -a`, a terminal.
    case person
    /// The login item.
    case login
    /// The relaunch after an update.
    case update
    /// Started behind what the person is doing (`open -g`, an installer, macOS
    /// opening again what was open).
    case background

    /// Measured on macOS 27: an app the person opens is active already when it
    /// begins to launch, and one opened with `open -g` or by loginwindow is
    /// not. One started from a terminal is nobody's to activate, and the person
    /// typed its name.
    public static func of(isLoginItem: Bool, updateAt: Date?, now: Date, startedByLaunchServices: Bool, isActive: Bool) -> LaunchKind {
        if isLoginItem { return .login }
        if let updateAt, now.timeIntervalSince(updateAt) >= 0, now.timeIntervalSince(updateAt) < updateMarkLasts { return .update }
        if startedByLaunchServices, !isActive { return .background }
        return .person
    }

    /// How long the mark the updater leaves counts: the swap is seconds, and an
    /// old mark must not make a person's own launch a quiet one.
    public static let updateMarkLasts: TimeInterval = 300
}

/// Where the Hub was, as it is remembered while LampBoard runs: written at each
/// change and not at the quit, so that a crash comes back as a quit does.
public enum HubPlace: String, Sendable, Equatable {
    case open, minimized, closed
}

/// What opens at a launch (D194).
public struct LaunchPlan: Sendable, Equatable {
    public enum Hub: Sendable, Equatable { case no, open, minimized }
    public let hub: Hub
    /// The welcome, and the Hub once it is closed.
    public let welcome: Bool
    public let hubAfterWelcome: Bool
    /// The Hub may take the whole screen again now, or only when the person
    /// comes to it: going full screen moves the person to another Space.
    public let mayFillScreen: Bool
    /// Something that went wrong at this launch is said at once, or when the
    /// person next comes to LampBoard.
    public let mayAsk: Bool

    public static func of(presence: AppPresence, kind: LaunchKind, was: HubPlace, isFirst: Bool) -> LaunchPlan {
        guard presence == .regular else {
            return LaunchPlan(hub: .no, welcome: isFirst, hubAfterWelcome: false, mayFillScreen: false, mayAsk: true)
        }
        if isFirst { return LaunchPlan(hub: .no, welcome: true, hubAfterWelcome: true, mayFillScreen: false, mayAsk: true) }
        switch kind {
        case .person:
            return LaunchPlan(hub: .open, welcome: false, hubAfterWelcome: false, mayFillScreen: true, mayAsk: true)
        case .login, .update, .background:
            let hub: Hub = was == .open ? .open : was == .minimized ? .minimized : .no
            return LaunchPlan(hub: hub, welcome: false, hubAfterWelcome: false, mayFillScreen: false, mayAsk: false)
        }
    }
}

/// What the lights, floating, do beside the Hub (D194).
public enum LightsRule {

    /// The Hub, as it stands on the screen.
    public struct Hub: Sendable, Equatable {
        public let isVisible: Bool
        public let isMinimized: Bool
        public let appIsHidden: Bool
        public let isOnThisSpace: Bool

        public init(isVisible: Bool, isMinimized: Bool, appIsHidden: Bool, isOnThisSpace: Bool) {
            self.isVisible = isVisible
            self.isMinimized = isMinimized
            self.appIsHidden = appIsHidden
            self.isOnThisSpace = isOnThisSpace
        }

        /// On screen on the Space the person is on. Not whether another window
        /// covers it: macOS's own answer to that says «covered» of a window in
        /// plain sight (docs/03-macos).
        public var isOnScreen: Bool { isVisible && !isMinimized && !appIsHidden && isOnThisSpace }
    }

    /// Whether the floating lights are on screen. The menu bar's panel opens and
    /// closes from its lamp whatever the Hub does, and is not this rule's.
    ///
    /// `fetched`: the person asked for them — a click on the lamp, the shortcut
    /// from any application — and they stay until they look elsewhere.
    public static func floats(home: PanelHome, keepsBesideHub: Bool, hub: Hub, fetched: Bool) -> Bool {
        guard home == .floating else { return false }
        return keepsBesideHub || fetched || !hub.isOnScreen
    }

    /// How long the Hub's coming and going settles before the lights follow: one
    /// change of Space is several events, and a panel that answered each would
    /// flicker.
    public static let settle: TimeInterval = 0.25
}

/// What quitting would end, and what it asks (D194).
public enum QuitQuestion {

    public struct Ending: Sendable, Equatable {
        public enum Kind: Sendable, Equatable { case session, shell }
        public let kind: Kind
        public let name: String
        /// The machine it runs on; `nil` for this Mac.
        public let host: String?

        public init(kind: Kind, name: String, host: String? = nil) {
            self.kind = kind
            self.name = name
            self.host = host
        }

        var line: String {
            (kind == .session ? "" : "Shell in ") + name + (host.map { " on \($0)" } ?? "")
        }
    }

    /// How a quit came about. A signal and a Mac shutting down have nobody to
    /// ask; an update asked before it began.
    public enum Cause: Sendable, Equatable { case person, signal, shutdown, update }

    public struct Words: Sendable, Equatable {
        public let title: String
        public let message: String
        public let confirm: String
    }

    /// `nil` is quitting at once.
    public static func of(_ ending: [Ending], cause: Cause) -> Words? {
        guard cause == .person, !ending.isEmpty else { return nil }
        return Words(title: title(ending), message: lines(ending)
                        + "\n\nEvery other session goes on: in tmux, in the background, on other machines, in its own window. "
                        + "A conversation that ends is kept, to resume from its project.",
                     confirm: "Quit and End")
    }

    /// The same, for the question the updater asks before it quits.
    public static func update(_ ending: [Ending]) -> String? {
        ending.isEmpty ? nil : title(ending) + "\n" + lines(ending)
    }

    static func title(_ ending: [Ending]) -> String {
        let sessions = ending.filter { $0.kind == .session }.count, shells = ending.count - sessions
        var parts: [String] = []
        if sessions > 0 { parts.append(sessions == 1 ? "1 session" : "\(sessions) sessions") }
        if shells > 0 { parts.append(shells == 1 ? "1 shell" : "\(shells) shells") }
        return "Quitting ends " + parts.joined(separator: " and ") + "."
    }

    static func lines(_ ending: [Ending]) -> String {
        let shown = ending.prefix(8).map { "• " + $0.line }
        let more = ending.count > 8 ? ["• and \(ending.count - 8) more"] : []
        return (shown + more).joined(separator: "\n")
    }
}

/// The Dock (D194).
public enum DockTile {
    /// The Inbox's Needs you, the same number as the phone's; nothing at zero or
    /// when nothing says, and never a colour.
    public static func badge(needsYou: Int?) -> String? {
        guard let needsYou, needsYou > 0 else { return nil }
        return String(needsYou)
    }

    public struct Waiting: Sendable, Equatable {
        public let sessionId: String
        public let title: String
    }

    /// The conversations that wait, most urgent first, as the Dock's menu lists
    /// them; ten at most, a menu and not a column.
    public static func waiting(_ rows: [ColumnRow]) -> [Waiting] {
        let order: [SessionStatus] = [.awaiting, .failed, .ready]
        let waiting = rows.flatMap { row in
            row.members.filter { order.contains($0.session.status) }.map { (row, $0) }
        }
        return waiting.enumerated().sorted { a, b in
            let left = order.firstIndex(of: a.element.1.session.status)!, right = order.firstIndex(of: b.element.1.session.status)!
            return left != right ? left < right : a.offset < b.offset
        }.prefix(10).map { _, pair in
            let (row, member) = pair
            let name = row.count > 1 ? "\(row.displayName) · \(member.name)" : row.displayName
            return Waiting(sessionId: member.id, title: name + " · " + word(member.session.status))
        }
    }

    private static func word(_ status: SessionStatus) -> String {
        switch status {
        case .awaiting: return "needs you"
        case .failed: return "stopped"
        default: return "done, to read"
        }
    }
}

/// What the Hub was on when it was left, kept as one line (D194).
public enum HubSelection: Equatable, Sendable {
    /// A conversation, or a page of the column by its own id (the Inbox, Today, LampMaster).
    case row(String)
    case project(root: String, host: String?)

    public var stored: String {
        switch self {
        case .row(let id): return "row\t" + id
        case .project(let root, let host): return "project\t" + (host ?? "") + "\t" + root
        }
    }

    public init?(stored: String) {
        let parts = stored.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        switch parts.first {
        case "row" where parts.count == 2 && !parts[1].isEmpty: self = .row(parts[1])
        case "project" where parts.count == 3 && !parts[2].isEmpty: self = .project(root: parts[2], host: parts[1].nilIfEmpty)
        default: return nil
        }
    }
}
