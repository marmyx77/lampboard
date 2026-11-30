import LampBoardCore
import SwiftUI

/// «Usage» (approved mock 5): what was spent and on what, the caps, the accounts, and
/// what could not be counted; every machine's together.
struct HubUsagePage: View {
    @ObservedObject var spend: HubSpend
    let allowance: () -> [AllowanceReport]
    let reread: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("Usage").css(13, .semibold)
                    Text(scope).css(13).foregroundStyle(HubPalette.muted)
                    Spacer(minLength: 8)
                    if spend.loading { ProgressView().controlSize(.small) }
                }
                .padding(.horizontal, 24).frame(height: 53)
                CrewRule()
            }
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Usage").tracking(-0.2).css(20, .bold)
                    tabs.padding(.top, 8).padding(.bottom, 14)
                    ForEach(spend.known.filter { spend.problems[$0] != nil }, id: \.self) { host in quiet(host) }
                    if let refused = spend.refused { Text(refused).crewWords(12.5).foregroundStyle(CrewInk.redInk).padding(.bottom, 10).accessibilityIdentifier("hub.usage.refused") }
                    if spend.known.isEmpty { none } else {
                        switch spend.wish.tab {
                        case .overview: HubUsageOverview(spend: spend)
                        case .caps: HubUsageCaps(spend: spend)
                        case .accounts: HubUsageAccounts(spend: spend, allowance: allowance, reread: reread)
                        case .gaps: HubUsageGaps(spend: spend)
                        }
                    }
                }
                .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(HubPalette.window).foregroundStyle(HubPalette.ink)
        .overlay(alignment: .bottom) {
            if let toast = spend.toast { CrewToast(text: toast.text, undo: toast.undo) { spend.toast = nil } }
        }
        .focusable().focusEffectDisabled().focused($focused)
        .onKeyPress(action: key)
        .onAppear { focused = true }
        .task(id: spend.wish) {
            spend.forgetParts()
            // The figures move with the runs: read again while the page is looked at.
            while !Task.isCancelled {
                await spend.reload()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .accessibilityIdentifier("hub.usage.page")
    }

    private var scope: String {
        let n = spend.known.count
        return (spend.wish.project ?? "All projects") + ", " + (n == 1 ? "one machine" : "\(n) machines")
    }

    private var none: some View {
        VStack(spacing: 4) {
            Text("No machine counts yet").css(16, .semibold)
            Text("A machine with lampd counts what its roles spend, and holds them to their caps.").css(13).foregroundStyle(HubPalette.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 240)
    }

    private func quiet(_ host: String) -> some View {
        let at = spend.caps[host]?.at
        let connected = spend.hosts().contains(host)
        return CrewNote(look: .warn, icon: connected ? .wait : .off, title: connected ? "As of \(at.map { CrewWords.Clock().hm($0) } ?? "never")" : "\(host) does not answer",
                        text: connected ? spend.problems[host] ?? "" : (at.map { "Numbers from \(host) stop at \(CrewWords.Clock().hm($0)). " } ?? "") + "A cap there still stops its runs by itself.")
            .padding(.bottom, 10)
    }

    private var tabs: some View {
        VStack(spacing: 0) {
            HStack(spacing: 18) {
                ForEach(SpendPage.Tab.allCases, id: \.self) { tab in
                    let on = spend.wish.tab == tab
                    Button { choose(tab) } label: {
                        Text(tab.label + (tab == .gaps && spend.gapCount > 0 ? " · \(spend.gapCount)" : "")).css(13, on ? .semibold : .regular)
                            .foregroundStyle(on ? HubPalette.ink : HubPalette.muted).padding(.vertical, 8)
                            .overlay(alignment: .bottom) { if on { Rectangle().fill(HubPalette.accent).frame(height: 2) } }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("hub.usage.tab.\(tab.rawValue)")
                }
                Spacer(minLength: 0)
            }
            CrewRule()
        }
        .frame(maxWidth: 760)
    }

    private func choose(_ tab: SpendPage.Tab) {
        spend.wish.tab = tab
        spend.editing = nil
        spend.adding = false
    }

    private func key(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isEmpty, let n = Int(press.characters), (1...4).contains(n) else { return .ignored }
        choose(SpendPage.Tab.allCases[n - 1])
        return .handled
    }
}

/// The Overview: what waits for the person, the period, the figures, the days, the lines.
struct HubUsageOverview: View {
    @ObservedObject var spend: HubSpend
    @State private var all = false

    var body: some View {
        let asking = spend.cards.filter { SpendPage.card($0.card, now: HubClock.now()).asks }
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) { ForEach(asking, id: \.card.id) { asked($0.host, $0.card) } }
            period.padding(.top, asking.isEmpty ? 0 : 10)
            if spend.datesWrong { EmptyView() }
            else if let usage = spend.total { figures(usage) }
            else if spend.loading { CrewSkeleton(rows: 6) }
            else { empty }
        }
    }

    private var empty: some View {
        VStack(spacing: 4) {
            Text("Nothing counted yet").css(16, .semibold)
            Text("The first run of the day shows here.").css(13).foregroundStyle(HubPalette.muted)
        }
        .frame(maxWidth: 760, minHeight: 240)
    }

    private func asked(_ host: String, _ card: SpendCaps.Card) -> some View {
        let shown = SpendPage.card(card, now: HubClock.now())
        return VStack(alignment: .leading, spacing: 0) {
            Text("\(shown.name) reached its cap and stopped").css(13, .semibold)
            (Text(shown.spent).font(.system(size: 12, weight: .semibold)).foregroundColor(HubPalette.inkSoft) + Text(" " + shown.of)).css(12).foregroundStyle(HubPalette.muted).padding(.top, 8)
            HubRaiseForm(spend: spend, host: host, card: card)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: 760, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(CrewInk.redLine, lineWidth: 1))
    }

    @ViewBuilder private var period: some View {
        HStack(spacing: 8) {
            CrewSegments(choices: SpendPage.Period.allCases.map { ($0.rawValue, $0.label) }, value: spend.wish.period.rawValue, press: { spend.wish.period = SpendPage.Period(rawValue: $0) ?? .days7 }, y: 5)
            CrewPick(label: "Project", value: $spend.wish.project, choices: [(String?.none, "All projects")] + (spend.total?.projects ?? []).map { (String?.some($0), $0) }).frame(width: 150)
        }
        .padding(.bottom, 14)
        if spend.wish.period == .custom {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    CrewLabelled(label: "From") { DatePicker("From", selection: $spend.wish.from, displayedComponents: .date).labelsHidden() }.fixedSize()
                    CrewLabelled(label: "To") { DatePicker("To", selection: $spend.wish.to, displayedComponents: .date).labelsHidden() }.fixedSize()
                }
                if spend.datesWrong { Text("From is after To.").crewWords(12).foregroundStyle(CrewInk.redInk) }
            }
            .padding(.bottom, 12)
        }
    }

    @ViewBuilder private func figures(_ usage: SpendUsage) -> some View {
        HStack(spacing: 26) {
            ForEach(SpendPage.kpis(usage), id: \.word) { kpi in
                VStack(alignment: .leading, spacing: 0) {
                    Text(kpi.value).css(16, .semibold).monospacedDigit()
                    Text(kpi.word).css(12.5).foregroundStyle(HubPalette.muted)
                }
            }
        }
        .padding(.bottom, 16)
        days(usage)
        CrewSegments(choices: SpendPage.splits.map { ($0.by.rawValue, $0.label) }, value: spend.wish.by.rawValue, press: { spend.wish.by = CostGrouping(rawValue: $0) ?? .role }, y: 5).padding(.top, 18)
        table(usage)
        if let missing = SpendPage.missing(usage) { Text(missing).crewWords(12).foregroundStyle(HubPalette.amberInk).padding(.top, 8) }
        Text("A task counts its sub-tasks once. Read, written and cached tokens are counted apart: open a row of Model to see them.").crewWords(12).foregroundStyle(HubPalette.muted).padding(.top, 8)
    }

    private func days(_ usage: SpendUsage) -> some View {
        let (top, bars) = SpendPage.bars(usage.days)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Tokens a day").css(13, .semibold)
                Text(SpendPage.daysHint(usage.days, chosen: spend.day)).css(12.5).foregroundStyle(HubPalette.muted)
                Spacer(minLength: 8)
                Button(spend.table ? "Chart" : "Table") { spend.table.toggle() }.buttonStyle(MockLinkStyle())
            }
            if spend.table {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(bars) { bar in
                        HStack { Text(bar.long).css(12.5); Spacer(); Text(bar.tokens).css(12.5).monospacedDigit() }.padding(.vertical, 3).frame(maxWidth: 260)
                    }
                }
                .padding(.top, 10)
            } else {
                HStack(alignment: .top, spacing: 8) {
                    ZStack(alignment: .topTrailing) {
                        Text(TeamChange.tokens(top)).css(11).offset(y: -8)
                        Text(TeamChange.tokens(top / 2)).css(11).offset(y: 57)
                        Text("0").css(11).offset(y: 122)
                    }
                    .foregroundStyle(CrewInk.faint).monospacedDigit().frame(width: 38, height: 130, alignment: .topTrailing)
                    VStack(spacing: 4) {
                        HStack(alignment: .bottom, spacing: 2) {
                            ForEach(bars) { bar in
                                Button { spend.day = spend.day == bar.day ? nil : bar.day } label: {
                                    VStack(spacing: 0) {
                                        Spacer(minLength: 0)
                                        UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4).fill(spend.day == bar.day ? CrewInk.accentInk : HubPalette.accent)
                                            .opacity(spend.day == nil || spend.day == bar.day ? 1 : 0.45)
                                            .frame(maxWidth: 24).frame(height: 130 * bar.fraction)
                                    }
                                    .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).help("\(bar.long): \(bar.tokens)").accessibilityLabel("\(bar.long), \(bar.tokens) tokens")
                            }
                        }
                        .frame(height: 130)
                        .background(alignment: .top) { Rectangle().fill(HubPalette.line).frame(height: 1) }
                        .background(alignment: .center) { Rectangle().fill(HubPalette.line).frame(height: 1) }
                        .overlay(alignment: .bottom) { Rectangle().fill(HubPalette.line2).frame(height: 1) }
                        HStack(spacing: 2) {
                            ForEach(Array(bars.enumerated()), id: \.element.id) { index, bar in
                                Text(index % 2 == 1 ? bar.short : "").font(.system(size: 11)).foregroundStyle(CrewInk.faint).frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
                .padding(.top, 10)
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 13)
        .frame(maxWidth: 760, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line, lineWidth: 1))
    }

    private static let shown = 9

    private func table(_ usage: SpendUsage) -> some View {
        let lines = SpendPage.lines(usage, by: spend.wish.by)
        let drawn = all || lines.count <= Self.shown + 2 ? lines : Array(lines.prefix(Self.shown))
        return VStack(spacing: 0) {
            row("Who", nil, nil, "Tokens", nil, "Runs").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(CrewInk.faint).padding(.horizontal, 13).padding(.vertical, 8)
            LazyVStack(spacing: 0) {
                ForEach(drawn) { line in
                    CrewRule()
                    Button { Task { await spend.open(line) } } label: {
                        row(line.name, line.small, line.fraction, line.tokens, line.money, line.runs).font(.system(size: 13)).padding(.horizontal, 13).padding(.vertical, 8).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if spend.opened == line.id { opened(line) }
                }
            }
            if lines.isEmpty { CrewRule(); Text("Nothing was spent in this span.").css(12.5).foregroundStyle(HubPalette.muted).padding(.horizontal, 13).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading) }
            if drawn.count < lines.count {
                CrewRule()
                HStack { Button("Show the other \(lines.count - drawn.count)") { all = true }.crew(.plain, .small); Spacer() }.padding(.horizontal, 13).padding(.vertical, 9)
            }
        }
        .frame(maxWidth: 760)
        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line, lineWidth: 1))
        .padding(.top, 10)
    }

    @ViewBuilder private func opened(_ line: SpendPage.Line) -> some View {
        let parts = spend.parts[line.id] ?? ([.role, .project, .account].contains(spend.wish.by) ? nil : line.parts)
        if let parts {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                CrewRule()
                row(part.name, nil, part.fraction, part.tokens, nil, "").font(.system(size: 12.5)).foregroundStyle(HubPalette.inkSoft).padding(.leading, 32).padding(.trailing, 13).padding(.vertical, 8)
            }
            if parts.isEmpty { CrewRule(); Text("Nothing to split").font(.system(size: 12.5)).foregroundStyle(HubPalette.inkSoft).padding(.leading, 32).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading) }
        } else {
            CrewRule()
            Text("Reading…").font(.system(size: 12.5)).foregroundStyle(HubPalette.muted).padding(.leading, 32).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// `.ur`: 1.4 and 1 parts, then 92 and 72 points.
    private func row(_ name: String, _ small: String?, _ fraction: Double?, _ tokens: String, _ money: String?, _ runs: String) -> some View {
        GeometryReader { geo in
            let free = max(0, geo.size.width - 92 - 72 - 30)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).lineLimit(1)
                    if let small, !small.isEmpty { Text(small).font(.system(size: 11.5)).foregroundStyle(HubPalette.muted).lineLimit(1) }
                }
                .frame(width: free * 1.4 / 2.4, alignment: .leading)
                ZStack(alignment: .leading) {
                    if let fraction {
                        RoundedRectangle(cornerRadius: 3).fill(HubPalette.soft)
                        RoundedRectangle(cornerRadius: 3).fill(HubPalette.accent).frame(width: free / 2.4 * min(1, max(0, fraction)))
                    }
                }
                .frame(width: free / 2.4, height: 6)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(tokens).lineLimit(1).minimumScaleFactor(0.7)
                    if let money { Text(money).font(.system(size: 11.5)).foregroundStyle(HubPalette.muted) }
                }
                .monospacedDigit().frame(width: 92, alignment: .trailing)
                Text(runs).monospacedDigit().foregroundStyle(fraction == nil ? CrewInk.faint : HubPalette.muted).frame(width: 72, alignment: .trailing)
            }
            .frame(height: geo.size.height)
        }
        .frame(height: (small?.isEmpty == false || money != nil) ? 34 : 18)
    }
}

