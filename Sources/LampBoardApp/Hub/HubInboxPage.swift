import AppKit
import LampBoardCore
import SwiftUI

/// An item's page, as the approved mock draws it (`detail()`): what it is, what
/// happens if nothing is done, why it is the person's, the step, the buttons,
/// how it came here. What it says and offers is `ItemPage`'s.
struct HubInboxPage: View {
    @ObservedObject var feed: HubInboxFeed
    let row: RegistroInboxJSON.RowPayload
    let page: ItemPage

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(page.kind.uppercased()).tracking(0.66).css(11, .semibold).foregroundStyle(tone)
                Text(page.place).css(11, .medium).foregroundStyle(HubPalette.muted)
            }
            .accessibilityIdentifier("hub.inbox.item.kind")
            Text(page.title).tracking(-0.18).css(18, .bold, lines: nil).foregroundStyle(HubPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: MockMeasure.ch(52, 18, .bold), alignment: .leading)
                // With nothing under it, its margin folds into the next one's.
                .padding(.top, 6).padding(.bottom, page.what.isEmpty ? 0 : 6)
                .accessibilityIdentifier("hub.inbox.item.title")
            if !page.what.isEmpty {
                Text(page.what).css(13, lines: nil).foregroundStyle(HubPalette.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: MockMeasure.ch(66, 13), alignment: .leading)
                    .textSelection(.enabled)
            }
            ForEach(page.notes, id: \.self) { note($0) }
            ForEach(Array(page.blocks.enumerated()), id: \.offset) { _, block in self.block(block) }
            if !page.actions.isEmpty {
                MockFlow(spacing: 6) { ForEach(page.actions) { button($0) } }.padding(.top, 16)
            }
            opened
            if let status = page.status { note(status) }
            if let sent = feed.sent { note(sent).accessibilityIdentifier("hub.inbox.sent") }
            if let closed = page.closed {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    MockCheck()
                    Text(closed).css(12, lines: nil).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(HubPalette.greenInk).padding(.top, 16)
            }
            if !page.timeline.isEmpty {
                heading("Timeline")
                HubInboxTimeline(lines: page.timeline)
            }
            provenance
        }
        .padding(EdgeInsets(top: 18, leading: 24, bottom: 24, trailing: 24))
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var tone: Color {
        switch page.tone {
        case .broken: return HubInboxText.redInk
        case .needs: return HubPalette.amberInk
        case .back: return HubPalette.greenInk
        case .fyi: return HubPalette.muted
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).css(12, lines: nil).foregroundStyle(HubPalette.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
    }

    private func heading(_ title: String) -> some View {
        Text(title.uppercased()).tracking(0.66).css(11, .semibold).foregroundStyle(HubPalette.faint).padding(.top, 16).padding(.bottom, 6)
    }

    // MARK: - The blocks

    @ViewBuilder private func block(_ block: ItemPage.Block) -> some View {
        if let title = block.heading { heading(title) }
        switch block.body {
        case .live(let last, let next, let note, let good):
            HubInboxBox {
                MockFlow(spacing: 10) {
                    (Text("Last check ") + Text(last).fontWeight(.semibold)).css(13, lines: nil).monospacedDigit()
                    Text("Next: \(next)").css(13, lines: nil)
                }
                .foregroundStyle(HubPalette.ink)
                Text(note).css(12, lines: nil).foregroundStyle(good ? HubPalette.greenInk : HubPalette.muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            }
        case .boxed(let text, let strong):
            HubInboxBox {
                (Text(strong ?? "").fontWeight(.semibold) + Text(text)).css(13, lines: nil).foregroundStyle(HubPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .act(let act, let deadline):
            HubInboxAct(act: act, deadline: deadline, outcome: row.facts?.outcome)
        case .words(let text):
            Text(text).css(12.5, lines: nil).foregroundStyle(HubPalette.inkSoft).fixedSize(horizontal: false, vertical: true)
        case .command(let command):
            HubInboxCommand(command: command, copied: feed.copied) { feed.copy(command) }
        case .proposal(let proposal, let account):
            HubInboxBox {
                (Text(proposal.name).fontWeight(.semibold) + Text(proposalLine(proposal, account))).css(13, lines: nil)
                    .foregroundStyle(HubPalette.ink).fixedSize(horizontal: false, vertical: true)
                if proposal.why != page.what {
                    Text(proposal.why).css(12, lines: nil).foregroundStyle(HubPalette.muted).fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                }
            }
        }
    }

    private func proposalLine(_ proposal: ItemFacts.Proposal, _ account: String) -> String {
        var parts = [proposal.agent, "\(TeamChange.tokens(proposal.estimated ?? proposal.tokens)) tokens a week"]
        if let boss = proposal.reportsTo { parts.append("reports to \(boss)") }
        parts.append("account \(account), from the project")
        return " · " + parts.joined(separator: " · ")
    }

    // MARK: - The buttons

    private func button(_ action: ItemPage.Action) -> some View {
        Button { feed.press(action) } label: {
            HStack(spacing: 6) {
                if let key = action.key { MockKbd(key, height: MockKbd.block) }
                if action.kind == .undo { MockUndo() }
                Text(action.title)
                if let small = action.small {
                    Text(small).font(.system(size: 10, weight: .medium)).padding(.leading, 4)
                        .foregroundStyle(action.style == .primary ? Color(hub: 0xCFE2F4).opacity(0.75) : HubPalette.muted)
                }
            }
        }
        .buttonStyle(MockButtonStyle(kind: action.style == .primary ? .primary : action.style == .ghost ? .ghost : .plain,
                                     box: action.key == nil ? nil : MockKbd.block))
        .accessibilityIdentifier("hub.inbox.action.\(action.id)")
        .accessibilityLabel(action.title + (action.small.map { ", \($0)" } ?? ""))
    }

    @ViewBuilder private var opened: some View {
        switch feed.opened {
        case .give?:
            heading("Give to an agent")
            MockFlow(spacing: 6) {
                ForEach(page.give, id: \.id) { target in
                    Button { feed.give(target) } label: {
                        HStack(spacing: 6) {
                            Text(target.name)
                            if !target.live { Text("when it next runs").font(.system(size: 10, weight: .medium)).foregroundStyle(HubPalette.muted) }
                        }
                    }
                    .buttonStyle(MockButtonStyle())
                    .accessibilityIdentifier("hub.inbox.give.\(target.name)")
                }
            }
        case .snooze?:
            heading("Snooze until")
            MockFlow(spacing: 6) {
                ForEach(ItemPage.snoozes(now: Date()), id: \.title) { choice in
                    Button(choice.title) { feed.snooze(until: choice.until) }.buttonStyle(MockButtonStyle())
                        .accessibilityIdentifier("hub.inbox.snooze.\(choice.title)")
                }
                HStack(spacing: 4) {
                    Text("or").css(11.5).foregroundStyle(HubPalette.faint)
                    DatePicker("", selection: $feed.snoozeDay, in: Date()..., displayedComponents: .date)
                        .datePickerStyle(.compact).labelsHidden().controlSize(.small)
                    Button("Snooze to that date") { feed.snooze(until: ItemPage.snooze(day: feed.snoozeDay, now: Date())) }
                        .buttonStyle(MockLinkStyle(size: 11.5, weight: .regular))
                }
            }
        case .reply?:
            HubInboxReply(feed: feed, hint: page.replyHint)
        case nil:
            EmptyView()
        }
    }

    private var provenance: some View {
        MockFlow(spacing: 10, lineSpacing: 4) {
            ForEach(Array(page.provenance.enumerated()), id: \.offset) { index, part in
                if index > 0, index < page.provenance.count - (row.count > 1 ? 1 : 0) || !part.hasSuffix("×") { Text("·").css(11.5) }
                Text(part.hasSuffix("×") ? "· \(part)" : part).css(11.5)
            }
            if let session = page.session {
                Button(session.title) { feed.press(session) }.buttonStyle(MockLinkStyle(size: 11.5, weight: .regular)).padding(.leading, 6)
                    .accessibilityIdentifier("hub.inbox.session")
            }
        }
        .foregroundStyle(HubPalette.faint).padding(.top, 18)
    }
}

/// The mock's `.ifnothing` box.
struct HubInboxBox<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .padding(.horizontal, 13).padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9).fill(HubPalette.panel))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(HubPalette.line2, lineWidth: 1))
    }
}

