import Foundation

/// One entry of a menu, as data (U3): what the App draws and what each choice does.
///
/// In 1.0 the panel's ⋯ had twenty-three to twenty-five entries in no order, the
/// same switch had three names in three places, and an error message turned up as
/// a menu entry. The menus are now built here, where a test can count them and
/// read their words, and the App only draws what it is given.
public enum MenuEntry: Equatable, Sendable {
    /// A choice: what it does, its words, a check mark when it is a switch that is
    /// on, whether it can be chosen now, and its key with ⌘, if it has one.
    case item(MenuCommand, String, checked: Bool = false, enabled: Bool = true, shortcut: String? = nil)
    case divider
    case submenu(String, [MenuEntry])
    /// A line that says something and does nothing: the lamp's summary.
    case heading(String)
}

/// What a menu entry does. The App maps each one to its action.
public enum MenuCommand: Equatable, Sendable {
    // The panel's ⋯ and the lamp
    /// `openConversations` opens the Hub (D165).
    case openConversations, newSession, legend, capabilities, onlyWaiting, muteForAnHour, resumeAlerts, away, showHidden, settings, quit
    case openPanel, toggleHome
    // A row
    /// `sessionView` is «Open in the Hub» (D162); `open` shows the session where
    /// it runs, VS Code or the Claude app.
    case open, sessionView, newConversation, rename, hide
    case dontAlert, dontBlink, focus
    case peek, markUnread, moveUp, moveDown, revealInFinder, pinDecision, unpinDecision(Int), copyAttach, toggleModel
    // The live view (D130)
    case moveHere, endSession
    /// A new conversation or a fork of the row's (D186), as chosen in the menu:
    /// kept running or not, skipping permissions or not (D185), in an account (D187).
    case start(StartPlan)
    /// «New session here…»: the form, with the row's machine and folder (D188).
    case newSessionHere
    /// «Remove this row»: one conversation off the column, until it speaks.
    case removeRow
}

/// What the panel's ⋯ needs to know.
public struct PanelMenuState: Equatable, Sendable {
    public let onlyWaiting: Bool
    public let mutedUntil: Date?
    public let isAway: Bool
    public let hiddenCount: Int

    public init(onlyWaiting: Bool, mutedUntil: Date?, isAway: Bool, hiddenCount: Int) {
        self.onlyWaiting = onlyWaiting
        self.mutedUntil = mutedUntil
        self.isAway = isAway
        self.hiddenCount = hiddenCount
    }
}

/// What the lamp's menu needs to know.
public struct LampMenuState: Equatable, Sendable {
    public let wanting: Int
    public let working: Int
    public let home: PanelHome
    public let mutedUntil: Date?
    public let isAway: Bool

    public init(wanting: Int, working: Int, home: PanelHome, mutedUntil: Date?, isAway: Bool) {
        self.wanting = wanting
        self.working = working
        self.home = home
        self.mutedUntil = mutedUntil
        self.isAway = isAway
    }
}

/// What a row's menu needs to know.
public struct RowMenuState: Equatable, Sendable {
    public let isRemote: Bool
    public let compact: Bool
    public let alias: String?
    public let folder: String
    public let status: SessionStatus
    public let isHidden: Bool
    public let isCalm: Bool
    public let isMuted: Bool
    public let isFocused: Bool
    public let notificationsEnabled: Bool
    public let hostsNewConversation: Bool
    /// The repository the row's session works in, for its decision board (D105).
    public let repository: String?
    public let pinned: [String]
    /// What reopens a background session in a terminal (D104).
    public let attachCommand: String?
    /// The governor's offer for the row (G3), in its own words.
    public let modelOffer: String?
    /// A conversation open in VS Code that can go on in LampBoard (D135).
    public let canMoveHere: Bool
    /// Where the session runs when that is outside LampBoard («VS Code», «the
    /// Claude app»), for «Show in …»; `nil` for one LampBoard has a terminal into.
    public let elsewhere: String?
    /// Whether the session can be ended from here (D168).
    public let canEnd: Bool
    /// Whether the row's one conversation can be forked (D186): a Claude Code
    /// session, alone on its row.
    public let canFork: Bool
    /// The conversation the entries of one conversation act on, by name, when the row
    /// holds several: unsaid, «End session…» ended the most urgent one.
    public let conversation: String?
    /// The other accounts a start can sign in with (D187, D188).
    public let accounts: [NewSession.Account]