/// The Caps tab.
struct HubUsageCaps: View {
    @ObservedObject var spend: HubSpend
    @State private var all = false
    @State private var over = ""

    var body: some View {
        let hosts = Set(spend.cards.map(\.host))
        let ordered = SpendPage.ordered(spend.cards.map(\.card)).compactMap { card in spend.cards.first { $0.card == card } }
        let drawn = all || ordered.count <= 22 ? ordered : Array(ordered.prefix(20))
        VStack(alignment: .leading, spacing: 8) {
            if ordered.isEmpty, !spend.adding {
                VStack(spacing: 4) {
                    Text("No cap yet").css(16, .semibold)
                    Text("Without one, only the account limit stops a role.").css(13).foregroundStyle(HubPalette.muted)
                    Button("Add a cap") { spend.adding = true }.crew(.primary, .acts).padding(.top, 14)
                }
                .frame(maxWidth: 760, minHeight: 240)
            } else {
                Text(SpendPage.counts(spend.cards.map(\.card))).crewWords(12).foregroundStyle(HubPalette.muted).padding(.bottom, 6)
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(drawn, id: \.card.id) { HubCapCard(spend: spend, host: $0.host, card: $0.card, machine: hosts.count > 1 ? $0.host : nil) }
                }
                if drawn.count < ordered.count { Button("Show the other \(ordered.count - drawn.count)") { all = true }.crew(.plain, .small) }
                if spend.adding { add } else { Button("Add a cap") { spend.adding = true }.crew(.plain, .acts).padding(.top, 6).accessibilityIdentifier("hub.cap.add") }
            }
        }
        .frame(maxWidth: 760, alignment: .leading)
    }

    private var add: some View {
        let scopes = spend.scopes.filter { one in !spend.cards.contains { $0.host == one.host && $0.card.policy.scope == one.scope && $0.card.state != "off" } }
        let chosen = scopes.first { "\($0.host)|\($0.scope.id)" == over } ?? scopes.first
        return VStack(alignment: .leading, spacing: 10) {
            if let chosen {
                CrewLabelled(label: "Over") {
                    CrewPick(label: "Over", value: Binding(get: { "\(chosen.host)|\(chosen.scope.id)" }, set: { over = $0 }),
                             choices: scopes.map { one in ("\(one.host)|\(one.scope.id)", SpendPage.name(one.scope).name + ", " + SpendPage.name(one.scope).kind + (Set(spend.scopes.map(\.host)).count > 1 ? ", \(one.host)" : "")) })
                        .frame(width: 320)
                }
                HubCapForm(spend: spend, host: chosen.host, scope: chosen.scope, card: nil, form: .init(scope: chosen.scope)).id(chosen.scope.id)
            } else {
                Text("Everything there is has its cap.").css(12.5).foregroundStyle(HubPalette.muted)
                Button("Cancel") { spend.adding = false }.crew(.ghost, .small)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: 760, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line, lineWidth: 1))
    }
}

