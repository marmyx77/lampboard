import LampBoardCore
import SwiftUI

/// The mock's `.vpan`: how the list is grouped and ordered, what is looked for.
struct HubListLook: View {
    @ObservedObject var feed: HubInboxFeed

    private var desk: InboxView { feed.looking.desk }
    private var done: Bool { feed.looking.view == .done }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HubListSearch(feed: feed)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8, alignment: .top), GridItem(.flexible(), alignment: .top)], alignment: .leading, spacing: 8) {
                if !done {
                    ListSelect(label: "Group by", id: "group", choices: InboxView.Grouping.allCases.map { ($0.rawValue, $0.label) }, chosen: desk.grouping.rawValue) { value in
                        feed.look { $0.grouping = InboxView.Grouping(rawValue: value) ?? .kind }
                    }
                    ListSelect(label: "Order", id: "order", choices: InboxView.Order.allCases.map { ($0.rawValue, $0.label) }, chosen: desk.order.rawValue) { value in
                        feed.look { $0.order = InboxView.Order(rawValue: value) ?? .due }
                    }
                }
                ListSelect(label: "Project", id: "project", choices: [("", "All")] + feed.list.projects.map { ($0, $0) }, chosen: desk.project ?? "") { value in
                    feed.look { $0.project = value.isEmpty ? nil : value }
                }
                ListSelect(label: "Where it comes from", id: "source", choices: [("", "Anywhere")] + AttentionSource.allCases.map { ($0.rawValue, $0.label) },
                           chosen: desk.source?.rawValue ?? "") { value in feed.look { $0.source = AttentionSource(rawValue: value) } }
                if done {
                    ListSelect(label: "Outcome", id: "outcome", choices: [("", "Any")] + DoneOutcome.allCases.map { ($0.rawValue, $0.label) },
                               chosen: desk.outcome?.rawValue ?? "") { value in feed.look { $0.outcome = DoneOutcome(rawValue: value) } }
                    ListSelect(label: "Since", id: "since", choices: [("", "Always"), ("today", "Today")], chosen: desk.today ? "today" : "") { value in
                        feed.look { $0.today = value == "today" }
                    }
                } else {
                    ListSelect(label: "How urgent", id: "urgent", choices: [("", "Any"), ("urgent", "Urgent only")], chosen: desk.urgent ? "urgent" : "") { value in
                        feed.look { $0.urgent = value == "urgent" }
                    }
                }
                ListSelect(label: "Agent", id: "agent", choices: [("", "Any")] + feed.list.agents.map { ($0, $0) }, chosen: desk.agent ?? "") { value in
                    feed.look { $0.agent = value.isEmpty ? nil : value }
                }
            }
            if feed.looking.view == .todo {
                MockFlow(spacing: 6) {
                    ForEach(InboxView.Queue.allCases, id: \.self) { queue in
                        Button("\(queue.label) \(feed.list.count(of: queue))") { feed.look { $0.queue = $0.queue == queue ? nil : queue } }
                            .buttonStyle(InboxButtonStyle.small(on: desk.queue == queue)).accessibilityIdentifier("hub.inbox.look.queue.\(queue.rawValue)")
                            .accessibilityAddTraits(desk.queue == queue ? .isSelected : [])
                    }
                }
            }
            Text("Remembered on this Mac.").ink(12).foregroundStyle(HubPalette.muted)
        }
        .padding(11)
        .inboxBox()
        .padding(EdgeInsets(top: 6, leading: 16, bottom: 4, trailing: 16))
        .accessibilityElement(children: .contain).accessibilityIdentifier("hub.inbox.look")
    }
}

/// The panel's search: every word, in any order.
struct HubListSearch: View {
    @ObservedObject var feed: HubInboxFeed
    var body: some View {
        TextField("", text: Binding(get: { feed.looking.query }, set: { feed.search($0) }))
            .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(HubPalette.ink)
            .overlay(alignment: .leading) {
                if feed.looking.query.isEmpty {
                    Text("Search").font(.system(size: 13)).foregroundStyle(HubInboxEditor.placeholder).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10).frame(height: 32.2)
            .inboxBox(HubPalette.window, HubPalette.line2, radius: 7)
            .accessibilityLabel("Search").accessibilityIdentifier("hub.inbox.search")
    }
}

/// The filters on, each with the one press that takes it away.
struct HubListChips: View {
    @ObservedObject var feed: HubInboxFeed

