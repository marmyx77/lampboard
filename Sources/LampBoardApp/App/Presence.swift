import AppKit
import LampBoardCore

/// The one place that says what LampBoard is to macOS and brings it in front
/// (D194): the activation policy, and every activation. Nothing else calls
/// `setActivationPolicy` or `activate` — `check-docs.sh` looks — so that what
/// comes in front is decided here, and a test's instance never does.
@MainActor
enum Presence {

    private(set) static var current: AppPresence = .quiet
    /// A window of LampBoard's own is open: an accessory's Dock icon (D138).
    private static var windowOpen = false
    /// How many times this run asked to come in front, for the tests.
    private(set) static var asked = 0

    /// Whether LampBoard is the application in front. Not `NSApp.isActive`, which
    /// says yes while a panel of its own holds the keyboard over another
    /// application (measured, macOS 27: a ⌘Q meant for the Finder quit LampBoard).
    static var isFront: Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier
    }

    /// Before the application runs: the policy holds from before the first
    /// window, and a Dock icon that is not wanted is gone as early as it can be.
    static func settle(port: UInt16, headless: Bool) {
        let arguments = CommandLine.arguments
        let named = arguments.firstIndex(of: "--presence").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        current = AppPresence.settle(asked: named, isFakeHome: AppConfig.isUsingHomeOverride, port: port,
                                     defaultPort: AppConfig.listenPort, headless: headless,
                                     showsInDock: Preferences().showsInDock)
        NSApplication.shared.setActivationPolicy(current.isInDock(windowOpen: false) ? .regular : .accessory)
    }

    /// «Show LampBoard in the Dock», switched while it runs.
    static func set(showsInDock: Bool) {
        guard current != .quiet else { return }
        current = showsInDock ? .regular : .accessory
        apply()
        // macOS takes the app out of front when its policy changes: the person
        // is in Settings, where they were.
        activate()
    }

    /// The Hub or a live window opened or closed: an accessory's Dock icon
    /// follows, coming in front as it appears (D138). A regular app's does not move.
    static func follow(windowOpen open: Bool) {
        windowOpen = open
        guard apply(), NSApp.activationPolicy() == .regular else { return }
        activate()
    }

    /// The app in front, when the person asked for something of it. Never for a
    /// lamp, a push, a launch behind their work, an update or an Inbox item.
    static func activate() {
        guard current.activates else { return }
        asked += 1
        NSApp.activate(ignoringOtherApps: true)
    }

    /// - Returns: whether the policy changed.
    @discardableResult
    private static func apply() -> Bool {
        let policy: NSApplication.ActivationPolicy = current.isInDock(windowOpen: windowOpen) ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return false }
        return NSApp.setActivationPolicy(policy)
    }
}
