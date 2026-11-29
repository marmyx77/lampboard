import AppKit
import LampBoardCore
import Foundation

/// Persisted panel preferences.
///
/// There are few of them and none carry consequences, so they live in
/// `UserDefaults` rather than a configuration file: losing them costs the user
/// nothing.
struct Preferences {
    private enum Key {
        static let compact = "panel.compact"
        /// The panel's left edge and its **top**. Deliberately new keys: the
        /// ones before them held the bottom, and reading that as a top would
        /// move every existing panel by its own height, once.
        static let anchorX = "panel.anchor.x"
        static let anchorTop = "panel.anchor.top"
        static let setupPromptShown = "setup.promptShown"
        static let opensSessionTab = "click.opensSessionTab"
        static let onlyWaiting = "panel.onlyWaiting"
        static let showsResting = "column.showsResting"
        /// Read only, as the seed of `rowOrder` for whoever upgrades from the
        /// pinned-rows version.
        static let pinnedWorkspaces = "panel.pinnedWorkspaces"
        static let rowOrder = "panel.rowOrder"
        static let remoteHosts = "remote.hosts"
        static let hiddenWorkspaces = "panel.hiddenWorkspaces"
        static let dismissedSessions = "panel.dismissedSessions"
        static let nodeMigrationsSent = "nodes.migrationsSent"
        static let mutedWorkspaces = "notify.mutedWorkspaces"
        static let notificationsEnabled = "notify.enabled"
        static let notifyFinished = "notify.finished"
        static let speakWaiting = "notify.speak"
        static let menuBarCounter = "menubar.counter"
        static let barShortcut = "bar.shortcut"
        static let permissionsFromPanel = "permissions.panel"
        static let bandHidden = "band.hidden"
        static let searchOff = "search.off"
        static let safetyCatchOff = "away.safetyCatchOff"
        static let tipsShown = "tips.shown"
        static let mutedUntil = "notify.mutedUntil"
        static let focusedSession = "focus.session"
        static let awayManual = "away.manual"
        static let messageSendingEnabled = "chat.sendingEnabled"
        static let presenceEnabled = "presence.enabled"
        static let usageEnabled = "usage.enabled"
        static let terminalSessions = "terminal.sessions"
        static let sessionPermissions = "sessions.permissions"
        static let agentCommands = "sessions.agentCommands"
        static let rowNames = "panel.rowNames"
        static let calmBlinkWorkspaces = "panel.calmBlink"
        static let expandedRows = "panel.expandedRows"
        static let conversationOrder = "panel.conversationOrder"
        static let menuBarIcon = "menubar.icon"
        static let panelPlacement = "panel.placement"
        static let lampMasterEnabled = "lampmaster.enabled"
        static let lampMasterInterval = "lampmaster.intervalMinutes"
        static let lampMasterModel = "lampmaster.model"
        static let lampMasterMuted = "lampmaster.muted"
        static let lampMasterAutoMuted = "lampmaster.autoMuted"
        static let lampMasterAskedBack = "lampmaster.askedBack"
        static let lampMasterTimeout = "lampmaster.timeoutSeconds"
        static let liveTheme = "live.theme"
        static let liveFontSize = "live.fontSize"
        static let liveFontFamily = "live.fontFamily"
        static let liveLineSpacing = "live.lineSpacing"
        static let liveLetterSpacing = "live.letterSpacing"
        static let liveOpensBackground = "live.opensBackground"
        static let liveCustomBackground = "live.customBackground"
        static let liveCustomText = "live.customText"
        static let liveCustomAnsi = "live.customAnsi"
        static let liveCustomCursor = "live.customCursor"
        static let liveCustomSelection = "live.customSelection"
        static let liveLook = "live.look"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = Preferences.sharedDefaults) {
        self.defaults = defaults
    }

    /// Where the preferences end up.
    ///
    /// With `LAMPBOARD_HOME` set, a separate domain is used, because the
    /// end-to-end tests launch the real app and without this detour their
    /// preferences would get mixed in with the user's: a test that switches a
    /// notification on would leave it switched on afterwards.
    static let sharedDefaults: UserDefaults = {
        guard AppConfig.isUsingHomeOverride else { return .standard }
        let suite = "com.lampboard.app.test.\(AppConfig.homeDirectory.lastPathComponent)"
        return UserDefaults(suiteName: suite) ?? .standard
    }()

