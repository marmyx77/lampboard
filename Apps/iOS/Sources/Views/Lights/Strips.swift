import SwiftUI
import LampBoardCore

/// The column's head: what waits, as a headline. A tap shows only those rows, another
/// shows them all (L.D6, L.D7); the rows keep their order either way (D23).
struct SummaryHeader: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.dynamicTypeSize) private var typeSize
    let filtering: Bool

    var body: some View {
        let summary = store.summary
        let line = store.countLine
        Button {
            store.setOnlyWaiting(!filtering)
        } label: {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
            layout {
              HStack(alignment: .center, spacing: 12) {
                Group {
                    if let status = summary.status {
                        LampView(status: status, size: 15, calm: status != .awaiting, glowScale: 1.2)
                    } else {
                        LampView(status: .idle, size: 15)
                    }
                }
                .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary.headline)
                        .font(.system(.title2, design: .rounded).weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                    if let detail = summary.detail {
                        Text(detail)
                            .font(.system(.subheadline, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Theme.muted)
                            .lineLimit(2)
                    }
                }
              }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                if line != nil || filtering {
                    Label(filtering ? "Show all" : "Only these",
                          systemImage: filtering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                        .labelStyle(.titleAndIcon)
                        .font(.system(.footnote, design: .rounded).weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 32)
                        .background(Capsule().fill(Theme.accentSoft))
                        .fixedSize()
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line ?? summary.headline)
        .accessibilityValue(filtering ? "showing only these" : "")
        .accessibilityIdentifier("bar.count")
        .accessibilityHint(filtering ? "Shows every row" : "Shows only the rows that wait for you")
    }
}

/// A machine that does not answer, or a state too old to trust (L.F10): said once,
/// above the rows it concerns, which stay in place, faded, with their age (D21).
/// Also what a machine's lights cannot show when they are read from the sessions'
/// files (D176), and the two refusals that need the person: a key, a host key.
struct MachineNotice: View {
    let issue: SourceIssue

    var body: some View {
        let parts = issue.text.components(separatedBy: " · ")
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Group {
                if issue.kind == .connecting {
                    ProgressView().controlSize(.small).tint(Theme.muted)
                } else {
                    Image(systemName: symbol)
                        .font(.system(.subheadline).weight(.semibold))
                        .foregroundStyle(issue.kind == .limited || issue.kind == .readingFiles || issue.kind == .away ? Theme.muted : Theme.warning)
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(parts.first ?? issue.text)
                    .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    .foregroundStyle(Theme.ink)
                if let detail = detail(parts) {
                    Text(detail)
                        .font(.system(.footnote, design: .rounded))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.panel))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([parts.first ?? issue.text, detail(parts)].compactMap { $0 }.joined(separator: ". "))
        .accessibilityIdentifier("issue.\(issue.sourceId)")
        .contentShape(Rectangle())
        .onTapGesture {
            guard issue.kind == .localNetwork, let url = URL(string: UIApplication.openSettingsURLString) else { return }
            UIApplication.shared.open(url)
        }
        .accessibilityAddTraits(issue.kind == .localNetwork ? .isButton : [])
    }

    private var symbol: String {
        switch issue.kind {
        case .unreachable: return "wifi.exclamationmark"
        case .stale: return "clock.badge.exclamationmark"
        case .limited: return "eye.slash"
        case .readingFiles: return "doc.text.magnifyingglass"
        case .keyRefused: return "key.slash"
        case .hostKeyChanged: return "exclamationmark.shield"
        case .connecting: return "ellipsis"
        case .notifications: return "bell.slash"
        case .away: return "clock.arrow.circlepath"
        case .localNetwork: return "wifi.slash"
        }
    }

    /// What a machine read with the action key cannot show, and why it is read that way.
    static func limitedDetail(_ why: ReadFallback?) -> String {
        let cannot = "its lights come from Claude Code's own files, read over ssh with this phone's action key: an answer to read and a failure do not show. A wait for you, working, paused and idle do."
        switch why {
        case .readKeyRefused?:
            return "It does not take this phone's read key yet, so \(cannot) Settings › Machines has the line that authorises this phone there."
        case .noService(tailscaleSSH: true)?:
            return "Port 22 over the tailnet is Tailscale SSH, which runs no LampBoard service for the read key, so \(cannot) Add its tailnet address with port 2222 in Settings › Machines."
        case .noService(tailscaleSSH: false)?, nil:
            return "LampBoard's service does not run there yet, so \(cannot)"
        }
    }

    private func detail(_ parts: [String]) -> String? {
        switch issue.kind {
        case .unreachable:
            let rest = parts.dropFirst()
            let from = rest.first { $0.hasPrefix("rows from") }.map { " (" + $0 + ")" } ?? ""
            let why = rest.first { !$0.hasPrefix("rows from") }.map { Self.sentence($0) + " " } ?? ""
            return "\(why)Its rows show the last state it sent\(from), faded. Its terminals open when it answers again."
        case .stale:
            return "What its rows say may have changed since."
        case .limited:
            let age = parts.count > 1 && parts[1].hasPrefix("read ") ? Self.sentence(parts[1]) + " " : ""
            return age + Self.limitedDetail(issue.fallback)
        case .readingFiles:
            return "LampBoard's service is stopped there, so lampd reads Claude Code's own files itself, through this phone's read key: no Face ID. An answer to read and a failure do not show; a wait for you, working, paused and idle do."
        case .keyRefused:
            return "Add this phone's key to its authorized_keys: Settings › Machines shows it."
        case .hostKeyChanged:
            return "It may be another machine at that address. Nothing was sent; check it in Settings › Machines."
        case .connecting, .away:
            return nil
        case .notifications:
            return parts.count > 1 ? Self.sentence(parts[1]) + " The lights here stay live; only the alerts are held." : nil
        case .localNetwork:
            return parts.count > 1 ? Self.sentence(parts[1]) : nil
        }
    }

    /// `read 3s ago` → `Read 3s ago.`
    private static func sentence(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst() + (text.hasSuffix(".") ? "" : ".")
    }
}

/// The thumb's way in: the first session that needs you, in the column's order, at
/// the bottom of the screen. It points at a row; it never moves one (D23).
struct JumpBar: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let session: LightSession
    let machine: String
    let more: Int
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                LampView(status: .awaiting, size: 14, glowScale: 1.2)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.displayName)
                        .font(.system(.headline, design: .rounded))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    Text("@" + RowText.machineShort(machine) + " · " + RowText.ask(for: session))
                        .font(.system(.subheadline, design: .rounded))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                }
                Spacer(minLength: 6)
                if more > 0 {
                    Text("+\(more)")
                        .font(.system(.footnote, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.badgeForeground)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Theme.badgeBackground))
                        .accessibilityHidden(true)
                }
                HStack(spacing: 4) {
                    // At the accessibility sizes the name needs the room; the arrow still says «go».
                    if !typeSize.isAccessibilitySize { Text("Answer") }
                    Image(systemName: "chevron.right").font(.footnote.weight(.bold))
                }
                .font(.system(.subheadline, design: .rounded).weight(.semibold))
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 14)
                .frame(minHeight: 38)
                .background(Capsule().fill(Theme.accent))
                .fixedSize()
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Theme.panel)
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.askEdge, lineWidth: 1))
                    .shadow(color: .black.opacity(0.45), radius: 14, x: 0, y: 6)
            )
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(JumpPressStyle())
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(session.displayName) needs you on \(machine): "
                            + (session.pendingAsk ?? (session.stateBasis == .sessionFile ? "open it to answer" : "a question"))
                            + (more > 0 ? ", and \(more) more" : ""))
        .accessibilityHint("Opens it to answer")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("jump.next")
    }
}

