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
            // Only where a machine says which of its runs went wrong.
            if feed.machines.values.contains(where: { ($0.can ?? []).contains(RunLines.word) }) {
                filter("Runs", "runs", place == .runs) { feed.show(InboxList.Place.runs) }
            }
        }
        .padding(EdgeInsets(top: 6, leading: 16, bottom: 4, trailing: 16))
        if let line = line { Text(line).words(12.5).foregroundStyle(HubPalette.muted).padding(EdgeInsets(top: 10, leading: 16, bottom: 2, trailing: 16)) }
        // Whether agents may put things away is said where what they put away is (D420).
        if feed.looking.place == .archived { HubTidyPolicy(feed: feed) }
    }

    private var line: String? {
        switch feed.looking.place {
        case .archived: return "Put away, not decided. Each comes back by itself when it changes."
        case .expired: return "Ended before you answered. What happened then is on each."
        case .runs: return "The runs that went wrong: why each stopped, and what came of it."
        case .kept: return nil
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
            HubTidyWho(facts: item.row.facts)
            MockFlow(spacing: 6) {
                Button("Bring it back") { feed.press(ItemButton(.restore, "Bring it back")) }.buttonStyle(InboxButtonStyle.acts(.primary))
                    .accessibilityIdentifier("hub.inbox.action.restore")
                if item.takes(.keep) {
                    Button("Keep it, never by itself") { feed.press(ItemButton(.keep, "")) }.buttonStyle(InboxButtonStyle.acts())
                        .accessibilityIdentifier("hub.inbox.action.keep")
                }
            }
            .padding(.top, 14)
        } else if [.done, .expired].contains(item.row.view) {
            MockFlow(spacing: 6) {
                if item.row.view == .expired, item.takes(.reopen) {
                    Button("Ask it again") { feed.press(ItemButton(.reopen, "Ask it again")) }.buttonStyle(InboxButtonStyle.acts())
                        .accessibilityIdentifier("hub.inbox.action.reopen")
                }
                // The words it asked with, as they were filed: its Details, opened.
                Button("What it was about then") { feed.detailsOpen = true }.buttonStyle(InboxButtonStyle.acts(.ghost))
                    .accessibilityIdentifier("hub.inbox.action.then")
            }
            .padding(.top, 14)
        }
    }
}
