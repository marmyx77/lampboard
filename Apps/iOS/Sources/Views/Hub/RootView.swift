import LampBoardCore
import SwiftUI
import UIKit

/// One window's navigation: on iPhone a stack, on iPad the selection beside the column.
/// Each scene has its own, so two iPad windows can show two sessions.
@MainActor
@Observable
final class SceneRouter {
    /// The tab at the foot of the window (AppTab).
    var tab: AppTab = .sessions {
        // The way back to an item ends when the window goes on to something else.
        didSet { if tab != .sessions { from = nil } }
    }
    /// What this window looks at in the Inbox, and the item open in it.
    var inbox: InboxList.Looking = {
        var looking = InboxList.Looking()
        // The phone has no «Show 50 more» yet: all of it is drawn.
        looking.limit = .max
        return looking
    }()
    /// The item the conversation on screen was opened from.
    var from: InboxFrom?

    /// Once it is not on screen any more, it is not that item's conversation.
    private func leftConversation() {
        guard let from, !path.contains(where: { $0.sessionId == from.session }), selection?.sessionId != from.session else { return }
        self.from = nil
    }
    var path: [Destination] = [] { didSet { leftConversation() } }
    var selection: Destination? { didSet { leftConversation() } }
    /// What the screen hidden by a switch of tab would have given back: run when
    /// the window goes on to something else, dropped when the screen returns.
    @ObservationIgnored private var onLeaving: (() -> Void)?

    /// An iPad's terminal, off screen because another tab is in front, keeps its
    /// tmux client: nobody left it (P2). True when it is kept; `giveBack` runs
    /// if the window then leaves it for another destination.
    func keepsAttached(compact: Bool, giveBack: @escaping () -> Void) -> Bool {
        guard !compact, tab != .sessions else { return false }
        onLeaving = giveBack
        return true
    }

    /// The screen is back: nothing to give back.
    func returned() { onLeaving = nil }

    /// The window goes to another destination, or changes width.
    func left() {
        onLeaving?()
        onLeaving = nil
    }

    /// What needs you, worked from an iPad's keyboard (J K O A D, D74).
    var keys = KeyQueue()

    /// Whether the window's bare keys go to the queue: an iPad's two columns with
    /// no terminal on the right (a terminal takes every key it is given).
    func queueKeysApply(compact: Bool) -> Bool {
        guard !compact, tab == .sessions else { return false }
        switch selection {
        case .terminal?, .live?: return false
        default: return true
        }
    }

    /// A key of the queue. `J` and `K` show the queue's card with the next or the
    /// previous session; `O`, `A` and `D` act on that session once it is armed.
    func press(_ key: KeyQueue.Key, store: LightsStore, now: Date = Date()) {
        switch key {
        case .next, .previous:
            keys.update(store.needingYou.map(\.id), now: now)
            keys.move(key == .next ? 1 : -1)
            selection = nil
            return
        case .open, .allow, .deny:
            break
        }
        guard keys.armed(now: now), let id = keys.cursor, let session = store.session(id) else { return }
        switch key {
        case .open:
            open(store.destination(for: session), compact: false)
        case .allow, .deny:
            if store.canAnswer(session) {
                store.answer(id, key == .allow ? .yes : .no)
            } else {
                open(.terminal(id), compact: false)
            }
        case .next, .previous:
            break
        }
    }

    /// On iPhone a screen already in the stack is gone back to, not pushed again:
    /// the terminal's «Read», then the reading's «Terminal», is the same terminal.
    func open(_ destination: Destination, compact: Bool) {
        tab = .sessions
        if compact {
            if let index = path.lastIndex(of: destination) {
                path = Array(path.prefix(through: index))
            } else {
                path.append(destination)
            }
        } else {
            selection = destination
        }
    }

    /// The window changed width (iPad split view, Slide Over, a rotation): what was open
    /// stays open, moved between the iPhone's stack and the iPad's selection.
    func carry(compact: Bool) {
        left()
        if compact {
            if let selection, path.last != selection { path = [selection] }
        } else if let last = path.last {
            selection = last
            path = []
        }
    }

    /// From a reading to its terminal: on iPhone the terminal goes on top, on iPad it replaces the reading.
    func showTerminal(of sessionId: String, compact: Bool) {
        open(.terminal(sessionId), compact: compact)
    }