    var body: some View {
        let chips = feed.looking.desk.chips(feed.looking.view)
        if !chips.isEmpty {
            MockFlow(spacing: 5) {
                ForEach(chips) { chip in
                    Button { feed.look { $0 = $0.without(chip.id) } } label: {
                        HStack(spacing: 5) {
                            Text(chip.title).ink(11.5)
                            ListIconView(data: ListIcon.cross, size: 9)
                        }
                        .foregroundStyle(InboxInk.accentInk)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .inboxBox(HubPalette.accentSoft, InboxInk.accentLine, radius: 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Remove \(chip.title)").accessibilityIdentifier("hub.inbox.chip.\(chip.id)")
                }
                Button("Show everything") { feed.clearFilters() }.buttonStyle(InboxLinkStyle(size: 12)).accessibilityIdentifier("hub.inbox.everything")
            }
            .padding(EdgeInsets(top: 4, leading: 16, bottom: 0, trailing: 16))
        }
    }
}

/// What was settled without the person: told once, over the list, and put away.
struct HubListReceipts: View {
    @ObservedObject var feed: HubInboxFeed

    var body: some View {
        let receipts = feed.list.receipts
        if !receipts.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(receipts.enumerated()), id: \.element.id) { index, receipt in
                    if index > 0 { Rectangle().fill(HubPalette.line).frame(height: 1) }
                    HStack(spacing: 10) {
                        Button { feed.open(receipt.id) } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(receipt.text).words(12.5).foregroundStyle(HubPalette.ink)
                                Text(receipt.small).words(12).foregroundStyle(HubPalette.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("hub.inbox.receipt.\(receipt.id)")
                        Button { feed.putReceipt(receipt.id) } label: { ListIconView(data: ListIcon.cross).foregroundStyle(HubPalette.accent).contentShape(Rectangle()) }
                            .buttonStyle(.plain).accessibilityLabel("Put away").accessibilityIdentifier("hub.inbox.receipt.away.\(receipt.id)")
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    // A day old: faint, still there (A-U11).
                    .opacity(receipt.faded ? 0.55 : 1)
                }
            }
            .inboxBox(HubPalette.panel, HubPalette.line)
            .padding(EdgeInsets(top: 10, leading: 16, bottom: 2, trailing: 16))
        }
    }
}

/// What is true of the whole list: nothing arrives, or no machine answers.
struct HubListState: View {
    @ObservedObject var feed: HubInboxFeed
    let inbox: RegistroInboxJSON.Payload

    var body: some View {
        let silent = feed.silent
        if !silent.isEmpty {
            note(icon: ListIcon.off, title: "\(silent.joined(separator: " and ")) \(silent.count == 1 ? "does" : "do") not answer",
                 text: "Its items are from \(since). What you answer is kept here and sent when it is back.", id: "offline")
        } else if inbox.cantCheck {
            note(icon: InboxIcon.wait.rawValue, title: "As of \(since)", text: "lampd has sent nothing for \(quiet). You can answer: it goes out when it is back.", id: "stale")
        }
    }

    private var words: ItemWords { ItemWords(now: Date()) }
    private var since: String { inbox.heartbeat.map(words.when) ?? "before" }
    private var quiet: String { inbox.heartbeat.map { words.span(Date().timeIntervalSince($0)) } ?? "a while" }

    private func note(icon: String, title: String, text: String, id: String) -> some View {
        ListNote(tone: .warn, icon: icon, title: title, text: text)
            .padding(EdgeInsets(top: 10, leading: 14, bottom: 2, trailing: 14))
            .accessibilityElement(children: .combine).accessibilityIdentifier("hub.inbox.state.\(id)")
    }
}

extension HubInboxFeed {
    /// The machines of these items that do not answer now: one still connecting is not said silent (item 45).
    var silent: [String] {
        let connecting = link.connecting()
        return machines.keys.sorted().filter { !link.isConnected($0) && !connecting.contains($0) }
    }
}

/// The mock's `.skel`: the first Inbox has not come yet.
struct HubListSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(0..<8, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 5).fill(HubPalette.soft).frame(height: 10)
                    GeometryReader { space in RoundedRectangle(cornerRadius: 5).fill(HubPalette.soft).frame(width: space.size.width * 0.62) }.frame(height: 8)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .accessibilityElement(children: .ignore).accessibilityLabel("Reading the Inbox").accessibilityIdentifier("hub.inbox.reading")
    }
}