    /// The preference domain this app had before it was renamed.
    ///
    /// `UserDefaults.standard` is keyed on the bundle identifier, so renaming the
    /// bundle does not move preferences: it hides them. Everything the user chose
    /// is still on disk under the old name and simply never read again.
    private static let legacyDomain = "com.clawdlight.app"

    /// Marks that the one-time import has happened, so it never runs twice.
    private static let migrationKey = "migrated.from.clawdlight"

    /// Brings across everything the previous name held, once.
    ///
    /// This is not housekeeping. What lives here is the part of the app that is
    /// **the user's**: the names they gave the rows, the order they dragged them
    /// into, where on the screen they put the panel, whether notifications are
    /// on. A rename that silently discarded that would be indistinguishable, from
    /// where they sit, from the app forgetting who they are — and the row names
    /// in particular took real thought to write and are nowhere else on disk.
    ///
    /// Everything is copied, not a chosen subset. The domain holds window frames
    /// and other keys AppKit writes without asking anybody, and a migration that
    /// listed what to carry would drop each new key added after it was written,
    /// silently, in exactly the way nobody notices for a year.
    ///
    /// It runs before anything reads a preference, so the first read already sees
    /// the imported value. That ordering is the whole of the correctness here: a
    /// getter that imports on first read — `remoteHosts` has one — will otherwise
    /// have already written its empty default and closed the door.
    static func migrateFromPreviousName(into defaults: UserDefaults = Preferences.sharedDefaults) {
        guard !AppConfig.isUsingHomeOverride else { return }
        guard !defaults.bool(forKey: migrationKey) else { return }
        defer { defaults.set(true, forKey: migrationKey) }

        guard let legacy = UserDefaults(suiteName: legacyDomain),
              let values = legacy.persistentDomain(forName: legacyDomain),
              !values.isEmpty
        else { return }

        var imported = 0
        for (key, value) in values where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
            imported += 1
        }
        Diagnostics.log("preferences: imported \(imported) keys from \(legacyDomain)")
    }

    var isCompact: Bool {
        get { defaults.bool(forKey: Key.compact) }
        nonmutating set { defaults.set(newValue, forKey: Key.compact) }
    }

    /// `true` when a lamp sits in the menu bar beside the clock. On unless it
    /// was switched off (D194): the lights step aside for the Hub, and the lamp
    /// is what always stays. A test's instance puts nothing there by itself.
    ///
    /// Independent of `home` on purpose. The icon is a second surface and
    /// not a second mode: somebody who keeps the panel floating all day may
    /// still want the lamp up there for the moments the panel is behind a full
    /// screen window, and the two switches let them have both.
    var showsMenuBarIcon: Bool {
        get { defaults.object(forKey: Key.menuBarIcon) as? Bool ?? !AppConfig.isUsingHomeOverride }
        nonmutating set { defaults.set(newValue, forKey: Key.menuBarIcon) }
    }

    /// Where the panel appears. Floating unless it was moved into the menu bar.
    ///
    /// Stored as a string rather than an integer: a number in a preferences file
    /// means nothing to whoever reads it later, and this one is going to be read
    /// by somebody debugging a panel that did not come back.
    var home: PanelHome {
        get { PanelHome(rawValue: defaults.string(forKey: Key.panelPlacement) ?? "") ?? .floating }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.panelPlacement) }
    }

    /// `true` when the click, after raising the window, also opens the session's
    /// tab. **Off by default.**
    ///
    /// It used to be on, and was switched off in the face of the evidence. Two
    /// defects, both visible only once raising the window actually started
    /// working — before that the deep link never fired, because it only fires
    /// after a successful raise:
    ///
    /// 1. VS Code asks for permission on **every** invocation ("Allow an
    ///    extension to open this URI?"). A click that asks for confirmation is
    ///    no longer a click.
    ///
    /// 2. The extension reuses the tab only if it already has one registered for
    ///    that session id (`sessionPanels.get(id)?.reveal()`); otherwise it
    ///    **creates a new one**. That always happens for integrated-terminal
    ///    sessions, which have no Claude panel at all. The result is one extra
    ///    empty tab per click.
    ///
    /// The click still keeps its promise — taking you to the right window —
    /// because that part is done by the accessibility raise, not by the deep
    /// link. Anyone who wants the tab too can switch it back on from the menu.
    var opensSessionTab: Bool {
        get { defaults.object(forKey: Key.opensSessionTab) as? Bool ?? false }
        nonmutating set { defaults.set(newValue, forKey: Key.opensSessionTab) }
    }

    /// `true` when the offer to install the hooks has already been shown.
    /// Somebody who declines once doesn't want it offered again at every startup.
    var wasSetupPromptShown: Bool {
        get { defaults.bool(forKey: Key.setupPromptShown) }
        nonmutating set { defaults.set(newValue, forKey: Key.setupPromptShown) }
    }

    // MARK: - Scale

    /// `true` when the column shows only what is waiting for something.
    var showsOnlyWaiting: Bool {
        get { defaults.bool(forKey: Key.onlyWaiting) }
        nonmutating set { defaults.set(newValue, forKey: Key.onlyWaiting) }
    }

    /// Whether the «Resting» line at the foot of the column is opened (U2).
    var showsResting: Bool {
        get { defaults.bool(forKey: Key.showsResting) }
        nonmutating set { defaults.set(newValue, forKey: Key.showsResting) }
    }

    /// The column's order, by project path. Position `i` is drawn `i`-th and is
    /// slot `i + 1`.
    ///
    /// Data the user arranged, not a derived value: it survives restarts as
    /// written, and `StateStore` gives every newly seen project a place at the
    /// bottom. Whoever upgrades from the pinned-rows version finds their pins at
    /// the top, in slot order — the pins *were* the arranged part of the old
    /// column, and everything else joins below as it is seen.
    var rowOrder: [String] {
        get {
            RowOrder.normalized(
                defaults.stringArray(forKey: Key.rowOrder)
                    ?? defaults.stringArray(forKey: Key.pinnedWorkspaces)
                    ?? []
            )
        }
        nonmutating set {
            defaults.set(RowOrder.normalized(newValue), forKey: Key.rowOrder)
        }
    }

    /// Machines whose sessions join the column, by the name ssh knows them under.
    ///
    /// Set in the Settings window; validated on both sides of the store, because
    /// a name becomes an argument to `ssh`. Whoever upgrades from the file-based
    /// version finds the hosts of `~/.lampboard/remotes` imported the first time
    /// this is read — the one write a getter is allowed, and it happens once —
    /// and the file is not consulted again.
    var remoteHosts: [String] {
        get {
            if let stored = defaults.stringArray(forKey: Key.remoteHosts) {
                return stored.filter(RemoteHostList.isUsable)
            }
            let imported = RemoteHostList.parse(
                (try? String(contentsOf: AppConfig.remoteHostsFile, encoding: .utf8)) ?? ""
            )
            defaults.set(imported, forKey: Key.remoteHosts)
            return imported
        }
        nonmutating set {
            var seen = Set<String>()
            defaults.set(
                newValue.map { $0.trimmed }.filter { RemoteHostList.isUsable($0) && seen.insert($0).inserted },
                forKey: Key.remoteHosts
            )
        }
    }

    /// The names the user gave to rows, by folder (`RowNames`).
    var rowNames: [String: String] {
        get { (defaults.dictionary(forKey: Key.rowNames) as? [String: String]) ?? [:] }
        nonmutating set { defaults.set(newValue, forKey: Key.rowNames) }
    }

    /// Rows the user took off the column, by session id, with the moment.
    ///
    /// Kept across restarts because the reason they were removed does not end
    /// when the panel does: a chat tab closed while its process stayed loaded is
    /// still closed tomorrow. Entries older than `sessionStaleAfter` are dropped
    /// on the way in — past that the row would have gone by itself, so the record
    /// is only a way to hide a session somebody may want back.
    var dismissedSessions: [String: Date] {
        get {
            let stored = (defaults.dictionary(forKey: Key.dismissedSessions) as? [String: Double]) ?? [:]
            let horizon = Date().addingTimeInterval(-AppConfig.sessionStaleAfter)
            return stored.compactMapValues { seconds in
                let moment = Date(timeIntervalSince1970: seconds)
                return moment > horizon ? moment : nil
            }
        }
        nonmutating set {
            defaults.set(
                newValue.mapValues(\.timeIntervalSince1970), forKey: Key.dismissedSessions
            )
        }
    }

    /// Projects collected into the summary row, by path.
    var hiddenWorkspaces: Set<String> {
        get { readSet(Key.hiddenWorkspaces) }
        nonmutating set { writeSet(newValue, to: Key.hiddenWorkspaces) }
    }

    /// The nodes the panel's own choices were merged into once (W5, §2.12).
    var nodeMigrationsSent: Set<String> {
        get { readSet(Key.nodeMigrationsSent) }
        nonmutating set { writeSet(newValue, to: Key.nodeMigrationsSent) }
    }

    /// Projects whose amber dot does not blink, by path.
    var calmBlinkWorkspaces: Set<String> {
        get { readSet(Key.calmBlinkWorkspaces) }
        nonmutating set { writeSet(newValue, to: Key.calmBlinkWorkspaces) }
    }

    /// Rows the user opened to see the sessions inside, by row id.
    ///
    /// By row id and not by folder, because a folder can hold a Claude row and a
    /// Codex row and each is opened on its own. The id already carries both.
    ///
    /// A row stays in here even when its project drops back to a single session.
    /// Opening is a statement about the project, "I want to see inside this one",
    /// not about how many sessions it happens to hold right now: an opening that
    /// evaporated on its own would not come back when a second session started,
    /// and that is the worse surprise.
    var expandedRows: Set<String> {
        get { readSet(Key.expandedRows) }
        nonmutating set { writeSet(newValue, to: Key.expandedRows) }
    }

    /// The order the user put a project's conversations in, by project.
    ///
    /// By session id, and that is the bargain rather than an oversight: a
    /// conversation has no identity that outlives its process, so a place given to
    /// one lasts exactly as long as the conversation. Ids that no longer exist
    /// cost a few bytes and can never be shown again, since none is ever reused.
    var conversationOrder: [String: [String]] {
        get { (defaults.dictionary(forKey: Key.conversationOrder) as? [String: [String]]) ?? [:] }
        nonmutating set { defaults.set(newValue, forKey: Key.conversationOrder) }
    }

    // MARK: - Notifications

    /// `true` when the panel sends system notifications.
    ///
    /// **Off by default**, and not out of generic caution: switching it on makes
    /// the macOS authorization prompt appear, and a prompt should be shown when
    /// somebody has asked for it.
    var notificationsEnabled: Bool {
        get { defaults.bool(forKey: Key.notificationsEnabled) }
        nonmutating set { defaults.set(newValue, forKey: Key.notificationsEnabled) }
    }

    /// Also a notification when a turn finishes with an answer, carrying its
    /// first line (5.6). Off by default: with two dozen sessions it is a stream,
    /// and the panel's green already says it for those who glance.
    /// The live view's theme (D130): an id of `LiveTheme.presets`.
    var liveTheme: String {
        get {
            let stored = defaults.string(forKey: Key.liveTheme)
            if stored == LiveTheme.fromVSCodeId || stored == LiveTheme.customId { return stored! }
            return LiveTheme.named(stored).id
        }
        nonmutating set { defaults.set(newValue, forKey: Key.liveTheme) }
    }

    /// The live view's text size, in points, within `LiveTheme.fontSizes`.
    var liveFontSize: Double {
        get {
            let stored = defaults.double(forKey: Key.liveFontSize)
            return stored == 0 ? LiveTheme.defaultFontSize : LiveTheme.clampedFontSize(stored)
        }
        nonmutating set { defaults.set(LiveTheme.clampedFontSize(newValue), forKey: Key.liveFontSize) }
    }

    /// The live view's font family (D142): `""` is the system's fixed-pitch font.
    var liveFontFamily: String {
        get { defaults.string(forKey: Key.liveFontFamily) ?? "" }
        nonmutating set { defaults.set(newValue, forKey: Key.liveFontFamily) }
    }

    /// The space between the live view's lines, within `LiveTheme.lineSpacings`.
    var liveLineSpacing: Double {
        get {
            let stored = defaults.double(forKey: Key.liveLineSpacing)
            return stored == 0 ? 1 : LiveTheme.clampedLineSpacing(stored)
        }
        nonmutating set { defaults.set(LiveTheme.clampedLineSpacing(newValue), forKey: Key.liveLineSpacing) }
    }

    /// How tight the live view's letters sit, within `LiveTheme.letterSpacings` (D146).
    var liveLetterSpacing: Double {
        get {
            let stored = defaults.double(forKey: Key.liveLetterSpacing)
            return stored == 0 ? 1 : LiveTheme.clampedLetterSpacing(stored)
        }
        nonmutating set { defaults.set(LiveTheme.clampedLetterSpacing(newValue), forKey: Key.liveLetterSpacing) }
    }

    /// The custom theme's two colours (D148), `#rrggbb`.
    var liveCustomBackground: String {
        get { defaults.string(forKey: Key.liveCustomBackground).flatMap(VSCodeTheme.hex6) ?? "#f4efe6" }
        nonmutating set { defaults.set(newValue, forKey: Key.liveCustomBackground) }
    }
    var liveCustomText: String {
        get { defaults.string(forKey: Key.liveCustomText).flatMap(VSCodeTheme.hex6) ?? "#22201c" }
        nonmutating set { defaults.set(newValue, forKey: Key.liveCustomText) }
    }
    /// The custom look's sixteen ANSI colours (D167); `nil` until one is picked.
    var liveCustomAnsi: [String]? {
        get {
            let list = (defaults.stringArray(forKey: Key.liveCustomAnsi) ?? []).compactMap(VSCodeTheme.hex6)
            return list.count == 16 ? list : nil
        }
        nonmutating set { defaults.set(newValue, forKey: Key.liveCustomAnsi) }
    }
    var liveCustomCursor: String? {
        get { defaults.string(forKey: Key.liveCustomCursor).flatMap(VSCodeTheme.hex6) }
        nonmutating set { defaults.set(newValue, forKey: Key.liveCustomCursor) }
    }
    var liveCustomSelection: String? {
        get { defaults.string(forKey: Key.liveCustomSelection).flatMap(VSCodeTheme.hex6) }
        nonmutating set { defaults.set(newValue, forKey: Key.liveCustomSelection) }
    }

    /// The custom look as it is now, every colour filled in.
    var liveCustomTheme: LiveTheme {
        LiveTheme.custom(background: liveCustomBackground, text: liveCustomText, ansi: liveCustomAnsi,
                         cursor: liveCustomCursor, selection: liveCustomSelection)
    }

    /// Custom, starting from `preset`'s colours, to change from there.
    func startCustom(from preset: LiveTheme) {
        liveCustomBackground = preset.card
        liveCustomText = preset.text
        liveCustomAnsi = preset.ansi ?? LiveTheme.defaultAnsi(dark: preset.isDark)
        liveCustomCursor = nil
        liveCustomSelection = nil
        liveTheme = LiveTheme.customId
    }

    /// All of it, as a live window's terminal takes it.
    ///
    /// «Like my VS Code» reads VS Code each time it is applied; without a VS
    /// Code to read, its light theme stands in (D144). «Custom» is the two
    /// colours picked (D148).
    var liveAppearance: LiveAppearance {
        if liveTheme == LiveTheme.customId {
            return LiveAppearance(theme: liveCustomTheme,
                                  fontSize: liveFontSize, fontFamily: liveFontFamily, lineSpacing: liveLineSpacing,
                                  letterSpacing: liveLetterSpacing)
        }
        guard liveTheme == LiveTheme.fromVSCodeId else {
            return LiveAppearance(theme: LiveTheme.named(liveTheme), fontSize: liveFontSize,
                                  fontFamily: liveFontFamily, lineSpacing: liveLineSpacing, letterSpacing: liveLetterSpacing)
        }
        let mine = VSCodeReader.read()
        return LiveAppearance(theme: mine?.theme ?? LiveTheme.named("vscode-light"), fontSize: liveFontSize,
                              fontFamily: liveFontFamily.isEmpty ? mine?.fontFamily : liveFontFamily,
                              lineSpacing: liveLineSpacing, letterSpacing: liveLetterSpacing)
    }


    /// A click on the row of a session LampBoard has a terminal into opens it in
    /// the Hub rather than jumping elsewhere (D130, D165). On by default since
    /// 2.2: the Hub is where a session is worked with.
    /// 2.1 and before kept this off for a window of LampBoard's; since 2.2 it
    /// means the Hub, on by default. An «off» left from then is cleared once
    /// (13 October 2026), and a choice made after it is kept.
    func clearLiveOpensBackgroundFromBeforeTheHub() {
        let migrated = "live.opensBackground.hubDefault"
        guard !defaults.bool(forKey: migrated) else { return }
        defaults.set(true, forKey: migrated)
        if defaults.object(forKey: Key.liveOpensBackground) as? Bool == false { defaults.removeObject(forKey: Key.liveOpensBackground) }
    }

    /// The permission mode of every session LampBoard starts or resumes
    /// (D169): Auto unless the person chose (D202). Only Settings writes it,
    /// when a choice is made there, so nothing stored means nobody chose.
    var sessionPermissions: NewSession.Permissions {
        get { NewSession.Permissions.named(defaults.string(forKey: Key.sessionPermissions)) }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.sessionPermissions) }
    }

    /// The person's own agents, as Settings › Acting on sessions keeps them
    /// (r5.3 §21): one per line, `Name = command`.
    var agentCommandsText: String {
        get { defaults.string(forKey: Key.agentCommands) ?? "" }
        nonmutating set { defaults.set(newValue, forKey: Key.agentCommands) }
    }

    var agentCommands: [SessionAgent] { SessionAgent.commands(fromText: agentCommandsText).commands }

    var liveOpensBackground: Bool {
        get { defaults.object(forKey: Key.liveOpensBackground) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Key.liveOpensBackground) }
    }

    /// Where the helper draws with Claude Code's look (D134): a
    /// `ModLook.Reach`, in LampBoard's windows unless changed.
    var liveLook: String {
        get { ModLook.Reach.named(defaults.string(forKey: Key.liveLook)).rawValue }
        nonmutating set { defaults.set(newValue, forKey: Key.liveLook) }
    }

    var notifyFinished: Bool {
        get { defaults.bool(forKey: Key.notifyFinished) }
        nonmutating set { defaults.set(newValue, forKey: Key.notifyFinished) }
    }

    /// A session waiting for you is also said aloud, to someone away from the
    /// keys (D117). Off by default: a Mac that talks is a surprise to opt into.
    var speakWaiting: Bool {
        get { defaults.bool(forKey: Key.speakWaiting) }
        nonmutating set { defaults.set(newValue, forKey: Key.speakWaiting) }
    }

    /// The menu bar lamp carries `wanting · working` beside it. Off by default,
    /// so nobody's menu bar changes width on an update they did not ask for.
    var menuBarCounter: Bool {
        get { defaults.bool(forKey: Key.menuBarCounter) }
        nonmutating set { defaults.set(newValue, forKey: Key.menuBarCounter) }
    }

    /// The shortcut that reaches the bar from any application (D77). Off by
    /// default: a global shortcut is a claim on the whole Mac.
    var barShortcut: BarShortcut {
        get { BarShortcut.stored(defaults.string(forKey: Key.barShortcut)) }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.barShortcut) }
    }

    /// The panel answers permissions a session would put to its dialog (D73,
    /// D80). Off by default: it is a capability, not a convenience.
    /// The band above each session's prompt (D84): on unless switched off — it
    /// shows only while something waits, and what it shows is the queue's.
    var bandEnabled: Bool {
        get { !defaults.bool(forKey: Key.bandHidden) }
        nonmutating set { defaults.set(!newValue, forKey: Key.bandHidden) }
    }

    /// The tips already shown, by name, with when (U5): each once, one a day.
    var tipsShown: [String: Date] {
        get {
            (defaults.dictionary(forKey: Key.tipsShown) as? [String: Double] ?? [:])
                .mapValues { Date(timeIntervalSince1970: $0) }
        }
        nonmutating set { defaults.set(newValue.mapValues(\.timeIntervalSince1970), forKey: Key.tipsShown) }
    }

    /// The safety catch while away (D116): on unless switched off in Settings,
    /// Acting on sessions (U3).
    var safetyCatch: Bool {
        get { !defaults.bool(forKey: Key.safetyCatchOff) }
        nonmutating set { defaults.set(!newValue, forKey: Key.safetyCatchOff) }
    }

    /// The search index (0.7): kept up unless switched off; local, no token.
    var searchIndexed: Bool {
        get { !defaults.bool(forKey: Key.searchOff) }
        nonmutating set { defaults.set(!newValue, forKey: Key.searchOff) }
    }

    var permissionsFromPanel: Bool {
        get { defaults.bool(forKey: Key.permissionsFromPanel) }
        nonmutating set { defaults.set(newValue, forKey: Key.permissionsFromPanel) }
    }

    /// Projects that generate no notifications, by path.
    /// It silences the alerts, **never** the color.
    var mutedWorkspaces: Set<String> {
        get { readSet(Key.mutedWorkspaces) }
        nonmutating set { writeSet(newValue, to: Key.mutedWorkspaces) }
    }

    /// The session in the foreground (§5.3, G1), or none: while there is one,
    /// the others' notifications wait.
    var focusedSession: String? {
        get { defaults.string(forKey: Key.focusedSession) }
        nonmutating set {
            if let newValue { defaults.set(newValue, forKey: Key.focusedSession) }
            else { defaults.removeObject(forKey: Key.focusedSession) }
        }
    }

    /// "I'm away", said from the panel's menu (A1). The screen locked for a few
    /// minutes says it too, without this.
    var awayManual: Bool {
        get { defaults.bool(forKey: Key.awayManual) }
        nonmutating set { defaults.set(newValue, forKey: Key.awayManual) }
    }

    /// Moment until which every notification is suspended.
    var mutedUntil: Date? {
        get {
            let stamp = defaults.double(forKey: Key.mutedUntil)
            guard stamp > 0 else { return nil }
            let date = Date(timeIntervalSince1970: stamp)
            return date > Date() ? date : nil
        }
        nonmutating set {
            defaults.set(newValue?.timeIntervalSince1970 ?? 0, forKey: Key.mutedUntil)
        }
    }

    // MARK: - Integration

    /// `true` when the panel declares your presence at the Mac.
    /// **Off by default**: it inverts a Claude Code behavior.
    var presenceEnabled: Bool {
        get { defaults.bool(forKey: Key.presenceEnabled) }
        nonmutating set { defaults.set(newValue, forKey: Key.presenceEnabled) }
    }

    /// `true` when the foot of the column shows how much of the account's
    /// allowance is gone.
    ///
    /// **Off by default, and this is the one switch that must stay off.** Every
    /// other thing this app does happens on the Mac; this one asks Anthropic, with
    /// Claude Code's own sign-in, every couple of minutes. That is a promise about
    /// the product — see the README — and a promise is not something to change on
    /// somebody's behalf because the feature is useful.
    var usageEnabled: Bool {
        get { defaults.bool(forKey: Key.usageEnabled) }
        nonmutating set { defaults.set(newValue, forKey: Key.usageEnabled) }
    }

    /// Whether sessions in folders no editor claims — `claude` in a terminal —
    /// get rows (D25). Off by default: the first click on one asks for an
    /// Automation permission for that terminal application (D8).
    var showsTerminalSessions: Bool {
        get { defaults.bool(forKey: Key.terminalSessions) }
        nonmutating set { defaults.set(newValue, forKey: Key.terminalSessions) }
    }

    /// `true` when the panel is allowed to send messages into sessions.
    ///
    /// **Off by default**, and it is the only feature here whose default is about
    /// safety rather than noise. Delivery works by leaving a file in
    /// `~/.lampboard/inbox/`, and the reader is a shell script Claude Code
    /// spawns — it cannot know who wrote that file. Permissions keep other
    /// accounts out and cannot keep out anything running as you, so while this is
    /// on, any process on your machine can start a turn that speaks in your voice,
    /// with your tools.
    ///
    /// While it is off, the message listener is **not registered at all**: no
    /// hook, no listener, no mailbox. The chat window still reads everything.
    var messageSendingEnabled: Bool {
        get { defaults.bool(forKey: Key.messageSendingEnabled) }
        nonmutating set { defaults.set(newValue, forKey: Key.messageSendingEnabled) }
    }

    // MARK: - LampMaster

    /// Whether LampMaster's hourly round runs. **Off by default**, for the same
    /// reason as the allowance strip: it sends pieces of the user's
    /// conversations to Anthropic and spends their allowance, and that is a
    /// choice to make, not a default to discover (D60).
    var lampMasterEnabled: Bool {
        get { defaults.bool(forKey: Key.lampMasterEnabled) }
        nonmutating set { defaults.set(newValue, forKey: Key.lampMasterEnabled) }
    }

    /// Minutes between rounds, kept inside `LampMasterSchedule.intervalRange`.
    var lampMasterInterval: TimeInterval {
        get {
            let minutes = defaults.double(forKey: Key.lampMasterInterval)
            return LampMasterSchedule.clamp(minutes > 0 ? minutes * 60 : LampMasterSchedule.defaultInterval)
        }
        nonmutating set { defaults.set(LampMasterSchedule.clamp(newValue) / 60, forKey: Key.lampMasterInterval) }
    }

    /// One of `LampMasterCommand.models`; anything else reads as the default.
    var lampMasterModel: String {
        get {
            let stored = defaults.string(forKey: Key.lampMasterModel)
            return stored.flatMap { LampMasterCommand.models.contains($0) ? $0 : nil } ?? LampMasterCommand.defaultModel
        }
        nonmutating set { defaults.set(newValue, forKey: Key.lampMasterModel) }
    }

    /// The kinds of suggestion switched off with "Don't suggest this kind again".
    var lampMasterMuted: Set<LampMasterAdvice.Suggestion.Kind> {
        get { Set(readSet(Key.lampMasterMuted).compactMap(LampMasterAdvice.Suggestion.Kind.init(rawValue:))) }
        nonmutating set { writeSet(Set(newValue.map(\.rawValue)), to: Key.lampMasterMuted) }
    }

    /// The kinds that switched themselves off (D5), with why, as Settings says it.
    var lampMasterAutoMuted: [LampMasterAdvice.Suggestion.Kind: String] {
        get {
            let stored = defaults.dictionary(forKey: Key.lampMasterAutoMuted) as? [String: String] ?? [:]
            return Dictionary(uniqueKeysWithValues: stored.compactMap { key, value in
                LampMasterAdvice.Suggestion.Kind(rawValue: key).map { ($0, value) }
            })
        }
        nonmutating set {
            defaults.set(Dictionary(uniqueKeysWithValues: newValue.map { ($0.key.rawValue, $0.value) }), forKey: Key.lampMasterAutoMuted)
        }
    }

    /// When each kind was asked back with "Suggest again": its record counts
    /// from then, or it would switch itself off again at the next round.
    var lampMasterAskedBack: [LampMasterAdvice.Suggestion.Kind: Date] {
        get {
            let stored = defaults.dictionary(forKey: Key.lampMasterAskedBack) as? [String: Double] ?? [:]
            return Dictionary(uniqueKeysWithValues: stored.compactMap { key, value in
                LampMasterAdvice.Suggestion.Kind(rawValue: key).map { ($0, Date(timeIntervalSince1970: value)) }
            })
        }
        nonmutating set {
            defaults.set(Dictionary(uniqueKeysWithValues: newValue.map { ($0.key.rawValue, $0.value.timeIntervalSince1970) }),
                         forKey: Key.lampMasterAskedBack)
        }
    }

    /// The round's deadline. Not in the Settings window: it exists so the
    /// end-to-end suite can prove the deadline without waiting two minutes.
    var lampMasterTimeout: TimeInterval {
        let seconds = defaults.double(forKey: Key.lampMasterTimeout)
        return seconds > 0 ? seconds : LampMasterCommand.timeout
    }

    // MARK: - Persisted sets

    /// Adds or removes an element from a set, returning the new value.
    /// Preferences are values: they get replaced, not modified in place.
    static func toggling(_ element: String, in set: Set<String>) -> Set<String> {
        set.contains(element) ? set.subtracting([element]) : set.union([element])
    }

    // The arrangement itself lives in `RowOrder`, in Core: deciding where a row
    // goes — and so which project a key addresses — is a domain decision, and
    // decisions that live in the shell are decisions no test can see.

    private func readSet(_ key: String) -> Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    private func writeSet(_ value: Set<String>, to key: String) {
        // Sorted: keeps the plist readable and any comparison stable.
        defaults.set(value.sorted(), forKey: key)
    }

    /// The remembered edge of the panel: its left, and its **top**.
    ///
    /// The top, because that is the edge every resize holds still, and an
    /// anchor that disagrees with the resize is what walked the panel off the
    /// bottom of the screen a launch at a time. See `PanelPlacement`.
    ///
    /// The old keys held the bottom left. They are not read any more and not
    /// converted either: converting would need the height the panel had when it
    /// was saved, which was never written down. An install that had one comes
    /// back hung off the menu bar, which is where it was trying to get to.
    var savedAnchor: NSPoint? {
        guard defaults.object(forKey: Key.anchorX) != nil,
              defaults.object(forKey: Key.anchorTop) != nil else {
            return nil
        }
        return NSPoint(
            x: defaults.double(forKey: Key.anchorX),
            y: defaults.double(forKey: Key.anchorTop)
        )
    }

    func saveAnchor(_ anchor: NSPoint) {
        defaults.set(anchor.x, forKey: Key.anchorX)
        defaults.set(anchor.y, forKey: Key.anchorTop)
    }

    /// What a screen actually shows, which already excludes the menu bar.
    static func visibleArea(of screen: NSScreen?) -> NSRect {
        (screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    /// The frame for a panel of this size, hung where it was left and kept whole
    /// on the screen it is on.
    static func placed(size: NSSize, anchor: NSPoint?, on screen: NSScreen?) -> NSRect {
        let visible = visibleArea(of: screen)
        let hung = anchor.flatMap { candidate -> NSPoint? in
            // A remembered point on a monitor that has been unplugged is not a
            // place. Anything that still lands on a screen is honoured, and the
            // clamp does the rest.
            NSScreen.screens.contains { $0.visibleFrame.contains(candidate) } ? candidate : nil
        } ?? PanelPlacement.defaultAnchor(size: size, in: visible)
        let onScreen = NSScreen.screens.first { $0.visibleFrame.contains(hung) }
        return PanelPlacement.frame(
            hangingFrom: hung, size: size, in: visibleArea(of: onScreen ?? screen)
        )
    }
}