    public init(isRemote: Bool, compact: Bool, alias: String?, folder: String, status: SessionStatus,
                isHidden: Bool, isCalm: Bool, isMuted: Bool, isFocused: Bool, notificationsEnabled: Bool,
                hostsNewConversation: Bool, repository: String?, pinned: [String], attachCommand: String?,
                modelOffer: String?, canMoveHere: Bool = false, elsewhere: String? = nil, canEnd: Bool = false,
                canFork: Bool = false, conversation: String? = nil, accounts: [NewSession.Account] = []) {
        self.isRemote = isRemote
        self.compact = compact
        self.alias = alias
        self.folder = folder
        self.status = status
        self.isHidden = isHidden
        self.isCalm = isCalm
        self.isMuted = isMuted
        self.isFocused = isFocused
        self.notificationsEnabled = notificationsEnabled
        self.hostsNewConversation = hostsNewConversation
        self.repository = repository
        self.pinned = pinned
        self.attachCommand = attachCommand
        self.modelOffer = modelOffer
        self.canMoveHere = canMoveHere
        self.elsewhere = elsewhere
        self.canEnd = canEnd
        self.canFork = canFork
        self.conversation = conversation
        self.accounts = accounts
    }
}

/// The three menus of the panel (U3).
public enum Menus {

    /// The panel's ⋯: the things of every day, and Settings for the rest. Eight
    /// entries, a ninth while some projects are hidden.
    public static func panel(_ state: PanelMenuState, time: (Date) -> String) -> [MenuEntry] {
        var entries: [MenuEntry] = [
            .item(.openConversations, "Open the Hub"),
            .item(.newSession, "New session…", shortcut: "n"),
            .item(.legend, "What the lights mean…"),
            .item(.capabilities, "What LampBoard can do…"),
            .divider,
            .item(.onlyWaiting, SettingsCatalog.item(.onlyWaiting).label, checked: state.onlyWaiting),
            quiet(mutedUntil: state.mutedUntil, time: time),
            .item(.away, SettingsCatalog.item(.away).label, checked: state.isAway),
        ]
        if state.hiddenCount > 0 {
            entries.append(.item(.showHidden, state.hiddenCount == 1 ? "Show 1 hidden project" : "Show \(state.hiddenCount) hidden projects"))
        }
        entries += [.divider, .item(.settings, "Settings…", shortcut: ","), .item(.quit, "Quit LampBoard")]
        return entries
    }

    /// The lamp in the menu bar: what waits, the panel, the two ways of keeping
    /// quiet, and where the panel lives — the way back out of the menu bar if the
    /// panel ever cannot be opened from it.
    public static func lamp(_ state: LampMenuState, time: (Date) -> String = { _ in "" }) -> [MenuEntry] {
        [
            .heading(summary(wanting: state.wanting, working: state.working)),
            .divider,
            .item(.openPanel, "Open the panel"),
            .item(.openConversations, "Open the Hub"),
            .divider,
            quiet(mutedUntil: state.mutedUntil, time: time),
            .item(.away, SettingsCatalog.item(.away).label, checked: state.isAway),
            .divider,
            .item(.toggleHome, state.home == .menuBar ? "Put the panel in its own window" : "Put the panel in the menu bar"),
            .item(.settings, "Settings…", shortcut: ","),
            .item(.quit, "Quit LampBoard"),
        ]
    }

