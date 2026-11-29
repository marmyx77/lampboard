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
        let actions = model.deps.footActions()
        let flags = model.deps.footFlags()
        HStack(spacing: 8) {
            Menu {
                MenuEntriesView(entries: Self.entries(flags), perform: { perform($0, actions) })
            } label: { MockDots() }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .foregroundStyle(HubPalette.muted)
                .help("Options and Settings")
                .accessibilityLabel("Options and Settings")
                .accessibilityIdentifier("hub.column.menu")
            if let quiet = Self.quiet(flags) {
                Text(quiet).css(11).foregroundStyle(HubPalette.muted).truncationMode(.tail)
            }
            Spacer(minLength: 4)
            Button(flags?.isAway == true ? "I'm back" : "I'm away") { actions?.toggleAway(); now = Date() }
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
    static func entries(_ flags: PanelFlags?) -> [MenuEntry] {
        guard let flags else { return [] }
        return Menus.panel(PanelMenuState(onlyWaiting: flags.onlyWaiting, mutedUntil: flags.mutedUntil, isAway: flags.isAway,
                                          hiddenCount: flags.hiddenCount),
                           time: { $0.formatted(date: .omitted, time: .shortened) })
            .filter { if case .item(.openConversations, _, _, _, _) = $0 { return false } else { return true } }
    }

    static func quiet(_ flags: PanelFlags?) -> String? {
        guard let flags else { return nil }
        if flags.isAway { return "Away" }
        return flags.mutedUntil.map { "Muted until \($0.formatted(date: .omitted, time: .shortened))" }
    }

    private func perform(_ command: MenuCommand, _ actions: PanelActions?) {
        // With the Hub's own project in the form, as ⌘N everywhere in it.
        if command == .newSession { AppMenu.shared.perform(.newSession) } else { actions?.perform(command) }
        now = Date()
    }
}