    /// A link (notification, widget, screenshot): the session, in the view it asks for or by the tap's rule.
    func handle(_ url: URL, store: LightsStore, compact: Bool) {
        if url.scheme == DeepLink.scheme, url.host == "pair" {
            // A Mac's QR code, read by the Camera app or pasted: the pairing sheet.
            if case .success(let invitation) = MacPairingPlan.invitation(from: url.absoluteString) {
                store.pendingPairing = invitation
            }
            return
        }
        // `lampboard://inbox/<source>/<item>`: an item (its push names it).
        if let item = DeepLink.item(of: url) {
            show(item: item, in: store.inboxDesk)
            return
        }
        // `lampboard://inbox`, `lampboard://today`: a tab (an Inbox push opens the Inbox).
        if let tab = DeepLink.tab(of: url) {
            self.tab = tab
            return
        }
        // `lampboard://project/<name>`: a project's page, where one is served.
        if let place = DeepLink.place(of: url) {
            guard store.pocket != nil else { return }
            tab = .sessions
            if compact {
                var up: [Destination] = [.pocket(place)]
                if case .role(_, let project) = place { up.insert(.pocket(.project(project)), at: 0) }
                path = up
            } else { selection = .pocket(place) }
            return
        }
        guard let link = DeepLink.destination(of: url) else { return }
        let destination: Destination
        switch link.view {
        case "reading": destination = .reading(link.sessionId)
        case "terminal": destination = .terminal(link.sessionId)
        default:
            guard let session = store.session(link.sessionId) else { return }
            destination = store.destination(for: session)
        }
        tab = .sessions
        if compact { path = [destination] } else { selection = destination }
    }
}

/// The root: the tabs at the foot (AppTab), the first of them the lights — an
/// iPhone stack, or the iPad's two columns (the Hub's layout).
struct RootView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Bindable var router: SceneRouter
    /// A link the scene was opened with, handled once the rows are in.
    var pendingURL: URL?

    @State private var handledPending = false
    /// Both columns, in portrait too: the column is the way in (the Hub's layout).
    @State private var columns: NavigationSplitViewVisibility = .all

    private var compact: Bool { sizeClass != .regular }

    var body: some View {
        TabView(selection: $router.tab) {
            ForEach(AppTab.allCases) { tab in
                page(tab)
                    .tabItem { Label(tab.title, systemImage: tab.systemImage).accessibilityIdentifier(tab.accessibilityIdentifier) }
                    .tag(tab)
                    .badge(tab == .inbox ? (store.inboxDesk.badge?.count ?? 0) : 0)
                    .background(badgeTint)
            }
        }
        .modifier(RootChrome(router: router, compact: compact, handlePending: { handlePending(empty: $0) }, shortcuts: shortcuts))
        .overlay(alignment: .topLeading) { if LaunchOptions.current.uiTesting { ResponderProbe() } }
        // The badge counts what waits, before the tab is ever opened: read when a machine comes up.
        .task(id: liveSources) { await store.loadInbox() }
    }

    /// The machines that answer now: each one that comes up may bring its Inbox.
    private var liveSources: [String] {
        store.states.filter { $0.value.condition == .live }.keys.sorted() + (store.isDemo ? ["demo"] : [])
    }

    /// The Inbox badge's colour, red only for what is broken or did not arrive.
    private var badgeTint: some View {
        let badge = store.inboxDesk.badge
        let red = badge?.red == true
        return TabBadgeTint(index: AppTab.allCases.firstIndex(of: .inbox) ?? 0,
                            color: red ? .systemRed : UIColor(LightPalette.inboxBadge),
                            textColor: red ? .white : UIColor(LightPalette.window),
                            count: badge?.count ?? 0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func page(_ tab: AppTab) -> some View {
        switch tab {
        case .sessions: sessions
        case .inbox: InboxView(router: router) { router.open($0, compact: compact) }
        case .today: TodayView()
        }
    }

    private var sessions: some View {
        Group {
            if compact {
                NavigationStack(path: $router.path) {
                    LightsScreen(baseScale: RowMetrics.phone) { router.open($0, compact: true) }
                        .navigationDestination(for: Destination.self) { destination in
                            if case .pocket = destination {
                                // The tabs stay under a project's pages, as in the mock.
                                screen(destination)
                            } else {
                                // A session takes the whole screen: its terminal keeps the foot for its keys.
                                detail(destination).toolbar(.hidden, for: .tabBar)
                            }
                        }
                }
            } else {
                NavigationSplitView(columnVisibility: $columns) {
                    LightsScreen(selectedSessionId: router.selection?.sessionId, selectedPocket: router.selection?.pocket, baseScale: RowMetrics.pad,
                                 searchAlwaysShown: true, showsJump: false) {
                        router.open($0, compact: false)
                    }
                    .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 440)
                } detail: {
                    NavigationStack {
                        if let selection = router.selection {
                            detail(selection).id(selection)
                                .toolbar {
                                    if UIApplication.shared.supportsMultipleScenes, selection.sessionId != nil {
                                        ToolbarItem(placement: .topBarTrailing) {
                                            Button {
                                                NewWindow.open(selection)
                                                // One window holds a terminal: its view and its tmux
                                                // client go with it to the new one (H1.1-7).
                                                if case .terminal = selection { router.selection = nil }
                                            } label: {
                                                Label(NewWindow.title, systemImage: "macwindow.badge.plus")
                                            }
                                            .accessibilityIdentifier("detail.newWindow")
                                        }
                                    }
                                }
                        } else {
                            NextUp(keys: router.keys) { router.open($0, compact: false) }
                        }
                    }
                }
                .navigationSplitViewStyle(.balanced)
                .onChange(of: router.selection) { _, _ in router.left() }
            }
        }
    }
}

