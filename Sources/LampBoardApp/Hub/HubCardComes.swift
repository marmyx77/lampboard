import LampBoardCore
import SwiftUI

/// The mock's `.box2.ev`: on the lead of one obligation, what comes with it, each counted once (A-A22).
struct HubCardComes: View {
    let comes: InboxItem.Comes

    var body: some View {
        CardBox(head: {
            Text(comes.title).ink(12.5, .bold).foregroundStyle(HubPalette.ink)
            Text(comes.hint).ink(12).foregroundStyle(HubPalette.muted)
        }, content: {
            ForEach(Array(comes.rows.enumerated()), id: \.element.id) { at, row in
                // `.li2+.li2`: a line between rows, none over the first (the head has its own).
                if at > 0 { CardLine() }
                VStack(alignment: .leading, spacing: 0) {
                    Text(row.text).words(13).foregroundStyle(HubPalette.ink)
                    if !row.small.isEmpty { Text(row.small).words(12).foregroundStyle(HubPalette.muted) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("hub.card.comes.\(row.id)")
            }
        }, foot: { EmptyView() })
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.card.comes")
    }
}
