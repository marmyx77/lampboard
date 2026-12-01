import LampBoardCore
import SwiftUI

/// The lights: what waits as the headline, the column in the person's order, and at the
/// thumb the first session that needs you. The root of the iPhone, and the left column
/// of the iPad.
///
/// Direction (16 Oct 2026 design pass): the Mac panel's column held in one hand. Same
/// lamps, same rows, same order; every row is a door, the amber one carries its own
/// Allow and Deny, and the way to it sits under the thumb. Refused: an inbox sorted by
/// urgency, a «Waiting for you» section, status cards.
struct LightsScreen: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1

    var selectedSessionId: String?
    /// A project's page open beside the column (iPad).
    var selectedPocket: PocketPlace?
    /// The scale of the panel's measurements: 1.3 on iPhone, 1.1 in the iPad's column.
    var baseScale: CGFloat
    /// The search field stays in view (the iPad's column).
    var searchAlwaysShown = false
    /// The jump bar at the thumb: the iPhone's. The iPad's detail shows the same
    /// session with its answers, and ⌘J reaches it.
    var showsJump = true
    let open: (Destination) -> Void

    @State private var sheet: Sheet?
    @State private var editMode: EditMode = .inactive
    @State private var query = ""
    /// The column's rows now on screen: a waiting row in view carries its own way in.
    @State private var rowsOnScreen: Set<String> = []
    /// How the pairing sheet starts (W5).
    @State private var pairStart: PairMacView.Start = .scan

    /// One sheet modifier for the screen: two side by side left the Settings
    /// sheet and its keyboard behind after Done on the iPhone (W5 integration).
    enum Sheet: String, Identifiable {
        case legend, settings, newSession, projects, pairMac
        var id: String { rawValue }
    }

    private var editing: Bool { editMode.isEditing }
    private var empty: Bool { store.allSessions.isEmpty && !store.isDemo }

    var body: some View {
        content
            .environment(\.rowMetrics, RowMetrics(scale: baseScale * min(max(textScale, 0.8), 2.2)))
            .background(Theme.soft.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { jump }
            .animation(.easeOut(duration: 0.22), value: jumpTarget?.session.id)
            .navigationTitle("Sessions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.panel, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar(removing: .sidebarToggle)
            .toolbar { toolbar }
            // A sheet that goes leaves nothing holding the keyboard (OrphanKeyboard).
            .sheet(item: $sheet, onDismiss: { OrphanKeyboard.letGo() }) { sheet in
                Group {
                    switch sheet {
                    case .legend: LegendSheet()
                    case .settings: SettingsView()
                    case .newSession: NewSessionView(open: open)
                    case .projects: ProjectsView(open: open)
                    case .pairMac: PairMacView(start: pairStart)
                    }
                }
                .preferredColorScheme(.dark)
            }
    }

    /// The search and the pull to refresh belong to the screen, not to one of its two
    /// scroll views. Attached only to the rows, the search arrived after the bar was built
    /// (a machine shows the empty column while it connects): iOS put the field at the foot
    /// and left the bar's drawer following the pull, so a pull held past the end of the
    /// look left the bar stretched over the top of the column (build 4, 17/10).
    private var content: some View {
        Group {
            if empty {
                ScrollView {
                    // What the machines say comes first: connecting, a key refused, unreachable.
                    VStack(spacing: 8) {
                        ForEach(store.issues) { issue in MachineNotice(issue: issue) }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, store.issues.isEmpty ? 0 : 12)
                    EmptyColumn(paired: !store.machines.isEmpty, pair: { pairStart = $0; sheet = .pairMac }) { store.setDemoEnabled(true) } settings: { sheet = .settings }
                }
            } else {
                LightsColumn(selectedSessionId: selectedSessionId, query: query, editing: editing, open: open,
                             showLegend: { sheet = .legend }, wideColumn: !showsJump, selectedPocket: selectedPocket,
                             onScreen: { id, shown in
                                 // Only real changes: a write per cell would redraw the screen as it scrolls.
                                 if shown, !rowsOnScreen.contains(id) { rowsOnScreen.insert(id) }
                                 if !shown, rowsOnScreen.contains(id) { rowsOnScreen.remove(id) }
                             })
                .environment(\.editMode, $editMode)
            }
        }
        .refreshable { await store.refresh() }
        .searchable(text: $query,
                    placement: .navigationBarDrawer(displayMode: searchAlwaysShown ? .always : .automatic),
                    prompt: "Find a session")
    }

    /// The sessions whose rows are on screen, whatever their state is now.
    private var sessionsOnScreen: Set<String> {
        let rendering = store.rendering
        let rows = rendering.rows + (rendering.resting?.rows ?? [])
        return Set(rows.filter { rowsOnScreen.contains($0.id) }.flatMap { $0.members.map(\.id) })
    }

    private var jumpTarget: JumpTarget? {
        // Until the list has said which rows it shows, nothing is known to be out of sight:
        // the bar does not flash in at launch over a waiting row that is in view.
        guard showsJump, !editing, query.isEmpty, !empty, !rowsOnScreen.isEmpty else { return nil }
        return WaitingQueue.jumpTarget(in: store.needingYou, onScreen: sessionsOnScreen)
    }

    /// Under the thumb: the first session that needs you and is out of sight, in the
    /// column's order. A waiting row in view has its own Allow and Deny; the bar would
    /// only repeat it, so it steps aside until that row scrolls away.
    @ViewBuilder
    private var jump: some View {
        if let target = jumpTarget {
            let first = target.session
            JumpBar(session: first, machine: store.machineName(for: first), more: target.more) {
                open(store.destination(for: first))
            }
            // The rows passing under the bar fade out instead of showing through its margins.
            .background(alignment: .bottom) {
                LinearGradient(stops: [.init(color: Theme.soft.opacity(0), location: 0),
                                       .init(color: Theme.soft, location: 0.45)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false)
            }
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if store.isDemo {
            DemoToolbarItem(placement: .topBarLeading)
        }
        if !empty && !store.prefs.groupByMachine {
            ToolbarItem(placement: .topBarTrailing) {
                Button(editing ? "Done" : "Edit") {
                    withAnimation(.easeInOut(duration: 0.2)) { editMode = editing ? .inactive : .active }
                }
                .fontWeight(editing ? .semibold : .regular)
                .accessibilityIdentifier("bar.edit")
            }
        }
        if store.pocket?.heads.isEmpty == false {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Usage") { open(.pocket(.usage(from: nil))) }.accessibilityIdentifier("bar.usage")
            }
        }
        ToolbarItem(placement: .topBarTrailing) { moreMenu }
    }

    /// ⋯: the legend, the filter, the hidden rows, Settings. No Quit on a phone.
    private var moreMenu: some View {
        Menu {
            // The machines' own actions (W3): a session started there, their projects.
            if !store.actionSources.isEmpty {
                Button { sheet = .newSession } label: { Label(ActionName.newSession.label, systemImage: "plus.circle") }
                    .accessibilityIdentifier("bar.newSession")
                Button { sheet = .projects } label: { Label("Projects", systemImage: "folder") }
                    .accessibilityIdentifier("bar.projects")
                Divider()
            }
            Button { sheet = .legend } label: { Label(ActionName.legend.title, systemImage: "questionmark.circle") }
            Button {
                store.setOnlyWaiting(!store.prefs.onlyWaiting)
            } label: {
                Label(ActionName.onlyWaiting.label, systemImage: store.prefs.onlyWaiting ? "checkmark" : "line.3.horizontal.decrease")
            }
            if !store.prefs.hidden.isEmpty {
                Button { store.showAllHidden() } label: { Label(ActionName.showHidden(store.prefs.hidden.count), systemImage: "eye") }
            }
            Divider()
            Button { sheet = .settings } label: { Label("Settings", systemImage: "gearshape") }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(Theme.ink)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("bar.more")
    }
}

/// A column with nothing in it says what LampBoard is and what to do (L.D9).
struct EmptyColumn: View {
    let paired: Bool
    /// Pair a Mac: found on this network, or from its QR code (W5).
    var pair: (PairMacView.Start) -> Void = { _ in }
    let tryDemo: () -> Void
    let settings: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            HStack(spacing: 10) {
                ForEach(LightStatus.legendOrder, id: \.self) { status in
                    LampView(status: status, size: 16, calm: true, glowScale: 1.3)
                }
            }
            .accessibilityHidden(true)
            .padding(.bottom, 4)

            VStack(spacing: 10) {
                Text(paired ? "No sessions right now" : "No machines yet")
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                    .foregroundStyle(Theme.ink)
                Text(paired
                     ? "No Claude Code session runs on your machines, or they have not answered yet. Each one that starts appears here as a lamp."
                     : "LampBoard shows every Claude Code session on your Mac and your machines as a lamp, and opens its terminal so you can answer it from here.")
                    .font(.system(.body, design: .rounded))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("empty.title")

            if !paired { NearbyMacs(pair: pair) }

            VStack(spacing: 10) {
                if !paired {
                    Button { pair(.scan) } label: {
                        Label("Pair a Mac…", systemImage: "qrcode.viewfinder").frame(maxWidth: 320)
                    }
                    .buttonStyle(AskButtonStyle(prominent: true))
                    .accessibilityIdentifier("empty.pairMac")
                }
                Button(action: tryDemo) {
                    Text("Try the demo").frame(maxWidth: 320)
                }
                .buttonStyle(AskButtonStyle(prominent: paired))
                .accessibilityIdentifier("empty.tryDemo")
                Button(action: settings) {
                    Text(paired ? "Machines…" : "Add a machine…").frame(maxWidth: 320)
                }
                .buttonStyle(AskButtonStyle(prominent: false))
                .accessibilityIdentifier("empty.machines")
            }
            Text("The demo plays invented sessions on this device, with no network.")
                .font(.system(.footnote, design: .rounded))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .padding(.top, 72)
        .padding(.bottom, 40)
    }
}

/// The welcome's Macs on this network (§2.5): each one a button that pairs.
/// Looking says so; a denied Local Network says why, never an empty space.
private struct NearbyMacs: View {
    let pair: (PairMacView.Start) -> Void

    var body: some View {
        let browser = MacBrowser.shared
        VStack(spacing: 8) {
            if browser.permission == .denied {
                LocalNetworkDenied()
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.panel))
            } else if browser.found.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(Theme.muted)
                    Text("Looking for a Mac with LampBoard on this network…")
                        .font(.system(.footnote, design: .rounded)).foregroundStyle(Theme.muted)
                }
                .accessibilityIdentifier("empty.looking")
            } else {
                ForEach(browser.found) { mac in
                    Button { pair(.found(mac)) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "laptopcomputer").foregroundStyle(Theme.accent)
                            Text(mac.name).foregroundStyle(Theme.ink).lineLimit(1)
                            Spacer(minLength: 8)
                            Text("Pair").fontWeight(.semibold).foregroundStyle(Theme.accent)
                        }
                        .font(.system(.body, design: .rounded))
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .frame(maxWidth: 320)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.panel))
                    }
                    .accessibilityIdentifier("empty.found.\(mac.name)")
                }
            }
        }
        .onAppear { browser.watch() }
        .onDisappear { browser.unwatch() }
    }
}