/// The mock's `.actbox`: the class by rule, when, the hash, each part with its
/// own class, what is checked before it runs.
struct HubInboxAct: View {
    let act: ItemFacts.Act
    let deadline: Date?
    let outcome: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HubInboxClass(kind: act.kind, small: false)
                Text(outcome == nil ? deadline.map { "at \(ItemWords(now: Date()).when($0))" } ?? "no deadline" : "no deadline")
                    .css(12).monospacedDigit().foregroundStyle(HubPalette.muted)
                Spacer(minLength: 8)
                Text(act.hash).font(.system(size: 11, design: .monospaced)).foregroundStyle(HubPalette.faint)
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(act.parts.enumerated()), id: \.offset) { _, part in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        HubInboxClass(kind: part.kind, small: true)
                        Text(part.text).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(HubPalette.inkSoft)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.leading, 18)
            if !act.preconditions.isEmpty {
                MockFlow(spacing: 12, lineSpacing: 4) {
                    // Not a tick: they are checked when it runs, not now.
                    ForEach(act.preconditions, id: \.self) { Text("checked first: \($0)").css(11.5).foregroundStyle(HubPalette.muted) }
                }
            }
            Text("Class by rule, from the act type" + (act.parts.count > 1 ? "; a bundle takes its worst part." : "."))
                .css(12, lines: nil).foregroundStyle(HubPalette.muted).padding(.top, 8)
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(HubPalette.window))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(HubPalette.line, lineWidth: 1))
        .padding(.top, 8)
    }
}