/// What the whole window carries, whichever tab is in front: the keys, the
/// pending link, the pairing sheet, the actions' notes and the second yes.
private struct RootChrome<Shortcuts: View>: ViewModifier {
    @Environment(LightsStore.self) private var store
    let router: SceneRouter
    let compact: Bool
    let handlePending: (Bool) -> Void
    let shortcuts: Shortcuts

    func body(content: Content) -> some View {
        content
        .background(shortcuts)
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .environment(\.uiTesting, store.launch.uiTesting)
        .onChange(of: store.allSessions.isEmpty) { _, empty in handlePending(empty) }
        .onAppear { handlePending(store.allSessions.isEmpty) }
        .onChange(of: compact) { _, compact in router.carry(compact: compact) }
        .onChange(of: store.needingYou.map(\.id), initial: true) { _, ids in router.keys.update(ids, now: Date()) }
        // A Mac's QR code opened as a link: pair with it (W5).
        .sheet(isPresented: Binding(get: { store.pendingPairing != nil }, set: { if !$0 { store.pendingPairing = nil } })) {
            PairMacView(start: store.pendingPairing.map { .invitation($0) } ?? .scan)
                .preferredColorScheme(.dark)
        }
        // What an action on a machine said (W3), and the one under way.
        .actionNoteAlert()
        .overlay(alignment: .bottom) { BusyNote().padding(.bottom, 90) }
        .confirmationDialog(store.pendingAllow.map { "This command \($0.impact)" } ?? "",
                            isPresented: Binding(get: { store.pendingAllow != nil },
                                                 set: { if !$0 { store.pendingAllow = nil } }),
                            titleVisibility: .visible, presenting: store.pendingAllow) { pending in
            Button("Allow", role: .destructive) {
                store.pendingAllow = nil
                store.answer(pending.sessionId, .yes, confirmed: true)
            }
            .accessibilityIdentifier("confirm.allow")
            Button("Cancel", role: .cancel) { store.pendingAllow = nil }
        } message: { pending in
            Text(pending.ask)
        }
    }
}

extension RootView {
    /// A session's screen, with the item it was opened from over it.
    fileprivate func detail(_ destination: Destination) -> some View {
        screen(destination)
            .safeAreaInset(edge: .top, spacing: 0) {
                if let from = router.strip(over: destination) { InboxStrip(from: from, wide: !compact) { router.backToInbox() } }
            }
    }

    /// The person wrote in the conversation opened from an item, and still on it.
    private func spoke(_ destination: Destination) {
        guard router.tab == .sessions, let from = router.strip(over: destination) else { return }
        store.inboxDesk.spoke(from.id)
    }

    @ViewBuilder
    private func screen(_ destination: Destination) -> some View {
        switch destination {
        case .reading(let id):
            ReadingView(sessionId: id) { router.showTerminal(of: id, compact: compact) }
        case .terminal(let id):
            TerminalScreen(sessionId: id, onSlot: openSlot, onNext: openNextWaiting, openReading: {
                router.open(.reading(id), compact: compact)
            }, openElsewhere: { router.open($0, compact: compact) },
                           hidden: { router.keepsAttached(compact: compact, giveBack: $0) }, shown: { router.returned() },
                           spoke: { spoke(destination) })
        case .live(let terminal):
            LiveTerminalScreen(terminal: terminal, onSlot: openSlot, onNext: openNextWaiting,
                               hidden: { router.keepsAttached(compact: compact, giveBack: $0) }, shown: { router.returned() },
                               spoke: { spoke(destination) })
        case .project(let place):
            ProjectScreen(place: place) { router.open($0, compact: compact) }
        case .pocket(let place):
            if let desk = store.pocket {
                PocketScreen(place: place, desk: desk, wide: !compact, go: { router.open(.pocket($0), compact: compact) }) { id in
                    if let session = store.session(id) { router.open(store.destination(for: session), compact: compact) }
                }
            }
        }
    }

