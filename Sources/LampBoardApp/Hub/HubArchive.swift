import LampBoardCore
import SwiftUI

/// The four places of Done and who closed what: no fourth view (c1).
struct HubArchivePlaces: View {
    @ObservedObject var feed: HubInboxFeed

    var body: some View {
        let place = feed.looking.place, by = feed.looking.by
        MockFlow(spacing: 5) {
            filter("All", "all", place == .kept && by == "all") { feed.searchBy("all") }
            filter("You answered", "you", place == .kept && by == "you") { feed.searchBy("you") }
            filter("Without you", "others", place == .kept && by == "others") { feed.searchBy("others") }
            filter("Expired", "expired", place == .expired) { feed.show(InboxList.Place.expired) }
            filter("Archived", "archived", place == .archived) { feed.show(InboxList.Place.archived) }
        }
        .padding(EdgeInsets(top: 6, leading: 16, bottom: 4, trailing: 16))
        if let line = line { Text(line).words(12.5).foregroundStyle(HubPalette.muted).padding(EdgeInsets(top: 10, leading: 16, bottom: 2, trailing: 16)) }
    }

    private var line: String? {
        switch feed.looking.place {
        case .archived: return "Put away, not decided. Each comes back by itself when it changes."
        case .expired: return "Ended before you answered. What happened then is on each."
        case .kept, .runs: return nil
        }
    }

    private func filter(_ title: String, _ id: String, _ on: Bool, _ press: @escaping () -> Void) -> some View {
        Button(title, action: press).buttonStyle(InboxButtonStyle.filter(on: on)).accessibilityIdentifier("hub.inbox.by.\(id)")
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Under an item put away, or that expired: what brings it back.
struct HubArchiveActs: View {
    @ObservedObject var feed: HubInboxFeed
    let item: InboxItem

    var body: some View {
        if item.row.view == .archived {
            MockFlow(spacing: 6) {
                Button("Bring it back") { feed.press(ItemButton(.restore, "Bring it back")) }.buttonStyle(InboxButtonStyle.acts(.primary))
                    .accessibilityIdentifier("hub.inbox.action.restore")
                if item.takes(.keep) {
                    Button("Keep it, never by itself") { feed.press(ItemButton(.keep, "")) }.buttonStyle(InboxButtonStyle.acts())
                        .accessibilityIdentifier("hub.inbox.action.keep")
                }
            }
            .padding(.top, 14)
        } else if item.row.view == .expired, item.takes(.reopen) {
            MockFlow(spacing: 6) {
                Button("Ask it again") { feed.press(ItemButton(.reopen, "Ask it again")) }.buttonStyle(InboxButtonStyle.acts())
                    .accessibilityIdentifier("hub.inbox.action.reopen")
            }
            .padding(.top, 14)
        }
    }
}
