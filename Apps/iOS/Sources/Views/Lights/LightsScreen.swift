import SwiftUI

/// The lights: the column with its bar above and its strips below. The root of the
/// iPhone, and the left column of the iPad.
struct LightsScreen: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1

    var selectedSessionId: String?
    /// The scale of the panel's measurements: 1.25 on iPhone, 1.0 in the iPad's column.
    var baseScale: CGFloat
    let open: (Destination) -> Void

    @State private var sheet: Sheet?

    enum Sheet: String, Identifiable {
        case legend, settings, reorder
        var id: String { rawValue }
    }

    var body: some View {
        ScrollView {
            if store.allSessions.isEmpty && !store.isDemo {
                EmptyColumn(paired: !store.machines.isEmpty) { store.setDemoEnabled(true) } settings: { sheet = .settings }
            } else {
                LightsColumn(selectedSessionId: selectedSessionId, open: open)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            }
        }
        .environment(\.rowMetrics, RowMetrics(scale: baseScale * min(max(textScale, 0.8), 2.2)))
        .refreshable { await store.refresh() }
        .background(Theme.soft.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                IssueStrip()
                UsageStrip()
            }
            .background(Theme.panel.ignoresSafeArea(edges: .bottom))
        }
        .navigationTitle("LampBoard")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.panel, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if store.isDemo { DemoBadge() }
            }
            ToolbarItem(placement: .principal) {
                CountButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                moreMenu
            }
        }
        .sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .legend: LegendSheet()
                case .settings: SettingsView()
                case .reorder: ReorderSheet()
                }
            }
            .preferredColorScheme(.dark)
        }
    }

    /// ⋯: the legend, the filter, the hidden rows, the order, Settings. No Quit on a phone.
    private var moreMenu: some View {
        Menu {
            Button { sheet = .legend } label: { Label("Legend", systemImage: "circle.grid.2x2") }
            Button {
                store.setOnlyWaiting(!store.prefs.onlyWaiting)
            } label: {
                Label("Only what's waiting", systemImage: store.prefs.onlyWaiting ? "checkmark" : "line.3.horizontal.decrease")
            }
            if !store.prefs.hidden.isEmpty {
                Button { store.showAllHidden() } label: { Label("Show hidden", systemImage: "eye") }
            }
            Button { sheet = .reorder } label: { Label("Reorder…", systemImage: "arrow.up.arrow.down") }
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

/// A column with nothing in it says what to do (L.D9).
struct EmptyColumn: View {
    let paired: Bool
    let tryDemo: () -> Void
    let settings: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text(paired ? "Nothing to show yet." : "No machines paired yet.")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(Theme.ink)
            Text(paired
                 ? "This version saves your machines but does not connect to them yet. The demo shows how the lamps behave."
                 : "Pair a Mac or a node to see its sessions here. Until then, the demo shows how the lamps behave.")
                .font(.system(size: 13, design: .rounded))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
            Button("Try the demo", action: tryDemo)
                .buttonStyle(.borderedProminent)
                .tint(Theme.accentSoft)
                .accessibilityIdentifier("empty.tryDemo")
            Button("Machines…", action: settings)
                .font(.system(size: 13, design: .rounded))
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
    }
}