    /// A row's menu (D165): the Hub first, for every row, here or on another
    /// machine; then where else the session lives, and what can be started in
    /// its folder; the ways of keeping it quiet under Quiet, the rarer things
    /// under More. Each says where it leads: «Open here», «Read the
    /// conversation» and «Open in Session view» were three names for the Hub
    /// and one for a window 2.1 no longer has (12 October 2026).
    public static func row(_ state: RowMenuState) -> [MenuEntry] {
        var entries: [MenuEntry] = [.item(.sessionView, named("Open in the Hub", "Open %@ in the Hub", state))]
        if let elsewhere = state.elsewhere { entries.append(.item(.open, named("Show in \(elsewhere)", "Show %@ in \(elsewhere)", state))) }
        // A conversation in VS Code goes on in LampBoard instead (D135).
        if state.canMoveHere { entries.append(.item(.moveHere, named("Move to LampBoard…", "Move %@ to LampBoard…", state))) }
        // What starts in its folder, as a project in the Hub offers it (D188); a
        // copy of the conversation goes on as a new one, the original stays (D186).
        entries += starts([.keepsRunning, .endsWhenClosed] + (state.canFork ? [.fork] : []), accounts: state.accounts)
        if state.hostsNewConversation { entries.append(.item(.newConversation, "New conversation in VS Code")) }
        // Ended here, wherever it runs: a session in tmux leaves no shell behind (D168).
        if state.canEnd { entries.append(.item(.endSession, named("End session…", "End %@…", state))) }
        entries.append(.divider)
        entries.append(.item(.rename, state.alias == nil ? "Rename…" : "Rename… (“\(state.folder)” underneath)"))
        entries.append(.item(.hide, "Hide", checked: state.isHidden))
        entries.append(.submenu("Quiet", quietEntries(state)))
        entries.append(.submenu("More", moreEntries(state)))
        return entries
    }

    // MARK: - Pieces

    /// An entry that acts on one conversation says which, where the row holds several.
    private static func named(_ alone: String, _ among: String, _ state: RowMenuState) -> String {
        state.conversation.map { among.replacingOccurrences(of: "%@", with: "“\($0)”") } ?? alone
    }

    /// «2 waiting · 3 working», with the zeros said in words.
    public static func summary(wanting: Int, working: Int) -> String {
        let waits = wanting == 0 ? "Nothing waiting" : "\(wanting) waiting"
        let works = working == 0 ? "nothing at work" : "\(working) working"
        return waits + " · " + works
    }

    private static func quiet(mutedUntil: Date?, time: (Date) -> String) -> MenuEntry {
        if let mutedUntil { return .item(.resumeAlerts, "Resume alerts (muted until \(time(mutedUntil)))") }
        return .item(.muteForAnHour, "Mute alerts for an hour")
    }

    private static func quietEntries(_ state: RowMenuState) -> [MenuEntry] {
        var entries: [MenuEntry] = []
        if state.notificationsEnabled { entries.append(.item(.dontAlert, "Don't alert me", checked: state.isMuted)) }
        if state.status == .awaiting { entries.append(.item(.dontBlink, "Don't blink", checked: state.isCalm)) }
        entries.append(.item(.focus, named("Focus on this session", "Focus on %@", state), checked: state.isFocused))
        return entries
    }

    private static func moreEntries(_ state: RowMenuState) -> [MenuEntry] {
        var entries: [MenuEntry] = []
        entries.append(.item(.peek, named("Open without marking as read", "Open %@ without marking as read", state)))
        if state.status == .idle { entries.append(.item(.markUnread, "Mark as unread")) }
        entries += [.item(.moveUp, "Move up"), .item(.moveDown, "Move down")]
        if !state.isRemote { entries.append(.item(.revealInFinder, "Show in Finder")) }
        if !state.isRemote, let repository = state.repository {
            entries.append(.item(.pinDecision, "Add a project rule for “\(repository)”…"))
            if !state.pinned.isEmpty {
                entries.append(.submenu("Project rules (\(state.pinned.count))", state.pinned.enumerated().map { index, text in
                    .item(.unpinDecision(index + 1), "Remove: \(text)")
                }))
            }
        }
        if let attach = state.attachCommand { entries.append(.item(.copyAttach, "Copy “\(attach)”")) }
        if let offer = state.modelOffer { entries.append(.item(.toggleModel, offer)) }
        return entries
    }
}