    /// ⌘1–9: the row in that place of the person's order, opened by the tap's rule.
    /// ⌘J: the next session that needs you, in the column's order.
    private var shortcuts: some View {
        ZStack {
            ForEach(1...9, id: \.self) { number in
                Button("Open row \(number)") { openSlot(number) }
                    .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
            Button("Next session that needs you", action: openNextWaiting)
                .keyboardShortcut("j", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .frame(width: 0, height: 0)
    }

    private func openNextWaiting() {
        let current = compact ? router.path.last?.sessionId : router.selection?.sessionId
        guard let next = WaitingQueue.next(after: current, in: store.needingYou) else { return }
        router.open(store.destination(for: next), compact: compact)
    }

    private func openSlot(_ number: Int) {
        guard let row = store.rendering.row(inSlot: number) else { return }
        router.open(store.destination(for: row.primary), compact: compact)
    }

    private func handlePending(empty: Bool) {
        // A pairing or a tab needs no rows; a session's link waits for them.
        guard !handledPending, let pendingURL,
              !empty || pendingURL.host == "pair" || DeepLink.tab(of: pendingURL) != nil || DeepLink.item(of: pendingURL) != nil else { return }
        handledPending = true
        router.handle(pendingURL, store: store, compact: compact)
    }
}

/// The iPad's right side before anything is chosen: what needs you, ready to open
/// or answer, and the keys that get there.
private struct NextUp: View {
    @Environment(LightsStore.self) private var store
    /// The session J and K are on, and its place in the queue.
    let keys: KeyQueue
    let open: (Destination) -> Void

    var body: some View {
        let queue = store.needingYou
        VStack(spacing: 26) {
            if let first = queue.first {
                let shown = keys.cursor.flatMap { id in queue.first { $0.id == id } } ?? first
                waiting(shown, more: queue.count - 1)
            } else {
                VStack(spacing: 10) {
                    LampView(status: .idle, size: 22)
                    Text(store.summary.headline)
                        .font(.system(.title2, design: .rounded).weight(.semibold))
                        .foregroundStyle(Theme.ink)
                    Text("Choose a row: green opens the last answer to read, amber and red open the terminal.")
                        .font(.system(.body, design: .rounded))
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                }
            }
            shortcuts
        }
        .padding(40)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.window.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("detail.placeholder")
    }

    private func waiting(_ session: LightSession, more: Int) -> some View {
        let machine = store.machineName(for: session)
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                LampView(status: .awaiting, size: 16, glowScale: 1.3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.displayName)
                        .font(.system(.title2, design: .rounded).weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .accessibilityIdentifier("nextUp.session")
                    Text(SessionMeta.line(for: session, machine: machine)
                         + (more > 0 ? (keys.place.map { " · \($0.index) of \($0.of)" } ?? " · \(more) more waiting") : ""))
                        .font(.system(.subheadline, design: .rounded))
                        .foregroundStyle(Theme.muted)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "hand.raised.fill").foregroundStyle(Theme.lamp(.awaiting))
                Text(RowText.ask(for: session))
                    .font(.system(.body, design: .monospaced).weight(.medium))
                    .foregroundStyle(Theme.ink)
            }
            .accessibilityElement(children: .combine)
            // The same answer looks the same everywhere: Allow filled, as under the amber
            // row and as Yes above the keyboard; Open is the way in when no answer is possible here.
            let answerable = store.canAnswer(session)
            HStack(spacing: 10) {
                if answerable {
                    Button { store.answer(session.id, .no) } label: { Text("Deny").padding(.horizontal, 18) }
                        .buttonStyle(AskButtonStyle(prominent: false))
                        .accessibilityIdentifier("nextUp.deny")
                    Button { store.answer(session.id, .yes) } label: { Text("Allow").padding(.horizontal, 18) }
                        .buttonStyle(AskButtonStyle(prominent: true))
                        .accessibilityIdentifier("nextUp.allow")
                }
                Spacer(minLength: 0)
                Button { open(store.destination(for: session)) } label: {
                    Label("Open", systemImage: "terminal").padding(.horizontal, 18)
                }
                .buttonStyle(AskButtonStyle(prominent: !answerable))
                .accessibilityIdentifier("nextUp.open")
            }
        }
        .padding(22)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.panel)
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.askEdge, lineWidth: 1))
        )
    }

    private var shortcuts: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
            row("J K", "along what needs you")
            row("O", "open it; A or D: Allow or Deny, or its terminal")
            row("⌘J", "next session that needs you")
            row("⌘1–9", "open the row in that place")
            row("⌘.", "Esc in a terminal")
            row("⌘T", "from an answer to its terminal")
        }
        .font(.system(.subheadline, design: .rounded))
        .accessibilityElement(children: .combine)
    }

    private func row(_ keys: String, _ what: String) -> some View {
        GridRow {
            Text(keys).font(.system(.subheadline, design: .monospaced).weight(.semibold)).foregroundStyle(Theme.ink)
            Text(what).foregroundStyle(Theme.muted)
        }
    }
}
