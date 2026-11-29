import AppKit
import LampBoardCore
import SwiftUI

/// The panel's own tooltips, because AppKit's never appear here.
///
/// WHY THIS EXISTS
/// `.help(…)` compiles, reads well, and shows nothing in this app. A tooltip is
/// put on screen by `NSToolTipManager`, which wants the window under the pointer
/// to be key and the application to be active — and this panel is neither by
/// design: it is a `nonactivatingPanel` that becomes key only in the instant of a
/// click, so that clicking a light does not take the focus away from the editor
/// (D5). Every `.help` on a row was therefore dead text, and the row's whole
/// second layer — the exact context figure, the model, the folder under a renamed
/// row, the slot — was written and never displayed.
///
/// So the panel carries its own. One borderless window, reused, that ignores the
/// mouse entirely and never becomes key: it cannot be hovered, cannot be clicked,
/// and cannot take the focus from anything.
@MainActor
enum Tooltip {

    /// How long the pointer has to rest before the text appears.
    ///
    /// Long enough that crossing the column on the way somewhere else stays
    /// silent, short enough that stopping on a row feels answered. AppKit's own
    /// delay is user-configurable and unreadable from here; this is the value the
    /// prototype was played with.
    private static let delay: TimeInterval = 0.45

    private static var panel: NSPanel?
    private static var pending: DispatchWorkItem?
    private static var dismissals: Any?
    /// Where the pointer was when the card was last shown or replaced. An exit
    /// reported with the pointer still there was not the pointer leaving (U1).
    private static var shownAt: NSPoint?
    /// The window the card explains, and a check every second that it is still
    /// there under the pointer: an exit that never comes — the panel ordered out
    /// under a still pointer — must not strand the card.
    private static weak var owner: NSWindow?
    /// The view whose hover asked for the card. In a window wider than its rows
    /// (the Hub) the card goes beside it rather than beside the window.
    private static weak var item: NSView?
    private static var watchdog: Timer?

    /// What a tooltip can be: a sentence, or a row's whole second layer.
    /// The same with where each is drawn, from the top left of `view`, for what is measured beside the mock.
    static func boxes(under view: NSView, in root: NSView? = nil) -> [[String: Any]] {
        let root = root ?? view
        var own: [[String: Any]] = []
        if let passive = view as? TooltipAnchor.Passive, !passive.words.isEmpty {
            let box = passive.convert(passive.bounds, to: root)
            own = [["words": passive.words, "x": box.minX, "y": root.isFlipped ? box.minY : root.bounds.height - box.maxY, "w": box.width, "h": box.height]]
        }
        return own + view.subviews.flatMap { boxes(under: $0, in: root) }
    }

    /// The first drawn view whose words begin so, for a test's click on it.
    static func anchor(under view: NSView?, startingWith words: String) -> NSView? {
        guard let view else { return nil }
        if let passive = view as? TooltipAnchor.Passive, passive.words.hasPrefix(words) { return passive }
        for child in view.subviews { if let found = anchor(under: child, startingWith: words) { return found } }
        return nil
    }

    /// Whether a test reads what is drawn: a fake home, unless the run measures the drawing itself.
    static let isObserved = AppConfig.isUsingHomeOverride && ProcessInfo.processInfo.environment["LAMPBOARD_UNOBSERVED"] == nil

    enum Content {
        /// Words made only when they are asked for: a heading's card, at every redraw of the column.
        case later(() -> String)
        /// The same of a row's card, which spells dates and figures.
        case cardLater(() -> RowSummary)
        /// One line, for a control that does one thing.
        case text(String)
        /// A row: fields, the context bar, what each session of a group is doing.
        case card(RowSummary)
        /// One account's allowance: every limit, its bar, and when it comes back.
        /// Its own case rather than a `RowSummary` with the session parts left
        /// blank — an allowance has no state and no last message, and filling those
        /// in to reuse the view would put a status word on a thing with no status.
        case allowance(AllowanceReport)

        var words: String {
            switch self {
            case .text(let text): return text
            case .later(let text): return text()
            case .cardLater(let card): return Self.card(card()).words
            case .card(let card): return ([card.title] + card.sessions + [card.keys]).joined(separator: " | ")
            case .allowance: return "allowance"
            }
        }
    }

    /// The words of every tooltip and of every `drawn` mark under `view`, off the views drawn now: what the tests ask.
    static func words(under view: NSView) -> [String] {
        let own = (view as? TooltipAnchor.Passive).map { [$0.words] } ?? []
        return own + view.subviews.flatMap { words(under: $0) }
    }

