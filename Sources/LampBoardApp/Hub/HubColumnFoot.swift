import Combine
import LampBoardCore
import SwiftUI

/// The Hub's column ends as the mock's does (`.colfoot`): «⋯», the panel's own
/// menu, and what keeps LampBoard quiet now, with the way back. Before it, the
/// only way from the Hub to Settings, the legend or Mute was a right click on a
/// margin a few points wide.
struct HubColumnFoot: View {
    @ObservedObject var model: HubModel
    /// Read again as the menu bar and the panel change them.
    @State private var now = Date()
    private let tick = Timer.publish(every: 5, on: .main, in: .common).autoconnect()

    var body: some View {
        let state = model.deps.footState()
        HStack(spacing: 8) {
            Menu {
                MenuEntriesView(entries: Self.entries(state), perform: { perform($0) })
            } label: { MockDots() }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .foregroundStyle(HubPalette.muted)
                .help("Options and Settings")
                .accessibilityLabel("Options and Settings")
                .accessibilityIdentifier("hub.column.menu")
            if let quiet = Self.quiet(state) {
                Text(quiet).css(11).foregroundStyle(HubPalette.muted).truncationMode(.tail)
            }
            Spacer(minLength: 4)
            if model.deps.recurring != nil {
                Button("Recurring") { model.openRecurring() }.buttonStyle(MockLinkStyle(size: 12, weight: .regular))
                    .accessibilityIdentifier("hub.column.recurring")
                Spacer(minLength: 4)
            }
            if model.deps.inbox != nil {
                Button("Made") { model.openMade() }.buttonStyle(MockLinkStyle(size: 12, weight: .regular))
                    .accessibilityIdentifier("hub.column.made")
                Spacer(minLength: 4)
            }
            // Choice 2: a small link, red only when a cap has stopped something.
            if let spend = model.deps.teams?.spend { HubUsageLink(spend: spend) { model.openUsage() } }
            Button(state?.isAway == true ? "I'm back" : "I'm away") { perform(.away) }
                .buttonStyle(MockLinkStyle(size: 11.5))
                .help(SettingsCatalog.item(.away).help)
                .accessibilityIdentifier("hub.column.away")
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .overlay(alignment: .top) { Rectangle().fill(HubPalette.line).frame(height: 1) }
        // Read so that the foot draws again; not its identity, which would close an open menu.
        .onReceive(tick) { now = $0 }
        .accessibilityValue(now.formatted(date: .omitted, time: .standard))
    }

    /// The panel's ⋯, without the way to where the person is.
    static func entries(_ state: PanelMenuState?) -> [MenuEntry] {
        guard var state else { return [] }
        state.inHub = true
        state.reachesProjects = true
        return Menus.panel(state, time: { $0.formatted(date: .omitted, time: .shortened) })
    }

    static func quiet(_ state: PanelMenuState?) -> String? {
        guard let state else { return nil }
        if state.isAway { return "Away" }
        return state.mutedUntil.map { "Muted until \($0.formatted(date: .omitted, time: .shortened))" }
    }

    private func perform(_ command: MenuCommand) {
        // With the Hub's own project in the form, as ⌘N everywhere in it.
        if command == .newSession { AppMenu.shared.perform(.newSession) } else { model.deps.footActions()?.perform(command) }
        now = Date()
    }
}

/// «Usage», and how many a cap has stopped: read as the machines say their teams, never at a tick.
struct HubUsageLink: View {
    @ObservedObject var spend: HubSpend
    let open: () -> Void

    var body: some View {
        let link = SpendPage.link(spend.cards.map(\.card))
        Button(action: open) { Text(link.text).css(11.5, .medium).foregroundStyle(link.red ? CrewInk.redInk : HubPalette.accent) }
            .buttonStyle(.plain).fixedSize()
            .accessibilityIdentifier("hub.column.usage")
    }
}