private struct JumpPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, pressed in pressed }
    }
}

/// The column's foot: the usage limit, a key to the lamps in words, and while the demo
/// plays, what the demo is.
struct ColumnFooter: View {
    @Environment(LightsStore.self) private var store
    let showLegend: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let note = store.macNote {
                Label {
                    Text(note)
                } icon: {
                    Image(systemName: "laptopcomputer")
                }
                .font(.system(.footnote, design: .rounded))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("footer.macNote")
            }
            if let line = store.allowance { usage(line) }
            key
            if store.isDemo {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    DemoBadge()
                    Text("Invented sessions on invented machines. Nothing here is real or uses the network. Settings turns it off.")
                        .font(.system(.footnote, design: .rounded))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("footer.demo")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func usage(_ line: AllowanceLine) -> some View {
        let resets = ShortSpan.label(seconds: line.resetsAt.timeIntervalSince(store.now))
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Session limit")
                    .font(.system(.footnote, design: .rounded).weight(.semibold))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text("\(line.percent)% used · resets in \(resets)")
                    .font(.system(.footnote, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.muted)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(Color(LightPalette.allowance(percent: line.percent)))
                        .frame(width: proxy.size.width * CGFloat(min(100, max(0, line.percent))) / 100)
                }
            }
            .frame(height: 5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Session limit \(line.percent) percent used, resets in \(resets)")
        .accessibilityIdentifier("strip.usage")
    }

    /// The six lamps with their words: colour is never the only way a state is said.
    private var key: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8, alignment: .leading)],
                      alignment: .leading, spacing: 8) {
                ForEach(LightStatus.legendOrder, id: \.self) { status in
                    HStack(spacing: 7) {
                        LampView(status: status, size: 10, calm: true)
                        Text(status.label)
                            .font(.system(.footnote, design: .rounded))
                            .foregroundStyle(Theme.muted)
                    }
                }
            }
            .accessibilityHidden(true)
            Button(action: showLegend) {
                Label(ActionName.legend.title, systemImage: "questionmark.circle")
                    .font(.system(.footnote, design: .rounded).weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: RowMetrics.minimumTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("footer.legend")
        }
    }
}

