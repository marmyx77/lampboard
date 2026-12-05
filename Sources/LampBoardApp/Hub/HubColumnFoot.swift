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
            // Decided 5/12/2026: three icons named on hover, the same size and spacing.
            HStack(spacing: 2) {
                if model.deps.recurring != nil { HubFootIcon(link: ColumnFootWords.routines) { model.openRecurring() } }
                if model.deps.inbox != nil { HubFootIcon(link: ColumnFootWords.made) { model.openMade() } }
                // Choice 2: red only when a cap has stopped something.
                if let spend = model.deps.teams?.spend { HubUsageLink(spend: spend) { model.openUsage() } }
            }
            HubAwayPill(away: ColumnFootWords.away(state?.isAway == true), help: SettingsCatalog.item(.away).help) { perform(.away) }
                .padding(.leading, 6)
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
        // Away is said by the pill on the right.
        if state.isAway { return nil }
        return state.mutedUntil.map { "Muted until \($0.formatted(date: .omitted, time: .shortened))" }
    }

    private func perform(_ command: MenuCommand) {
        // With the Hub's own project in the form, as ⌘N everywhere in it.
        if command == .newSession { AppMenu.shared.perform(.newSession) } else { model.deps.footActions()?.perform(command) }
        now = Date()
    }
}

/// «Usage», and how many a cap has stopped: read as the machines say their teams, never at a tick.
/// An icon like its neighbours, red when a cap stopped something; the count is in its name on hover.
struct HubUsageLink: View {
    @ObservedObject var spend: HubSpend
    let open: () -> Void

    var body: some View {
        let link = SpendPage.link(spend.cards.map(\.card))
        HubFootIcon(link: ColumnFootWords.usage, name: link.text, ink: link.red ? CrewInk.redInk : nil, action: open)
    }
}

/// One of the foot's icons, as a Mac toolbar's: muted, the accent on a soft
/// rounded ground under the pointer, its name in the tooltip and to VoiceOver.
struct HubFootIcon: View {
    let link: ColumnFootWords.Link
    /// Said instead of the link's own name (Usage with what it stopped).
    var name: String?
    /// Kept whatever the pointer does (Usage's red).
    var ink: Color?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let said = name ?? link.name
        Button(action: action) {
            Image(systemName: link.symbol).font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(ink ?? (hovering ? HubPalette.accent : HubPalette.muted))
                .frame(width: 26, height: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? HubPalette.soft : .clear))
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain).fixedSize()
        .onHover { hovering = $0 }
        .help(said)
        .accessibilityLabel(said)
        .accessibilityIdentifier(link.id)
    }
}

/// «I'm away», apart on the right: a small pill with a moon, filled with the
/// accent while away, when it reads «Away · I'm back».
struct HubAwayPill: View {
    let away: ColumnFootWords.Away
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: away.symbol).font(.system(size: 10, weight: .semibold))
                Text(away.text).css(11, .medium)
            }
            .foregroundStyle(away.filled ? Color(hub: 0xCFE2F4) : (hovering ? HubPalette.ink : HubPalette.muted))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Capsule().fill(away.filled ? HubPalette.accentSoft : (hovering ? HubPalette.soft : .clear)))
            .overlay(Capsule().strokeBorder(away.filled ? Color(hub: 0x33526F) : HubPalette.line2, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).fixedSize()
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(away.text)
        .accessibilityAddTraits(away.filled ? .isSelected : [])
        .accessibilityIdentifier(ColumnFootWords.awayID)
    }
}
