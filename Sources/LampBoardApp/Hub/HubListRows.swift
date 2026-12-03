import LampBoardCore
import SwiftUI

/// A group's heading: its name, how many, and its fold.
struct HubListHeading: View {
    let section: InboxList.Section
    let toggle: () -> Void

    var body: some View {
        if section.collapses {
            Button(action: toggle) { words.contentShape(Rectangle()) }.buttonStyle(.plain)
                .accessibilityIdentifier("hub.inbox.group.\(section.id)")
                .accessibilityValue(section.open ? "expanded" : "collapsed")
        } else {
            words
        }
    }

    private var words: some View {
        HStack(spacing: 8) {
            if section.collapses {
                InboxIconView(.chevron, size: 10).rotationEffect(.degrees(section.open ? 90 : 0)).foregroundStyle(InboxInk.faint)
            }
            Text(section.title.uppercased()).tracking(0.55).ink(11, .semibold).foregroundStyle(HubInboxList.tone(section.tone)).fixedSize()
            if !section.note.isEmpty { Text(section.note).ink(11, .medium).foregroundStyle(InboxInk.faint).truncationMode(.tail) }
            Spacer(minLength: 0)
        }
        .help(section.hint ?? "")
    }
}

/// The place of a row put away, while it can be undone.
struct HubListTomb: View {
    let text: String
    /// The row it stands in for, as the tests read what is drawn.
    var id = ""
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ListIconView(data: ListIcon.box)
            Text(text).ink(12.5).drawn("tomb:\(id) \(text)")
            Spacer(minLength: 0)
            Button("Undo", action: undo).buttonStyle(InboxLinkStyle(size: 12)).accessibilityIdentifier("hub.inbox.tomb.undo").drawn("tomb.undo:\(id)")
        }
        .foregroundStyle(HubPalette.muted)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(InboxInk.rowHover)
        .accessibilityElement(children: .contain).accessibilityIdentifier("hub.inbox.tomb")
    }
}

/// «Withdraw all of these…»: what leaves and what stays, before anything does.
struct HubListStale: View {
    @ObservedObject var feed: HubInboxFeed

    var body: some View {
        let plan = feed.stalePlan
        if feed.bulkOpen {
            VStack(alignment: .leading, spacing: 0) {
                Text(plan.title).ink(11.5, .semibold).foregroundStyle(HubPalette.muted).padding(EdgeInsets(top: 4, leading: 6, bottom: 6, trailing: 6))
                ForEach(plan.withdraws + plan.stays, id: \.id) { row in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(row.title).words(12.5).foregroundStyle(HubPalette.ink)
                        Text(plan.withdraws.contains { $0.id == row.id } ? InboxClose.Plan.goes : InboxClose.Plan.stay).words(12).foregroundStyle(HubPalette.muted)
                    }
                    .padding(.horizontal, 6).padding(.vertical, 4)
                }
                HStack(spacing: 6) {
                    Button("Withdraw \(plan.withdraws.count)") { feed.withdrawStale() }.buttonStyle(InboxButtonStyle(kind: .warn))
                        .disabled(plan.withdraws.isEmpty).accessibilityIdentifier("hub.inbox.stale.go")
                    Button("Cancel") { feed.bulkOpen = false }.buttonStyle(InboxButtonStyle(kind: .ghost)).accessibilityIdentifier("hub.inbox.stale.cancel")
                }
                .padding(6)
            }
            .padding(7).frame(maxWidth: .infinity, alignment: .leading)
            .inboxBox()
            .padding(.horizontal, 16).padding(.vertical, 6)
        } else if !plan.withdraws.isEmpty {
            Button("Withdraw all of these…") { feed.bulkOpen = true }.buttonStyle(InboxButtonStyle.small())
                .padding(.horizontal, 16).padding(.vertical, 6).accessibilityIdentifier("hub.inbox.stale.all")
        }
    }
}

/// What came of «Withdraw all of these», with its Undo.
struct HubListBulk: View {
    @ObservedObject var feed: HubInboxFeed

    var body: some View {
        if let bulk = feed.bulk {
            HStack(spacing: 8) {
                Text(bulk.text).words(12.5).foregroundStyle(HubPalette.ink)
                Spacer(minLength: 8)
                Button("Undo") { feed.undoStale() }.buttonStyle(InboxLinkStyle(size: 12)).accessibilityIdentifier("hub.inbox.bulk.undo")
                Button { feed.bulk = nil } label: { ListIconView(data: ListIcon.cross).foregroundStyle(HubPalette.accent).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Put away").accessibilityIdentifier("hub.inbox.bulk.away")
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .inboxBox(HubPalette.panel, HubPalette.line)
            .padding(EdgeInsets(top: 10, leading: 16, bottom: 2, trailing: 16))
            .accessibilityElement(children: .contain).accessibilityIdentifier("hub.inbox.bulk")
        }
    }
}

/// A row's title, with the dot of what is new at its end.
struct HubListTitle: View {
    let title: String
    let gone: Bool
    let new: Bool

    var body: some View {
        text.words(13, gone ? .medium : .semibold).foregroundStyle(gone ? HubPalette.muted : HubPalette.ink)
            .accessibilityLabel(new ? title + ", new" : title)
    }

    private var text: Text {
        guard new else { return Text(title) }
        // Seven points, after the last word and on its line.
        return Text(title) + Text("\u{00A0}\u{2009}") + Text(Image(systemName: "circle.fill")).font(.system(size: 6)).foregroundColor(HubPalette.accent).baselineOffset(1.5)
    }
}