    /// Shows something under the pointer once it has rested there.
    ///
    /// Calling it again while one is up replaces it without waiting: moving
    /// between two rows should read as one tooltip following the pointer, not as
    /// a flicker and a new delay.
    static func show(_ content: Content, from item: NSView? = nil) {
        pending?.cancel()
        Self.item = item

        if panel?.isVisible == true {
            present(content)
            return
        }

        let work = DispatchWorkItem { present(content) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    static func show(_ text: String) { show(.text(text)) }
    static func show(_ summary: RowSummary) { show(.card(summary)) }
    static func show(_ report: AllowanceReport) { show(.allowance(report)) }

    static func hide() {
        pending?.cancel()
        pending = nil
        shownAt = nil
        owner = nil
        item = nil
        watchdog?.invalidate()
        watchdog = nil
        panel?.orderOut(nil)
    }

    /// Whether the window being explained is still on screen under the pointer.
    private static var ownerStillThere: Bool {
        guard let owner else { return false }
        return owner.isVisible && owner.frame.contains(NSEvent.mouseLocation)
    }

    /// The pointer left the thing being explained — or so a hover handler says.
    ///
    /// SwiftUI also reports an exit when it rebuilds the view under a pointer
    /// that has not moved: measured on the test Mac, a card left alone vanished
    /// after about seven seconds, with nothing touched. A pointer that has not
    /// moved has not left anything, so that exit is ignored. A row that moves
    /// away under a still pointer is dealt with where the rows are ordered
    /// (`TrafficLightColumn` hides the card when the order changes), and a scroll
    /// or a click by the dismissal monitor below.
    static func pointerLeft() {
        if let shownAt, panel?.isVisible == true, NSEvent.mouseLocation == shownAt, ownerStillThere {
            Diagnostics.log("tooltip: exit with a still pointer ignored")
            return
        }
        hide()
    }

    // MARK: - Internals

    private static func present(_ content: Content) {
        // Put away meanwhile, with what it was about: a click on the panel under the menu
        // bar's icon opens the Hub, and its card came up over the Hub's column.
        if let window = item?.window, !window.isVisible { return hide() }
        let panel = panel ?? makePanel()
        Self.panel = panel

        let hosting = view(for: content)
        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        panel.setContentSize(size)
        let owner = window(under: NSEvent.mouseLocation)
        // One level above the window it explains, whichever level that is: the
        // panel sits higher in the menu bar than floating, and a card one level
        // short went under it (U1). With nothing to explain, back to floating,
        // below the system menus.
        panel.level = owner.map { NSWindow.Level(rawValue: $0.level.rawValue + 1) } ?? .floating
        panel.setFrameOrigin(origin(for: size, beside: owner))
        shownAt = NSEvent.mouseLocation
        Self.owner = owner
        if watchdog == nil {
            watchdog = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated { if !ownerStillThere { hide() } }
            }
        }
        // `orderFrontRegardless` and never `makeKey`: the point of the panel this
        // belongs to is that nothing here ever takes the focus.
        panel.orderFrontRegardless()

        startWatchingForDismissal()
    }

    /// The hosted view, already carrying a width.
    ///
    /// THE ORDER MATTERS AND IT BIT ONCE
    /// A borderless window has no layout to size it: the size has to be known
    /// before it is shown. The first version asked `NSHostingView.fittingSize`
    /// for a view that had no width to wrap against, so SwiftUI laid the text out
    /// one word per line and answered **358 by 3,332 points** — measured, from the
    /// window list, two thousand points above the top of the screen.
    ///
    /// The fix is not a cleverer measurement, it is deciding the width first. Both
    /// contents below declare their own `.frame(width:)`, so by the time
    /// `fittingSize` is asked there is only one unknown left, and it is the height.
    private static func view(for content: Content) -> NSHostingView<AnyView> {
        switch content {
        case .later(let text):
            return view(for: .text(text()))
        case .cardLater(let card):
            return view(for: .card(card()))
        case .text(let text):
            // A sentence gets only as much width as it needs, up to the cap: a
            // six-word tooltip stretched to the width of a card would read as an
            // empty box with a line in it.
            let font = NSFont.systemFont(ofSize: 11)
            let bounds = (text as NSString).boundingRect(
                with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font]
            )
            return NSHostingView(rootView: AnyView(
                chrome(TooltipText(text: text, width: min(textWidth, ceil(bounds.width) + 1)))
            ))
        case .card(let summary):
            return NSHostingView(rootView: AnyView(
                chrome(TooltipCard(summary: summary, width: cardWidth))
            ))
        case .allowance(let report):
            return NSHostingView(rootView: AnyView(
                chrome(AllowanceCard(report: report, width: cardWidth, now: Date()))
            ))
        }
    }

    /// The surface both contents sit on.
    private static func chrome(_ content: some View) -> some View {
        content
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(TooltipBackground())
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
    }