/// The Accounts tab: each account's limits as the Mac last read them, and what went
/// through it as its machine counted it.
struct HubUsageAccounts: View {
    @ObservedObject var spend: HubSpend
    let allowance: () -> [AllowanceReport]
    let reread: () -> Void
    @State private var fees: [String: String] = [:]

    var body: some View {
        let limits = AllowanceReport.merged(allowance())
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(limits.enumerated()), id: \.offset) { index, report in limit(report, first: index == 0) }
            ForEach(spend.accounts.keys.sorted(), id: \.self) { host in
                ForEach(spend.accounts[host] ?? []) { account in
                    registered(host, account).padding(.top, limits.isEmpty && host == spend.accounts.keys.min() && account.id == spend.accounts[host]?.first?.id ? 0 : 14)
                }
            }
            if limits.isEmpty, spend.accounts.values.allSatisfy(\.isEmpty) {
                Text(spend.loading ? "Reading…" : "No account is read yet. Turn on Account allowance in Settings to see its limits.").crewWords(12.5).foregroundStyle(HubPalette.muted)
            }
        }
    }

    private func limit(_ report: AllowanceReport, first: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CrewBoxHead(title: report.label, hint: "Claude subscription, on \(report.machine)") {
                Button("Read again", action: reread).crew(.ghost, .small)
            }
            ForEach(Array(report.limits.limits.enumerated()), id: \.offset) { index, one in
                if index > 0 { CrewRule() }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Text(one.label).css(13)
                        Spacer(minLength: 8)
                        Text("\(one.percent)%").css(13, .semibold).monospacedDigit()
                        Text(one.resetsAt.map { "starts again \(CrewWords.Clock().next($0, now: HubClock.now()))" } ?? "").css(12).foregroundStyle(HubPalette.muted)
                    }
                    CrewMeter(fill: Double(one.percent) / 100, look: one.percent >= 80 ? .near : .plain).padding(.top, 7)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
            }
            if report.limits.limits.isEmpty { Text("Its limits are not known. That is not 0%.").css(12.5).foregroundStyle(HubPalette.muted).padding(.horizontal, 12).padding(.vertical, 9) }
            CrewBoxFoot { Text("Read at \(CrewWords.Clock().hm(report.limits.readAt)), as reported.") }
        }
        .padding(1)
        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line, lineWidth: 1))
        .frame(maxWidth: 760, alignment: .leading)
        .padding(.top, first ? 0 : 14)
    }

    private func registered(_ host: String, _ a: SpendAccount) -> some View {
        let key = host + "|" + a.account
        return VStack(alignment: .leading, spacing: 0) {
            CrewBoxHead(title: SpendPage.account(a.account), hint: "\(billing(a)), on \(host)") { EmptyView() }
            CrewBoxFoot {
                Text(words(a))
                Spacer(minLength: 8)
                if a.billing != .meteredApi { Button(a.monthlyMicro == nil ? "Say its fee" : "Change the fee") { spend.fee = spend.fee == key ? nil : key }.crew(.ghost, .small) }
            }
            if spend.fee == key {
                CrewBoxFoot {
                    CrewField(label: "Fee", text: Binding(get: { fees[key] ?? a.monthlyMicro.map { SpendPage.field($0, .owed) } ?? "" }, set: { fees[key] = $0 }), width: 90)
                    Text("$ a month, from today")
                    Button("Save") { save(host, a, key) }.crew(.primary, .small).disabled(SpendPage.typed(fees[key] ?? "", .owed) == nil)
                }
            }
        }
        .padding(1)
        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line, lineWidth: 1))
        .frame(maxWidth: 760, alignment: .leading)
    }

    private func billing(_ a: SpendAccount) -> String {
        switch a.billing {
        case nil, .unknown?: return "nobody said how it is billed"
        case .meteredApi?: return "paid by use"
        case .subscriptionIncluded?: return "a plan" + (a.plan.map { ", \($0)" } ?? "")
        case .subscriptionOverage?: return "a plan, and what goes over it"
        case .credits?: return "credits"
        case .fixed?: return "a fixed fee"
        }
    }

    private func words(_ a: SpendAccount) -> String {
        var out: [String] = []
        if let fee = a.monthlyMicro { out.append("\(SpendPage.money(fee)) a month, the same however much you use") }
        out.append("\(SpendPage.tokens(a.totals)) tokens this month")
        if a.totals.owedMicroUsd > 0 { out.append("\(SpendPage.money(a.totals.owedMicroUsd)) paid by use" + (a.totals.estimated > 0 ? ", worked out from the price list" + (spend.usage.values.compactMap(\.ratesOf).max().map { " of \(SpendPage.day($0))" } ?? "") : "")) }
        return out.joined(separator: ". ") + "."
    }

    private func save(_ host: String, _ a: SpendAccount, _ key: String) {
        guard let typed = SpendPage.typed(fees[key] ?? "", .owed) else { return }
        Task {
            if await spend.act(.init(.fee, account: a.account, amount: typed.words, revision: a.revision), host: host, said: "Fee saved from today. Past months keep theirs.") { spend.fee = nil; fees[key] = nil }
        }
    }
}

