import LampBoardCore
import SwiftUI

/// Under what an item asks: why nothing was put away, what is about to be, by when, the
/// menu to close, and why it is here.
struct HubListClose: View {
    @ObservedObject var feed: HubInboxFeed
    let item: InboxItem

    private var id: String { item.row.id }

    var body: some View {
        HubListBoxes(feed: feed, item: item)
        HubArchiveActs(feed: feed, item: item)
        if let refused = feed.hides.refused[id] {
            ListNote(tone: .plain, icon: InboxIcon.know.rawValue, title: "Not put away", text: refused).padding(.top, 12)
                .accessibilityElement(children: .combine).accessibilityIdentifier("hub.inbox.refused")
        }
        if let days = aging {
            ListNote(tone: .plain, icon: ListIcon.box, title: "Goes to Archived in \(days) day\(days == 1 ? "" : "s")",
                     text: "Nothing has happened on it for \(idle). Putting away is not an answer: it comes back if it changes.") {
                Button("Keep it here") { feed.press(ItemButton(.keep, "")) }.buttonStyle(InboxButtonStyle()).accessibilityIdentifier("hub.inbox.action.keep")
            }
            .padding(.top, 12)
        }
        let menu = InboxClose(item)
        if !menu.entries.isEmpty {
            if item.takes(.decideBy) { HubListWhen(feed: feed, item: item) }
            MockFlow(spacing: 6) {
                Button("Close… ") { feed.closing.toggle() }
                    .buttonStyle(InboxButtonStyle.acts(feed.closing ? .pressed : .plain)).accessibilityIdentifier("hub.inbox.close")
                    .accessibilityValue(feed.closing ? "expanded" : "collapsed")
                if item.takes(.unread) {
                    Button("Mark unread") { feed.markUnread(id) }.buttonStyle(InboxButtonStyle.acts(.ghost)).accessibilityIdentifier("hub.inbox.unread")
                }
                if let why = InboxClose.why(item.row) {
                    Text(why).words(12).foregroundStyle(HubPalette.muted).accessibilityIdentifier("hub.inbox.why")
                }
            }
            .padding(.top, 14)
            // Who may answer it, as lampd says (A-U05).
            if let may = InboxClose.mayAnswer(item.row) {
                Text(may).words(12).foregroundStyle(HubPalette.muted).padding(.top, 6).accessibilityIdentifier("hub.inbox.mayAnswer")
            }
            if feed.closing { HubListCloseMenu(feed: feed, item: item, menu: menu).padding(.top, 4) }
            if feed.withdrawing { withdraw }
        }
        if let said = InboxList.machineSaid(item.row) { HubListSaid(said: said).id(id) }
    }

    /// Days until it is put away by itself, once nothing has happened for a month.
    private var aging: Int? {
        guard item.view == .todo, item.takes(.keep), let at = item.row.facts?.archivesAt,
              Date().timeIntervalSince(item.row.changed) >= ItemArchive.agingAfter else { return nil }
        return max(0, Int((at.timeIntervalSince(Date()) / 86400).rounded(.up)))
    }

    private var idle: String { ItemWords(now: Date()).span(Date().timeIntervalSince(item.row.changed)) }

    private var withdraw: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(InboxClose.withdrawTitle(item)).ink(11.5, .semibold).foregroundStyle(HubPalette.muted).padding(EdgeInsets(top: 4, leading: 6, bottom: 6, trailing: 6))
            HStack(spacing: 6) {
                TextField("", text: $feed.withdrawWords)
                    .textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(HubPalette.ink)
                    .overlay(alignment: .leading) {
                        if feed.withdrawWords.isEmpty {
                            Text("Why (optional)").font(.system(size: 12.5)).foregroundStyle(HubInboxEditor.placeholder).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, 8).frame(height: 29.5)
                    .inboxBox(HubPalette.window, HubPalette.line2, radius: 6)
                    .accessibilityLabel("Why").accessibilityIdentifier("hub.inbox.withdraw.why")
                Button("Withdraw") { feed.hide(id, .withdraw, text: feed.withdrawWords.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    .buttonStyle(InboxButtonStyle(kind: .warn)).accessibilityIdentifier("hub.inbox.withdraw.go")
            }
            .padding(6)
        }
        .padding(7).frame(maxWidth: .infinity, alignment: .leading)
        .inboxBox()
        .padding(.top, 8)
    }
}

/// The mock's `.cm`: each thing that can be done with it, and what cannot, with why.
struct HubListCloseMenu: View {
    @ObservedObject var feed: HubInboxFeed
    let item: InboxItem
    let menu: InboxClose

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(menu.entries.enumerated()), id: \.offset) { _, entry in line(entry) }
        }
        .padding(5)
        // The kit's `.cm`: as wide as its words, 250 to 320.
        .frame(minWidth: 250, maxWidth: 320, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
        .inboxBox()
        .shadow(color: .black.opacity(0.45), radius: 16, y: 12)
        .accessibilityElement(children: .contain).accessibilityIdentifier("hub.inbox.close.menu")
    }

    @ViewBuilder private func line(_ entry: InboxClose.Entry) -> some View {
        switch entry {
        case .line: Rectangle().fill(HubPalette.line2).frame(height: 1).padding(.horizontal, 6).padding(.vertical, 4)
        case .archive: ListMenuLine(title: entry.title, small: "a") { feed.hide(item.row.id, .archive) }.accessibilityIdentifier("hub.inbox.close.archive")
        case .snooze: ListMenuLine(title: entry.title) { open(.snooze) }.accessibilityIdentifier("hub.inbox.close.snooze")
        case .give: ListMenuLine(title: entry.title) { open(.give) }.accessibilityIdentifier("hub.inbox.close.give")
        case .withdraw:
            ListMenuLine(title: entry.title) {
                feed.closing = false
                feed.opened = nil
                feed.withdrawing = true
            }
            .accessibilityIdentifier("hub.inbox.close.withdraw")
        case .noWithdraw(let why):
            ListMenuLine(title: entry.title, enabled: false) {}.accessibilityIdentifier("hub.inbox.close.withdraw")
            Text(why).words(12).foregroundStyle(HubPalette.muted).padding(EdgeInsets(top: 2, leading: 9, bottom: 6, trailing: 9))
        case .more(let button):
            // What it does is said on the page; in the menu, its name.
            ListMenuLine(title: button.title) {
                feed.closing = false
                feed.press(button)
            }
            .accessibilityIdentifier("hub.inbox.close.\(button.id)")
        }
    }

    private func open(_ opened: HubInboxFeed.Opened) {
        feed.closing = false
        feed.withdrawing = false
        feed.opened = opened
    }
}

