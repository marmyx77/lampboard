import SwiftUI

/// The bar's count: «1 needs you · 2 to read · 1 stopped». A tap shows only those
/// rows, another shows them all (L.D6, L.D7).
struct CountButton: View {
    @Environment(LightsStore.self) private var store

    var body: some View {
        let line = store.countLine
        let filtering = store.prefs.onlyWaiting
        Button {
            store.setOnlyWaiting(!filtering)
        } label: {
            Text(line ?? (filtering ? "nothing waits" : "all quiet"))
                .font(.system(.footnote, design: .rounded).weight(filtering ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(filtering ? Color.white.opacity(0.9) : Theme.time)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("bar.count")
        .accessibilityHint(filtering ? "Shows every row" : "Shows only the rows that wait for you")
    }
}

/// The problem strip (L.F10): a machine that does not answer, or a state too old to trust.
struct IssueStrip: View {
    @Environment(LightsStore.self) private var store

    var body: some View {
        let issues = store.issues
        if !issues.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(issues) { issue in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: issue.kind == .unreachable ? "wifi.exclamationmark" : "clock.badge.exclamationmark")
                            .font(.footnote.weight(.semibold))
                        Text(issue.text)
                            .font(.system(.footnote, design: .rounded).weight(.medium))
                            .lineLimit(2)
                    }
                    .foregroundStyle(Theme.warning)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("issue.\(issue.sourceId)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Theme.warning.opacity(0.12))
        }
    }
}

/// «Usage left»: how much of the session limit is used, and when it comes back (L.M1).
struct UsageStrip: View {
    @Environment(LightsStore.self) private var store

    var body: some View {
        if let line = store.allowance {
            HStack(spacing: 8) {
                Text("Session")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.70))
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule().fill(Color(LightPalette.allowance(percent: line.percent)))
                            .frame(width: proxy.size.width * CGFloat(min(100, max(0, line.percent))) / 100)
                    }
                }
                .frame(height: 5)
                Text("\(line.percent)%")
                    .font(.system(size: 12, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.70))
                    .frame(width: 46, alignment: .trailing)
                Text(ShortSpan.label(seconds: line.resetsAt.timeIntervalSince(store.now)))
                    .font(.system(size: 12, design: .rounded))
                    .monospacedDigit()
                    // The Mac's 0.42 is 4.0:1 on this ground: below WCAG AA for 12 pt text.
                    .foregroundStyle(Theme.time)
                    .frame(width: 44, alignment: .trailing)
            }
            .frame(height: 22)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Session usage \(line.percent) percent, resets in \(ShortSpan.label(seconds: line.resetsAt.timeIntervalSince(store.now)))")
            .accessibilityIdentifier("strip.usage")
        }
    }
}

/// The demo, said at the foot of the column while it plays (L.O4).
struct DemoStrip: View {
    var body: some View {
        HStack(spacing: 8) {
            DemoBadge()
            Text("Invented sessions on invented machines. Nothing here is real or uses the network.")
                .font(.caption)
                .foregroundStyle(Theme.muted)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }
}

/// «Demo», always in view while the demo plays (L.O4).
struct DemoBadge: View {
    var body: some View {
        Text("Demo")
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(Theme.accentSoft))
            .accessibilityLabel("Demo: invented sessions")
            .accessibilityIdentifier("badge.demo")
    }
}

/// The legend: the six states, what each means for you, and how many rows are in it now.
struct LegendSheet: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(LightStatus.legendOrder, id: \.self) { status in
                        HStack(alignment: .top, spacing: 12) {
                            LampView(status: status, size: 16, calm: true)
                                .frame(width: 24, height: 22)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(status.label)
                                    .font(.system(.body, design: .rounded).weight(.semibold))
                                    .foregroundStyle(Theme.ink)
                                Text(status.meaning)
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.muted)
                            }
                            Spacer(minLength: 4)
                            let count = store.allSessions.filter { $0.status == status }.count
                            Text("\(count)")
                                .font(.system(.body, design: .rounded).weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(count == 0 ? Theme.muted.opacity(0.5) : Theme.ink)
                        }
                        .accessibilityElement(children: .combine)
                        .listRowBackground(Theme.panel)
                    }
                } footer: {
                    Text("The ring beside a lamp is how full that conversation's context is; its letter is the model: O Opus, S Sonnet, H Haiku, G Codex, n unknown. A dashed ring means nothing was read yet.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.window)
            .navigationTitle("Legend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.legend")
    }
}

/// Moving rows with the hand: the person's order, and nothing else, places them (D23).
struct ReorderSheet: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var keys: [String] = []

    var body: some View {
        NavigationStack {
            List {
                ForEach(keys, id: \.self) { key in
                    if let row = row(key) {
                        HStack(spacing: 10) {
                            LampView(status: row.status, size: 13, calm: true)
                            Text(row.displayName).foregroundStyle(Theme.ink)
                            Spacer()
                            Text(store.machineName(for: row.sourceId)).font(.footnote).foregroundStyle(Theme.muted)
                        }
                        .listRowBackground(Theme.panel)
                    }
                }
                .onMove { keys.move(fromOffsets: $0, toOffset: $1) }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(Theme.window)
            .navigationTitle("Order")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        store.setOrder(RowOrder.adopting(store.prefs.order, into: keys))
                        dismiss()
                    }
                }
            }
            .onAppear { keys = store.rendering.rows.map(\.id) }
        }
    }

    private func row(_ key: String) -> LightRow? { store.rendering.rows.first { $0.id == key } }
}
