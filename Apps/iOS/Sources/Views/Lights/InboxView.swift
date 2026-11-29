import LampBoardCore
import SwiftUI

/// The Registro's Inbox on the phone (ADR-69, D191), a tab of its own: every
/// machine's, as one — the headline and the beat, Broken, Needs you, FYI, and
/// the History folded. Each open row carries its answers under its text (the
/// default in amber, an only-you option never first); a long press and a swipe
/// reach the same ones.
struct InboxView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @State private var historyShown = false
    /// The item whose page is open.
    @State private var path: [String] = []
    /// A conversation of an item, opened on the Sessions tab.
    var open: (Destination) -> Void = { _ in }

    var body: some View {
        let board = store.inboxBoard
        NavigationStack(path: $path) {
            List {
                if let inbox = board.payload {
                    Section {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(InboxText.headline(inbox, now: store.clock())).font(.headline).foregroundStyle(Theme.ink)
                            Text(ItemWords(now: store.clock()).beat(inbox, sessions: store.allSessions.count)).font(.footnote)
                                .foregroundStyle(inbox.cantCheck ? Color.red : Theme.muted)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("inbox.headline")
                        .listRowBackground(Theme.window)
                    }
                    ForEach(["broken", "needsYou", "fyi"], id: \.self) { section in
                        let rows = inbox.rows.filter { $0.section == section }
                        if !rows.isEmpty {
                            Section {
                                ForEach(rows, id: \.id) { row in openRow(row, state: board.state(row.id)) }
                            } header: {
                                // The mock's `.section`: small capitals in the section's colour.
                                Text(InboxText.sectionTitle(section).uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.66)
                                    .foregroundStyle(section == "broken" ? InboxInk.red : section == "needsYou" ? InboxInk.amber : Theme.muted)
                            }
                        }
                    }
                    let history = inbox.rows.filter { $0.section == "history" }
                    if !history.isEmpty {
                        Section {
                            Button(historyShown ? "Hide History" : "History (\(history.count))") { historyShown.toggle() }
                                .listRowBackground(Theme.window)
                                .accessibilityIdentifier("inbox.history")
                            if historyShown {
                                ForEach(history, id: \.id) { row in
                                    InboxRowView(row: row, state: nil, buttons: [], press: { _ in }, show: { path.append(row.id) })
                                }
                            }
                        }
                    }
                } else if !board.loadedOnce {
                    ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                } else {
                    Text("No machine sends an Inbox yet. It comes from lampd, the service on a Linux machine.")
                        .foregroundStyle(Theme.muted)
                        .listRowBackground(Theme.window)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: board)
            // Flat rows on the window, as the mock's phone draws them (`.pitem`).
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.window)
            .navigationTitle("Inbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.panel, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .refreshable { await store.loadInbox(fresh: true) }
            // Each time the tab is shown: what waits now.
            .task { await store.loadInbox(fresh: true) }
            .navigationDestination(for: String.self) { InboxItemView(rowId: $0, open: open) }
        }
        .accessibilityIdentifier("inbox.screen")
    }

    /// An open row: its answers under it, and the same ones on a long press;
    /// a swipe puts a question off until tomorrow.
    private func openRow(_ row: RegistroInboxJSON.RowPayload, state: InboxBoard.RowState?) -> some View {
        let takes = store.takesActions(onItem: row.id)
        let buttons = takes ? InboxButton.buttons(for: row) : []
        let idle = state != .sending && !isTaken(state)
        return InboxRowView(row: row, state: state, buttons: buttons, unpaired: !takes,
                            press: { press($0, row) }, show: { path.append(row.id) })
            .contextMenu {
                if idle {
                    ForEach(buttons) { button in
                        Button(button.title) { press(button, row) }
                    }
                }
            }
            .swipeActions(edge: .trailing) {
                // Every open question and problem can be put off, whatever its buttons.
                if idle, takes, row.section != "fyi" {
                    let snooze = InboxButton(kind: .snooze, label: "Tomorrow 9:00", prominent: false, onlyYou: false)
                    Button(snooze.label) { Task { await store.press(snooze, on: row) } }
                        .tint(Theme.accent)
                }
            }
    }

    /// A button: sent to the machine, or opened here.
    private func press(_ button: InboxButton, _ row: RegistroInboxJSON.RowPayload) {
        switch button.kind {
        case .link(let url): openURL(url)
        case .open(let id):
            if let session = store.session(id) { open(store.destination(for: session)) } else { path.append(row.id) }
        default: Task { await store.press(button, on: row) }
        }
    }

    private func isTaken(_ state: InboxBoard.RowState?) -> Bool {
        if case .taken? = state { return true }
        return false
    }
}