    /// A sentence wraps at most here; a card is always exactly this wide.
    private static let textWidth: CGFloat = 300
    /// Wide enough for `860,960 of 1,000,000` beside its label without wrapping,
    /// narrow enough that a card never reads as a window.
    private static let cardWidth: CGFloat = 296

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        // The card is the panel's second layer and is drawn in the same light.
        panel.appearance = StatusPalette.appearance
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // Until it is shown beside something: then one level above that.
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        // The lights it explains stay when the app is hidden (D194).
        panel.canHide = false
        panel.animationBehavior = .none
        panel.becomesKeyOnlyIfNeeded = true
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        return panel
    }

    /// Beside the panel, or beside the row in a wider window, never over either:
    /// `TooltipPlacement`.
    private static func origin(for size: NSSize, beside owner: NSWindow?) -> NSPoint {
        let mouse = NSEvent.mouseLocation
        let read = item.flatMap { view -> NSRect? in
            guard let window = view.window, window === owner else { return nil }
            return window.convertToScreen(view.convert(view.bounds, to: nil))
        }
        let anchor = TooltipPlacement.anchor(window: owner?.frame ?? NSRect(origin: mouse, size: .zero),
                                             item: read, besideWindow: owner is FloatingPanel)
        let screen = owner?.screen ?? NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let bounds = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return TooltipPlacement.origin(size: size, anchor: anchor, pointer: mouse, screen: bounds)
    }

    /// This app's frontmost window under the pointer, the card itself aside.
    /// The panel first: an invisible helper window of the app's — a status
    /// item's, an overlay — must never become what the card is anchored to.
    private static func window(under point: NSPoint) -> NSWindow? {
        let candidates = NSApp.windows.filter { $0 !== panel && $0.isVisible && $0.frame.contains(point) }
        return candidates.first { $0 is FloatingPanel }
            ?? candidates.filter { $0.isOpaque || $0.hasShadow }.max { $0.level.rawValue < $1.level.rawValue }
    }

    /// A click or a scroll takes it away.
    ///
    /// Hovering is not the only way a tooltip becomes wrong: a right-click opens
    /// the row's menu over the very row being explained, and `.contextMenu` gives
    /// no notice that it did. A local monitor sees every event this app gets,
    /// which is exactly the set of events that can make the text stale.
    private static func startWatchingForDismissal() {
        guard dismissals == nil else { return }
        dismissals = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        ) { event in
            MainActor.assumeIsolated { hide() }
            return event
        }
    }
}

/// One sentence, wrapped at a width decided before it is drawn.
private struct TooltipText: View {
    let text: String
    let width: CGFloat

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Color.primary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: width, alignment: .leading)
    }
}

private struct TooltipBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .toolTip
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

extension View {
    /// The panel's tooltip. Replaces `.help(…)`, which shows nothing in a window
    /// that is never key — see `Tooltip`.
    func tooltip(_ text: String) -> some View {
        tooltip(.text(text))
    }

    /// The same, its words made when they are shown.
    func tooltip(later text: @escaping () -> String) -> some View {
        tooltip(.later(text))
    }

    /// A row's whole second layer, as a card, made when it is shown.
    func tooltip(_ summary: @autoclosure @escaping () -> RowSummary) -> some View {
        tooltip(.cardLater(summary))
    }

    /// One account's allowance, as a card in the same grammar.
    func tooltip(_ report: AllowanceReport) -> some View {
        tooltip(.allowance(report))
    }

    private func tooltip(_ content: Tooltip.Content) -> some View {
        modifier(TooltipHover(shown: content))
    }
}

/// The hover, and the view it happened on: where the card goes depends on it.
private struct TooltipHover: ViewModifier {
    let shown: Tooltip.Content
    @State private var anchor = TooltipAnchor.Holder()

    func body(content: Content) -> some View {
        content
            .background(TooltipAnchor(holder: anchor, words: Tooltip.isObserved ? shown.words : ""))
            .onHover { inside in
                if inside { Tooltip.show(shown, from: anchor.view) } else { Tooltip.pointerLeft() }
            }
    }
}

/// An empty AppKit view behind the hovered one, so its frame on the screen can be
/// read. It takes no clicks: a hit test never lands on it.
struct TooltipAnchor: NSViewRepresentable {
    final class Holder { weak var view: NSView? }
    let holder: Holder
    let words: String

    final class Passive: NSView {
        var words = ""
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> NSView {
        let view = Passive()
        view.words = words
        holder.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        holder.view = nsView
        (nsView as? Passive)?.words = words
    }
}

extension View {
    /// Says what is drawn, for the tests to read off the views themselves (a fake home only).
    @ViewBuilder func drawn(_ words: @autoclosure () -> String) -> some View {
        if Tooltip.isObserved {
            background(TooltipAnchor(holder: TooltipAnchor.Holder(), words: words()))
        } else {
            self
        }
    }
}