/// The mock's `.cls`: a class in its colour.
struct HubInboxClass: View {
    let kind: String
    let small: Bool
    var body: some View {
        let (ink, fill, line) = colors
        Text(kind).css(small ? 10 : 11, .semibold).foregroundStyle(ink)
            .padding(.horizontal, small ? 6 : 7).padding(.vertical, small ? 1 : 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(line, lineWidth: 1))
            .fixedSize()
    }

    private var colors: (Color, Color, Color) {
        switch kind {
        case ActClass.reversible.label: return (HubPalette.greenInk, Color(hub: 0x1C3326), Color(hub: 0x2B5038))
        case ActClass.outward.label: return (HubPalette.amberInk, HubPalette.amberSoft, Color(hub: 0x5B4423))
        case ActClass.destructive.label, ActClass.crossAccount.label: return (HubInboxText.redInk, Color(hub: 0x3A2224), Color(hub: 0x5A3034))
        default: return (HubPalette.inkSoft, .clear, HubPalette.line2)
        }
    }
}

/// The mock's `.cmd`: the step, whole, and its Copy.
struct HubInboxCommand: View {
    let command: String
    let copied: Bool
    let copy: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                Text(command).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Color(hub: 0xCFE2F4)).textSelection(.enabled)
                    .fixedSize()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: copy) {
                HStack(spacing: 6) {
                    if copied { MockCheck() } else { MockCopy() }
                    Text(copied ? "Copied" : "Copy")
                }
            }
            .buttonStyle(MockButtonStyle())
            .accessibilityIdentifier("hub.inbox.copy")
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 7).fill(HubPalette.window))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(HubPalette.line, lineWidth: 1))
    }
}

/// The mock's `.reply`: the words, and Send.
struct HubInboxReply: View {
    @ObservedObject var feed: HubInboxFeed
    let hint: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            TextField("", text: $feed.reply, prompt: Text(hint))
                .textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(HubPalette.ink)
                .focused($focused)
                .padding(.horizontal, 10).frame(height: 33.25)
                .background(RoundedRectangle(cornerRadius: 7).fill(HubPalette.window))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(HubPalette.line2, lineWidth: 1))
                .onSubmit { feed.sendReply() }
                .accessibilityIdentifier("hub.inbox.reply")
            Button("Send") { feed.sendReply() }.buttonStyle(MockButtonStyle(kind: .primary, box: 19.25))
        }
        .frame(maxWidth: 560)
        .padding(.top, 8)
        .onAppear { focused = true }
    }
}