/// One row: the mark, the words, then what is happening to it or its buttons.
private struct InboxRowView: View {
    @Environment(LightsStore.self) private var store
    let row: RegistroInboxJSON.RowPayload
    let state: InboxBoard.RowState?
    let buttons: [InboxButton]
    var unpaired = false
    let press: (InboxButton) -> Void
    /// The item's page.
    var show: () -> Void = {}

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            mark.frame(width: 9, height: 9).padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                // A tap on the words opens the item's page, as in the mock.
                Button(action: show) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        // The project and the one time, on one line as the mock has them (`.t2`).
                        Text(InboxText.meta(row, now: store.clock())).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("inbox.show.\(row.id)")
                if let note = row.directorNote {
                    Text("The manager: \(note)").font(.footnote).foregroundStyle(Theme.muted)
                }
                if row.directorUnseen {
                    Text("The manager has not seen this").font(.footnote).foregroundStyle(Theme.warning)
                }
                below
            }
        }
        .padding(.vertical, 6)
        .listRowBackground(Theme.window)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inbox.row.\(row.id)")
    }

    /// The mock's `.mk`: a disc, a diamond, a dashed ring, a dot.
    @ViewBuilder private var mark: some View {
        switch (row.section, row.phase) {
        case ("needsYou", _): RoundedRectangle(cornerRadius: 1).fill(InboxInk.amberDot).frame(width: 8, height: 8).rotationEffect(.degrees(45))
        case ("broken", "back"?): Circle().fill(InboxInk.greenDot)
        case ("broken", "cant_tell"?): Circle().strokeBorder(InboxInk.redDot, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
        case ("broken", _): Circle().fill(InboxInk.redDot)
        default: Circle().fill(InboxInk.faint).frame(width: 5, height: 5)
        }
    }

    @ViewBuilder private var below: some View {
        switch state {
        case .sending?:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small).tint(Theme.muted)
                Text("Sending…").font(.footnote).foregroundStyle(Theme.muted)
            }
            .padding(.top, 6)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("inbox.sending")
            answers(disabled: true)
        case .taken(let text)?:
            Label(text, systemImage: "checkmark.circle.fill")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.lamp(.ready))
                .padding(.top, 6)
                .accessibilityIdentifier("inbox.taken")
        case .failed(let why)?:
            answers(disabled: false)
            Text(why).font(.footnote).foregroundStyle(Color.red).lineLimit(3)
                .padding(.top, 2)
                .accessibilityIdentifier("inbox.failed")
        case nil:
            answers(disabled: false)
        }
    }

    @ViewBuilder private func answers(disabled: Bool) -> some View {
        if !buttons.isEmpty {
            InboxFlow(spacing: 6, lineSpacing: 0) {
                ForEach(buttons) { button in
                    Button(button.title) { press(button) }
                        .buttonStyle(InboxAnswerStyle(prominent: button.prominent))
                        .accessibilityIdentifier("inbox.answer.\(button.id)")
                }
            }
            .disabled(disabled)
            .opacity(disabled ? 0.5 : 1)
            .padding(.top, 4)
        } else if unpaired, row.section != "history" {
            Text("This machine takes answers only with its action key paired.")
                .font(.footnote).foregroundStyle(Theme.muted).padding(.top, 4)
        }
    }
}

/// An answer under a row, as the mock draws it (`.pacts`): a quiet chip, the
/// default one in amber. Tall enough for a thumb.
struct InboxAnswerStyle: ButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.weight(prominent ? .semibold : .regular))
            .foregroundStyle(prominent ? Theme.answerDefaultInk : Theme.ink)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 11)
            .frame(minHeight: 34)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(prominent ? Theme.answerDefault : Theme.soft))
            .opacity(configuration.isPressed ? 0.7 : 1)
            // The chip is drawn small, as the mock's; the finger gets a taller target.
            .padding(.vertical, 3)
            .contentShape(Rectangle())
    }
}

/// Buttons side by side, wrapping onto the next line when they do not fit.
struct InboxFlow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = lines.map { $0.width }.max() ?? 0
        let height = lines.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(lines.count - 1, 0))
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in line.indices {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height))
                x += min(size.width, bounds.width) + spacing
            }
            y += line.height + lineSpacing
        }
    }

    private struct Line { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Line] {
        var lines: [Line] = []
        var line = Line()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let itemWidth = min(size.width, width)
            if !line.indices.isEmpty, line.width + spacing + itemWidth > width {
                lines.append(line)
                line = Line()
            }
            line.width += (line.indices.isEmpty ? 0 : spacing) + itemWidth
            line.height = max(line.height, size.height)
            line.indices.append(index)
        }
        if !line.indices.isEmpty { lines.append(line) }
        return lines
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

    /// The headline, or that the checks stopped, before it.
    static func headline(_ inbox: RegistroInboxJSON.Payload, now: Date) -> String {
        guard inbox.cantCheck, let beat = inbox.heartbeat else { return inbox.headline }
        return "Can't check since \(ItemWords(now: now).when(beat)) · \(inbox.headline)"
    }

    /// «search · by 11:41», «infra · ×2 · 5 hours ago»: the row's second line.
    static func meta(_ row: RegistroInboxJSON.RowPayload, now: Date = Date()) -> String {
        var parts = [row.project]
        if row.count > 1 { parts.append("×\(row.count)") }
        if let given = row.facts?.givenTo { parts.append("given to \(given)") }
        if row.maybeAnswered { parts.append("maybe answered") }
        parts.append(time(row, now: now))
        return parts.joined(separator: " · ")
    }

    /// As the Hub says it (`ItemWords`); closed, how it left.
    static func time(_ row: RegistroInboxJSON.RowPayload, now: Date = Date()) -> String {
        let words = ItemWords(now: now)
        // «maybe answered» is said beside it: the deadline still holds.
        var row = row
        row.maybeAnswered = false
        return row.section == "history" ? words.closed(row) : words.right(row).text
    }

    static func tomorrowMorning(now: Date = Date(), calendar: Calendar = .current) -> Date {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }
}