/// «Not counted»: what nobody knows the cost of, and why.
struct HubUsageGaps: View {
    @ObservedObject var spend: HubSpend
    @State private var counting = false

    var body: some View {
        let lines = spend.gaps.keys.sorted().flatMap { host in SpendPage.gaps(spend.gaps[host] ?? .init(events: [], runs: [], moreEvents: false, moreRuns: false), now: HubClock.now()).map { (host, $0) } }
        VStack(alignment: .leading, spacing: 0) {
            if spend.gaps.isEmpty, spend.loading { CrewSkeleton(rows: 4) }
            else if lines.isEmpty { Text("Every run is counted.").css(12.5).foregroundStyle(HubPalette.muted).padding(.vertical, 10) }
            else {
                VStack(spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.element.1.id) { index, one in
                        CrewRow(title: one.1.title, small: one.1.why, first: index == 0) {
                            if one.1.waiting { CrewTag(text: "waiting") } else { Button("Count again") { count(one.0) }.crew(.plain, .small).disabled(counting) }
                        }
                    }
                }
                .padding(1)
                .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line, lineWidth: 1))
                .frame(maxWidth: 760)
                Text("A run without a count is unknown, not free. It warns on its cap.").crewWords(12).foregroundStyle(HubPalette.muted).padding(.top, 8)
                if spend.gaps.values.contains(where: { $0.moreRuns || $0.moreEvents }) { Text("There are more than these.").crewWords(12).foregroundStyle(HubPalette.muted).padding(.top, 4) }
            }
        }
    }

    private func count(_ host: String) {
        counting = true
        Task {
            defer { counting = false }
            let before = spend.gapCount
            if await spend.act(.init(.countAgain), host: host) { spend.show(spend.gapCount < before ? "Counted: \(before - spend.gapCount) more" : "Counted again: nothing new is known") }
        }
    }
}