/// The mock's `.timeline`: a line, its dots, red or green where it was news.
struct HubInboxTimeline: View {
    let lines: [ItemLine]
    var body: some View {
        let words = ItemWords(now: Date())
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top, spacing: 6) {
                    Text(words.when(line.at)).css(12, .medium).monospacedDigit().foregroundStyle(HubPalette.inkSoft)
                    Text(line.text + (line.until.map { " \(words.when($0))" } ?? "")).css(12, lines: nil).foregroundStyle(HubPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 3)
                .overlay(alignment: .topLeading) {
                    Circle().fill(line.tone == "bad" ? HubPalette.red : line.tone == "good" ? HubPalette.green : HubPalette.line2)
                        .frame(width: 7, height: 7).offset(x: -18, y: 8)
                }
            }
        }
        .padding(.leading, 15)
        .overlay(alignment: .leading) { Rectangle().fill(HubPalette.line2).frame(width: 1).offset(x: 0) }
        .padding(.leading, 4)
    }
}

/// Buttons and words side by side, wrapping onto the next line.
struct MockFlow: SwiftUI.Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat?

    private struct Line { var items: [(index: Int, size: CGSize)] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func lines(_ subviews: LayoutSubviews, _ width: CGFloat) -> [Line] {
        var out: [Line] = [], line = Line()
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            if size.width > width { size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if !line.items.isEmpty, line.width + spacing + size.width > width + 0.5 { out.append(line); line = Line() }
            line.width += (line.items.isEmpty ? 0 : spacing) + size.width
            line.height = max(line.height, size.height)
            line.items.append((index, size))
        }
        return line.items.isEmpty ? out : out + [line]
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
        let all = lines(subviews, proposal.width ?? .infinity)
        let gap = lineSpacing ?? spacing
        return CGSize(width: all.map(\.width).max() ?? 0, height: all.map(\.height).reduce(0, +) + gap * CGFloat(max(all.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(subviews, bounds.width) {
            var x = bounds.minX
            for item in line.items {
                subviews[item.index].place(at: CGPoint(x: x, y: y + (line.height - item.size.height) / 2), proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += line.height + (lineSpacing ?? spacing)
        }
    }
}

/// The browser's `ch`: the width of «0», the mock's line lengths.
@MainActor
enum MockMeasure {
    static func ch(_ count: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> CGFloat {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return count * ("0" as NSString).size(withAttributes: [.font: font]).width
    }
}

/// The mock's copy, check and undo icons, 14 points.
struct MockCopy: View {
    var body: some View {
        MockIcon { p in
            p.addRoundedRect(in: CGRect(x: 5, y: 5, width: 8, height: 8), cornerSize: CGSize(width: 1.5, height: 1.5))
            p.move(to: CGPoint(x: 3, y: 10.5)); p.addLine(to: CGPoint(x: 3, y: 4))
            p.addQuadCurve(to: CGPoint(x: 4, y: 3), control: CGPoint(x: 3, y: 3)); p.addLine(to: CGPoint(x: 10.5, y: 3))
        }
    }
}

struct MockCheck: View {
    var body: some View {
        MockIcon { p in p.move(to: CGPoint(x: 3, y: 8.5)); p.addLine(to: CGPoint(x: 6, y: 11.5)); p.addLine(to: CGPoint(x: 13, y: 4.5)) }
    }
}

struct MockUndo: View {
    var body: some View {
        MockIcon { p in
            p.move(to: CGPoint(x: 5, y: 4)); p.addLine(to: CGPoint(x: 2, y: 7)); p.addLine(to: CGPoint(x: 5, y: 10))
            p.move(to: CGPoint(x: 2.5, y: 7)); p.addLine(to: CGPoint(x: 10, y: 7))
            p.addArc(center: CGPoint(x: 10, y: 10.5), radius: 3.5, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
            p.addLine(to: CGPoint(x: 7, y: 14))
        }
    }
}

struct MockIcon: View {
    let draw: (inout Path) -> Void
    var body: some View {
        Path { draw(&$0) }
            .applying(CGAffineTransform(scaleX: 14 / 16, y: 14 / 16))
            .stroke(style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
            .frame(width: 14, height: 14)
    }
}
