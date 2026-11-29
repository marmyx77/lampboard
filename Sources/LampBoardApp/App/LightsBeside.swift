import AppKit
import LampBoardCore

/// The floating lights beside the Hub (D194): they step aside while the Hub is
/// on screen on the Space the person is on, and come back when it is closed,
/// minimised, hidden or elsewhere. What is decided is `LightsRule`; this listens
/// to macOS and lets a moment pass, so that one change of Space is one change.
@MainActor
final class LightsBeside {

    private weak var panel: PanelController?
    private let hub: () -> LightsRule.Hub
    private let keeps: () -> Bool
    private var settling: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    /// The person asked for the lights while the Hub is on screen: they stay
    /// until they look elsewhere, as a menu bar's panel does.
    private(set) var fetched = false
    /// The Hub is about to open: at a launch, the lights are not shown first to
    /// be taken away a moment later.
    var expectsHub = false
    /// The Hub is going in or out of full screen: for longer than the settle it is
    /// on neither Space, and the lights would come and go (measured: twice).
    private var betweenSpaces = false
    /// How many times the lights came or went, for the tests: no flicker is a number.
    private(set) var changes = 0

    init(panel: PanelController, hub: @escaping () -> LightsRule.Hub, keeps: @escaping () -> Bool) {
        self.panel = panel
        self.hub = hub
        self.keeps = keeps
        let center = NotificationCenter.default
        let mine: (Notification) -> Bool = { ($0.object as? NSWindow)?.identifier?.rawValue == HubWindowController.windowId }
        for name in [NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification,
                     NSWindow.didChangeOcclusionStateNotification, NSWindow.didEnterFullScreenNotification,
                     NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard mine(note) else { return }
                MainActor.assumeIsolated { self?.changed() }
            })
        }
        for (name, moving) in [(NSWindow.willEnterFullScreenNotification, true), (NSWindow.willExitFullScreenNotification, true),
                               (NSWindow.didEnterFullScreenNotification, false), (NSWindow.didExitFullScreenNotification, false)] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard mine(note) else { return }
                MainActor.assumeIsolated { self?.move(moving) }
            })
        }
        for name in [NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.changed() }
            })
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.changed() }
        }
        // The app hidden, its lights stay: they are what is left of it.
        panel.panel.canHide = Presence.current != .regular
    }

    /// Whether the floating lights belong on screen now.
    var floats: Bool {
        guard let panel else { return true }
        var hub = self.hub()
        if expectsHub { hub = LightsRule.Hub(isVisible: true, isMinimized: false, appIsHidden: false, isOnThisSpace: true) }
        return LightsRule.floats(home: panel.home, keepsBesideHub: keeps() || Presence.current != .regular, hub: hub, fetched: fetched)
    }

    private func move(_ moving: Bool) {
        betweenSpaces = moving
        guard moving else { return }
        // One that macOS refused says nothing more: the lights do not wait on it for ever.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.betweenSpaces else { return }
            self.betweenSpaces = false
            self.follow()
        }
    }

    /// Something moved: looked at once it has settled.
    func changed() {
        settling?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.follow() }
        settling = work
        DispatchQueue.main.asyncAfter(deadline: .now() + LightsRule.settle, execute: work)
    }

    /// The lights asked for, over the Hub if it is there; with the keyboard, so
    /// that looking elsewhere is something macOS says.
    func fetch() {
        guard let panel, panel.home == .floating else { return }
        if !floats { fetched = true }
        panel.panel.orderFrontRegardless()
        if fetched { panel.panel.makeKey() }
    }

    /// The panel lost the keyboard: what was fetched goes back aside.
    func lookedElsewhere() {
        guard fetched else { return }
        fetched = false
        changed()
    }

    /// The lamp clicked while the lights float: fetched, or put away again when
    /// they were fetched over the Hub.
    func lampClicked() {
        if fetched, panel?.panel.isVisible == true {
            fetched = false
            follow()
        } else {
            fetch()
        }
    }

    func follow() {
        settling?.cancel()
        settling = nil
        guard let panel, panel.home == .floating, !betweenSpaces else { return }
        panel.panel.canHide = Presence.current != .regular
        let wanted = floats
        guard wanted != panel.panel.isVisible else { return }
        changes += 1
        Diagnostics.log("lights: \(wanted ? "back" : "aside")")
        if wanted {
            panel.panel.orderFrontRegardless()
        } else {
            Tooltip.hide()
            panel.panel.orderOut(nil)
        }
    }
}
