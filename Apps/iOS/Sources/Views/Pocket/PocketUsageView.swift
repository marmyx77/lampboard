import LampBoardCore
import SwiftUI

/// What was spent: the period's figures, the days, by whom, the accounts' own limits.
struct PocketUsageView: View {
    let desk: PocketDesk
    let machines: [Pocket.Machine]
    let show: (PocketSheet) -> Void

    @Environment(\.pocketWide) private var wide
    @State private var period = Pocket.Period.week
    @State private var by = Pocket.Grouping.role
    @State private var day: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Usage").tracking(-0.22).ink(22, .bold).foregroundStyle(InboxInk.ink).accessibilityAddTraits(.isHeader).padding(.bottom, 8).accessibilityIdentifier("pocket.title")
            PocketBanner(machines: machines, now: desk.source.now)
            content
        }
        .task(id: period) {
            day = nil
            await desk.load(period)
        }
    }

    @ViewBuilder private var content: some View {
        switch desk.usage[period] ?? .loading {
        case .loading: PocketSkeleton(lines: 6)
        case .failed:
            PocketNote(kind: .bad, icon: .know, title: "The count could not be read", text: "Caps still hold with what was counted before.") {
                Button("Try again") { Task { await desk.load(period) } }.buttonStyle(PocketButtonStyle()).accessibilityIdentifier("pocket.usage.again")
            }
            .accessibilityIdentifier("pocket.usage.failed")
        case .ready(let usage) where usage.isEmpty:
            Text("Nothing counted yet.").ink(12.5).foregroundStyle(InboxInk.muted).padding(.vertical, 10).accessibilityIdentifier("pocket.usage.empty")
        case .ready(let usage):
            if wide {
                PocketColumns(gap: 22, share: 1.15 / 2.15) {
                    spent(usage)
                    accounts(usage)
                }
            } else {
                spent(usage)
                accounts(usage)
            }
        }
    }

    private func spent(_ usage: Pocket.Usage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PocketSegments(values: Pocket.Period.allCases, title: \.title, chosen: $period, id: "period").padding(.bottom, 12)
            InboxFlow(spacing: 22, lineSpacing: 22) {
                ForEach(Pocket.figures(usage), id: \.name) { figure in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(figure.value).ink(17, .semibold).monospacedDigit().foregroundStyle(InboxInk.ink)
                        Text(figure.name).ink(12).foregroundStyle(InboxInk.muted)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 2).padding(.bottom, 14)
            if !usage.days.isEmpty { chart(usage.days).padding(.bottom, 16) }
            PocketSegments(values: Pocket.Grouping.allCases, title: \.title, chosen: $by, id: "by").padding(.bottom, 9)
            list(usage.by[by] ?? []).padding(.bottom, 16)
        }
    }

    private func chart(_ days: [Pocket.Day]) -> some View {
        let bars = Pocket.bars(days, pressed: day, clock: Pocket.Clock())
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Tokens a day").ink(12.5, .semibold).foregroundStyle(InboxInk.ink)
                Spacer(minLength: 0)
                Text(bars.head).ink(12.5).foregroundStyle(InboxInk.muted).accessibilityIdentifier("pocket.days.head")
            }
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(bars.heights.enumerated()), id: \.offset) { place, height in
                    Button { day = day == place ? nil : place } label: {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                                .fill(day == place ? InboxInk.accentInk : InboxInk.accent)
                                .opacity(day == nil || day == place ? 1 : 0.45)
                                .frame(maxWidth: 22).frame(height: 109 * height)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Pocket.Clock().format(days[place].date, "d MMMM") + ", " + Pocket.tokens(days[place].tokens))
                    .accessibilityAddTraits(day == place ? .isSelected : [])
                    .accessibilityIdentifier("pocket.day.\(bars.names[place])")
                }
            }
            .frame(height: 109)
            .padding(.bottom, 1)
            .overlay(alignment: .top) { PocketRule() }
            .overlay(alignment: .bottom) { Rectangle().fill(InboxInk.line2).frame(height: 1) }
            .padding(.top, 8)
            HStack(spacing: 0) {
                ForEach(Array(bars.names.enumerated()), id: \.offset) { _, name in Text(name).inkLine(11).foregroundStyle(PocketInk.faint).frame(maxWidth: .infinity) }
            }
            .padding(.top, 4)
            .accessibilityHidden(true)
        }
        .pocketCard()
    }

    private func list(_ rows: [Pocket.Spent]) -> some View {
        let most = max(1, rows.map(\.tokens).max() ?? 1)
        return PocketList {
            if rows.isEmpty { Text("Nothing counted yet.").ink(12.5).foregroundStyle(InboxInk.muted).padding(12).frame(maxWidth: .infinity, alignment: .leading) }
            ForEach(Array(rows.enumerated()), id: \.offset) { place, row in
                if place > 0 { PocketRule() }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(row.name).ink(13).foregroundStyle(InboxInk.ink)
                            Text(row.note).ink(12).foregroundStyle(InboxInk.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(Pocket.tokens(row.tokens)).inkLine(13).monospacedDigit().foregroundStyle(InboxInk.ink)
                    }
                    GeometryReader { box in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3).fill(InboxInk.soft)
                            RoundedRectangle(cornerRadius: 3).fill(InboxInk.accent).frame(width: box.size.width * CGFloat(row.tokens) / CGFloat(most))
                        }
                    }
                    .frame(height: 5)
                }
                .padding(.vertical, 9).padding(.horizontal, 13)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("pocket.spent.\(row.name)")
            }
        }
    }

    private func accounts(_ usage: Pocket.Usage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !usage.accounts.isEmpty { PocketHeading(title: "Account limits").padding(.bottom, 7) }
            ForEach(Array(usage.accounts.enumerated()), id: \.offset) { _, account in
                (account.loggedIn ? AnyView(limits(account)) : AnyView(away(account))).padding(.bottom, 16)
            }
            if let row = Pocket.gapsRow(usage.gaps) {
                PocketList { PocketRow(title: row.title, text: row.text, id: "pocket.gaps") { show(.gaps) } }
            }
        }
    }

    private func limits(_ account: Pocket.Account) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(account.limits.enumerated()), id: \.offset) { place, limit in
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(limit.name).ink(12.5).foregroundStyle(InboxInk.ink)
                        Spacer(minLength: 0)
                        Text(Pocket.limit(limit)).ink(12.5).foregroundStyle(InboxInk.muted)
                    }
                    if let percent = limit.percent { PocketMeter(share: Double(percent) / 100, color: percent >= 80 ? InboxInk.amber : InboxInk.accent) }
                }
                .padding(.top, place > 0 ? 12 : 0)
                .accessibilityElement(children: .combine)
            }
            if let fee = account.fee { Text("\(fee), the same however much you use.").ink(12).foregroundStyle(InboxInk.muted).padding(.top, 10) }
        }
        .pocketCard()
    }

    private func away(_ account: Pocket.Account) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(account.name).ink(12.5).foregroundStyle(InboxInk.ink)
                Spacer(minLength: 0)
                PocketTag(text: "Not logged in", kind: .bad)
            }
            Text("Its limits are not known. That is not 0%.").ink(12).foregroundStyle(InboxInk.muted)
        }
        .pocketCard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pocket.account.away")
    }
}