/// «Demo», always in view while the demo plays (L.O4).
struct DemoBadge: View {
    var body: some View {
        Text("Demo")
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Theme.accentSoft))
            .fixedSize()
            .accessibilityLabel("Demo: invented sessions")
            .accessibilityIdentifier("badge.demo")
    }
}

/// The legend: the six states, what each means for you and how many rows are in it
/// now; then every mark a row can carry, in words.
struct LegendSheet: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private let marks: [(String, String, String)] = [
        ("circle.dashed", "The ring beside a lamp", "How full that conversation's context is. Its letter is the model: O Opus, S Sonnet, H Haiku, F Fable, M Mythos, G GPT or Codex, n unknown. Dashed: nothing read yet. A long press on the row spells it out."),
        ("at", "@build", "The machine the session runs on, as the Mac writes it on a remote row."),
        ("clock.arrow.circlepath", "59m", "Minutes the prompt cache stays warm: answering before then is cheaper."),
        ("envelope.fill", "2", "Answers in this row you have not read yet."),
        ("exclamationmark.triangle.fill", "Conflict", "Another conversation is editing the same file."),
        ("pin.fill", "Focus", "The session you asked to be told about first."),
        ("number", "×2 · 2 ›", "Subagents at work; a project of several conversations, opened with a tap."),
        ("hourglass", "⌛ 18m", "Stuck on one tool for a quarter of an hour or more."),
    ]

    var body: some View {
        NavigationStack {
            List {
                Section("Lamps") {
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
                                .foregroundStyle(count == 0 ? Theme.muted : Theme.ink)
                        }
                        .accessibilityElement(children: .combine)
                        .listRowBackground(Theme.panel)
                    }
                }
                Section("Marks on a row") {
                    ForEach(marks, id: \.1) { symbol, title, meaning in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: symbol)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.muted)
                                .frame(width: 24, height: 22)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(title)
                                    .font(.system(.body, design: .rounded).weight(.semibold))
                                    .foregroundStyle(Theme.ink)
                                Text(meaning)
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .listRowBackground(Theme.panel)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.window)
            .navigationTitle(ActionName.legend.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.legend")
    }
}