/// The mock's `.dby`: by when.
struct HubListWhen: View {
    @ObservedObject var feed: HubInboxFeed
    let item: InboxItem

    var body: some View {
        let when = InboxWhen(item.row)
        MockFlow(spacing: 5) {
            Text("Decide by").ink(12).foregroundStyle(HubPalette.muted)
            ForEach(InboxWhen.choices, id: \.self) { choice in
                Button(ItemTriage.label(choice)) { feed.decide(by: choice, item.row.id) }
                    .buttonStyle(InboxButtonStyle.small(on: when.chosen == choice)).accessibilityIdentifier("hub.inbox.when.\(choice)")
                    .accessibilityAddTraits(when.chosen == choice ? .isSelected : [])
            }
            HubListDay(day: when.day(calendar: .current)) { feed.decide(by: InboxWhen.text($0, calendar: .current), item.row.id) }
            if let said = when.said { Text(said).ink(12).foregroundStyle(HubPalette.muted) }
        }
        .padding(.top, 12)
        .accessibilityElement(children: .contain).accessibilityIdentifier("hub.inbox.when")
    }
}

/// The mock's date field: empty until a day is chosen, so that no day looks chosen.
struct HubListDay: View {
    let day: Date?
    let pick: (Date) -> Void
    /// Closed until pressed: the page opens on its pictures, not on a calendar (A-A26).
    @State private var open = false
    @State private var shown = Date()

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 18) {
                Text(day.map(Self.text) ?? Self.hint).ink(12).foregroundStyle(day == nil ? HubPalette.muted : HubPalette.ink)
                ListIconView(data: ListIcon.calendar, size: 13).foregroundStyle(HubPalette.ink)
            }
            .padding(.horizontal, 8).padding(.vertical, 3.5)
            .inboxBox(HubPalette.window, HubPalette.line2, radius: 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("On a date").accessibilityValue(day.map(Self.text) ?? "none").accessibilityIdentifier("hub.inbox.when.day")
        .popover(isPresented: $open) {
            DatePicker("", selection: $shown, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden().padding(10)
                .onChange(of: shown) { _, day in
                    open = false
                    pick(day)
                }
        }
    }

    private static let format: DateFormatter = {
        let format = DateFormatter()
        format.dateStyle = .short
        format.setLocalizedDateFormatFromTemplate("ddMMyyyy")
        return format
    }()
    private static func text(_ day: Date) -> String { format.string(from: day) }
    /// The order of the person's own dates.
    private static var hint: String {
        (DateFormatter.dateFormat(fromTemplate: "ddMMyyyy", options: 0, locale: .current) ?? "dd/MM/yyyy").lowercased()
    }
}

/// The mock's `details.det`: what the machine said, open as the mock draws it and folded on a click, secrets hidden (A-A35).
struct HubListSaid: View {
    let said: String
    @State private var open = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open.toggle() } label: {
                HStack(spacing: 3.6) {
                    InboxDisclosure(open: open)
                    Text("What the machine said").ink(12.5)
                }
                .foregroundStyle(HubPalette.muted).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier("hub.inbox.said").accessibilityValue(open ? "expanded" : "collapsed")
            if open {
                Text(said).font(.system(size: 12, design: .monospaced)).foregroundStyle(HubPalette.inkSoft).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    .inboxBox(HubPalette.window, HubPalette.line, radius: 6)
                    .accessibilityIdentifier("hub.inbox.said.text")
            }
        }
        .padding(.top, 14)
    }
}
