import LampBoardCore
import SwiftUI

/// The mock's `.box2.ev`: what an item holds up, counted once (A-A17).
struct HubListBoxes: View {
    @ObservedObject var feed: HubInboxFeed
    let item: InboxItem

    var body: some View {
        if item.isOpen, let holding = feed.list.holding(item.row) {
            box("Holds \(holding.count) task\(holding.count == 1 ? "" : "s")", holding.waits.map { ($0, "Waits") }, id: "holds")
        }
        // «Comes with it» is the item page's (ui-cards' HubCardComes): drawn once, there.
    }

    private func box(_ title: String, _ lines: [(String, String)], id: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(title).ink(12.5, .semibold).foregroundStyle(HubPalette.ink)
                Text("counted once").ink(12).foregroundStyle(HubPalette.muted)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Rectangle().fill(HubPalette.line).frame(height: 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.0).words(13).foregroundStyle(HubPalette.ink)
                    if !line.1.isEmpty { Text(line.1).words(12).foregroundStyle(HubPalette.muted) }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .inboxBox(HubPalette.panel, HubPalette.line, radius: 10)
        .padding(.top, 14)
        .accessibilityElement(children: .combine).accessibilityIdentifier("hub.inbox.box.\(id)")
    }
}
