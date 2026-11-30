import LampBoardCore
import SwiftUI

// The goal's two sheets (mock 8): where it stands now, and what it is.

struct PocketNumberSheet: View {
    let goal: Pocket.Goal
    let project: String
    let desk: PocketDesk
    let close: () -> Void
    @State private var text = ""

    var body: some View {
        let entry = Pocket.reading(text, goal)
        PocketField(name: goal.measure ?? "Where it stands") {
            TextField(goal.current.map(Pocket.number) ?? "", text: $text).keyboardType(.decimalPad).pocketInput().accessibilityIdentifier("pocket.number.field")
                .submitLabel(.done).onSubmit { save(entry) }
                .onAppear { if text.isEmpty { text = goal.current.map(Pocket.number) ?? "" } }
        }
        if case .refused(let why) = entry { Text(why).pocketError().accessibilityIdentifier("pocket.number.error") }
        Button("Save") { save(entry) }
        .buttonStyle(PocketButtonStyle(look: .primary))
        .disabled({ if case .refused = entry { return true }; return false }())
        .accessibilityIdentifier("pocket.number.save")
        if !goal.readings.isEmpty {
            readings
        }
    }

    private func save(_ entry: Pocket.Entry) {
        guard case .ok(let value) = entry else { return }
        close()
        desk.press(.reading(value), in: project)
    }

    private var readings: some View {
        Group {
            PocketList {
                ForEach(Array(goal.readings.enumerated()), id: \.offset) { place, reading in
                    if place > 0 { PocketRule() }
                    PocketLine(title: Pocket.number(reading.value), text: reading.said) { EmptyView() }
                }
            }
        }
    }
}

struct PocketGoalSheet: View {
    let project: String
    let desk: PocketDesk
    let close: () -> Void
    @State private var draft: Pocket.GoalDraft?

    private var goal: Pocket.Goal? { desk.project(project)?.goal }
    private var binding: Binding<Pocket.GoalDraft> { Binding(get: { draft ?? Pocket.GoalDraft(goal) }, set: { draft = $0 }) }
    private static let days: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    var body: some View {
        let problem = binding.wrappedValue.problem
        PocketField(name: "In one sentence") {
            TextField("", text: binding.text, axis: .vertical).lineLimit(2...4).pocketInput().accessibilityIdentifier("pocket.goal.sentence")
        }
        HStack(alignment: .bottom, spacing: 10) {
            PocketField(name: "Counted in") { TextField("orders a week", text: binding.measure).pocketInput().accessibilityIdentifier("pocket.goal.measure") }
            PocketField(name: "Up to") { TextField("", text: binding.target).keyboardType(.decimalPad).pocketInput().accessibilityIdentifier("pocket.goal.target") }.frame(width: 80)
        }
        InboxFlow(spacing: 10, lineSpacing: 11) {
            PocketField(name: "By") { by }
            PocketField(name: "State") {
                choice(Pocket.words(binding.wrappedValue.state), id: "state") {
                    ForEach(Pocket.Goal.State.allCases, id: \.self) { state in Button(Pocket.words(state)) { binding.wrappedValue.state = state } }
                }
            }
            PocketField(name: "Looked after by") {
                choice(binding.wrappedValue.owner.isEmpty ? "nobody" : binding.wrappedValue.owner, id: "owner") {
                    ForEach(owners, id: \.self) { slug in Button(slug) { binding.wrappedValue.owner = slug } }
                    Button("nobody") { binding.wrappedValue.owner = "" }
                }
            }
        }
        if let problem, draft != nil { Text(problem).pocketError().accessibilityIdentifier("pocket.goal.problem") }
        Button("Save") {
            let wanted = binding.wrappedValue
            Task { if await desk.save(wanted, in: project) { close() } }
        }
        .buttonStyle(PocketButtonStyle(look: .primary)).disabled(problem != nil || desk.doing).accessibilityIdentifier("pocket.goal.save")
        Text(Pocket.readNext).ink(12).foregroundStyle(InboxInk.muted)
    }

    private var owners: [String] { (desk.project(project)?.team.value?.roles ?? []).filter { $0.proposal == nil }.map(\.slug) }

    @ViewBuilder private var by: some View {
        if let day = GoalDay(binding.wrappedValue.by) {
            HStack(spacing: 6) {
                DatePicker("By", selection: Binding(get: { day.date }, set: { binding.wrappedValue.by = Self.days.string(from: $0) }), displayedComponents: .date)
                    .labelsHidden().datePickerStyle(.compact).tint(InboxInk.accent).accessibilityIdentifier("pocket.goal.by")
                Button("No day") { binding.wrappedValue.by = "" }.buttonStyle(PocketButtonStyle(look: .ghost, small: true)).accessibilityIdentifier("pocket.goal.noday")
            }
        } else {
            Button("Choose a day") { binding.wrappedValue.by = Self.days.string(from: desk.source.now) }.buttonStyle(PocketButtonStyle(small: true)).accessibilityIdentifier("pocket.goal.day")
        }
    }

    private struct GoalDay {
        let date: Date
        @MainActor init?(_ text: String) {
            guard let date = PocketGoalSheet.days.date(from: text) else { return nil }
            self.date = date
        }
    }

    private func choice<Items: View>(_ chosen: String, id: String, @ViewBuilder items: () -> Items) -> some View {
        Menu { items() } label: {
            HStack(spacing: 6) {
                Text(chosen).font(.system(size: 13))
                PocketIconView(.chevron, size: 11).rotationEffect(.degrees(90)).foregroundStyle(PocketInk.faint)
            }
            .foregroundStyle(InboxInk.ink).padding(.vertical, 7).padding(.horizontal, 10).frame(minHeight: 32)
            .inboxBox(InboxInk.window, InboxInk.line2, radius: 7)
            .contentShape(Rectangle().inset(by: -6))
        }
        .accessibilityIdentifier("pocket.goal.\(id)")
    }
}
