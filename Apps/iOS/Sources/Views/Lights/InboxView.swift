import LampBoardCore
import SwiftUI

/// The Registro's Inbox on the phone (ADR-69, D191): every machine's, as one —
/// the headline and the beat, Broken, Needs you, FYI, and the History folded.
/// Read only for now: the answer is given in the agent's conversation.
struct InboxView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var inbox: RegistroInboxJSON.Payload?
    @State private var loading = true
    @State private var historyShown = false

    var body: some View {
        NavigationStack {
            List {
                if let inbox {
                    Section {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(inbox.headline).font(.headline).foregroundStyle(Theme.ink)
                            Text(InboxText.beat(inbox)).font(.footnote)
                                .foregroundStyle(inbox.cantCheck ? Color.red : Theme.muted)
                        }
                        .accessibilityIdentifier("inbox.headline")
                    }
                    ForEach(["broken", "needsYou", "fyi"], id: \.self) { section in
                        let rows = inbox.rows.filter { $0.section == section }
                        if !rows.isEmpty {
                            Section(InboxText.sectionTitle(section)) {
                                ForEach(rows, id: \.id) { row in
                                    InboxRowView(row: row)
                                        .contextMenu { actions(row) }
                                        .swipeActions(edge: .trailing) {
                                            if row.section == "needsYou" {
                                                Button("Tomorrow") {
                                                    Task { if await store.act(onItem: row.id, .snooze, until: InboxText.tomorrowMorning()) { await load() } }
                                                }
                                                .tint(Theme.accent)
                                            }
                                        }
                                }
                            }
                        }
                    }
                    let history = inbox.rows.filter { $0.section == "history" }
                    if !history.isEmpty {
                        Section {
                            Button(historyShown ? "Hide History" : "History (\(history.count))") { historyShown.toggle() }
                            if historyShown { ForEach(history, id: \.id) { row in InboxRowView(row: row) } }
                        }
                    }
                } else if loading {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Text("No machine sends an Inbox yet. It comes from lampd, the service on a Linux machine.")
                        .foregroundStyle(Theme.muted)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.window)
            .navigationTitle("Inbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .refreshable { await load() }
            .task { await load() }
        }
        .accessibilityIdentifier("inbox.screen")
    }

    /// The options, the true default first and an only-you option never first (I1);
    /// tomorrow, done, clear. Each goes to the item's machine with the action key.
    @ViewBuilder private func actions(_ row: RegistroInboxJSON.RowPayload) -> some View {
        if store.itemActions(row.id) != nil {
            let options = (row.options ?? []).filter { !$0.onlyYou } + (row.options ?? []).filter { $0.onlyYou }
            ForEach(options, id: \.id) { option in
                Button(option.label + (option.onlyYou ? " · only you" : "") + (option.recommended ? " (default)" : "")) {
                    Task { if await store.act(onItem: row.id, .answer, option: option.id) { await load() } }
                }
            }
            if row.section == "needsYou" || row.section == "broken" {
                Button("Tomorrow 9:00") {
                    Task { if await store.act(onItem: row.id, .snooze, until: InboxText.tomorrowMorning()) { await load() } }
                }
            }
            if row.section == "needsYou", options.isEmpty {
                Button("Done") { Task { if await store.act(onItem: row.id, .done) { await load() } } }
            }
            if row.section == "fyi" {
                let unverified = row.kind == "delivered" && row.verified != true
                Button(unverified ? "Accept unverified" : "Clear") {
                    Task { if await store.act(onItem: row.id, unverified ? .acceptUnverified : .clear) { await load() } }
                }
            }
        } else {
            Text("This machine takes answers only with its action key paired.")
        }
    }

    private func load() async {
        loading = true
        inbox = await store.inbox()
        loading = false
    }
}

private struct InboxRowView: View {
    let row: RegistroInboxJSON.RowPayload

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(InboxText.color(row.mark)).frame(width: 9, height: 9).padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.body).foregroundStyle(Theme.ink)
                Text(row.project + (row.count > 1 ? " · ×\(row.count)" : "") + (row.maybeAnswered ? " · maybe answered" : ""))
                    .font(.footnote).foregroundStyle(Theme.muted)
                if let note = row.directorNote {
                    Text("The director: \(note)").font(.footnote).foregroundStyle(Theme.muted)
                }
                if row.directorUnseen {
                    Text("The director has not seen this").font(.footnote).foregroundStyle(Theme.warning)
                }
            }
            Spacer(minLength: 6)
            Text(InboxText.time(row)).font(.footnote).monospacedDigit().foregroundStyle(Theme.muted)
        }
        .listRowBackground(Theme.panel)
        .accessibilityIdentifier("inbox.row.\(row.id)")
    }
}

/// What the Inbox says, worked out without SwiftUI.
enum InboxText {
    static func sectionTitle(_ section: String) -> String {
        switch section {
        case "broken": return "Broken"
        case "needsYou": return "Needs you"
        case "fyi": return "FYI"
        default: return "History"
        }
    }

    static func beat(_ inbox: RegistroInboxJSON.Payload) -> String {
        guard let beat = inbox.heartbeat else { return "Can't check: no machine has looked yet" }
        let clock = beat.formatted(date: .omitted, time: .shortened)
        return inbox.cantCheck ? "Can't check since \(clock)" : "Checked \(clock)"
    }

    static func time(_ row: RegistroInboxJSON.RowPayload) -> String {
        let clock = row.time.formatted(date: .omitted, time: .shortened)
        switch (row.section, row.phase) {
        case ("broken", "back"?): return "back \(clock)"
        case ("broken", "cant_tell"?): return "no check"
        case ("needsYou", _) where row.deadline != nil: return "by \(clock)"
        default: return row.time.formatted(.relative(presentation: .named))
        }
    }

    static func tomorrowMorning(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    static func color(_ mark: String) -> Color {
        switch mark {
        case "red": return .red
        case "amber": return Theme.warning
        case "green": return .green
        case "hollow": return Color.red.opacity(0.45)
        default: return Theme.muted
        }
    }
}
