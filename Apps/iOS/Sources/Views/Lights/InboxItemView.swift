import LampBoardCore
import SwiftUI
import UIKit

/// An Inbox item's page on the phone, as the approved mock draws it (`detail()`
/// on the phone): the same words and buttons as the Mac's, from `ItemPage`. The
/// mock's phone has no Give to… and no Snooze…; they are kept here, because an
/// item must have a way forward on the phone too, and putting off was already
/// on it.
struct InboxItemView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.openURL) private var openURL
    let rowId: String
    /// The owner's conversation, opened on the Sessions tab.
    let open: (Destination) -> Void

    private enum Opened { case give, snooze, reply }
    @State private var opened: Opened?
    @State private var reply = ""
    @State private var copied = false
    @State private var day = Date().addingTimeInterval(7 * 86400)
    @FocusState private var replying: Bool

    private var row: RegistroInboxJSON.RowPayload? { store.inboxBoard.payload?.rows.first { $0.id == rowId } }

    var body: some View {
        ScrollView {
            if let row {
                content(row, ItemPage(row, now: store.clock(), device: .phone))
                    .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 40)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("This item is not in the Inbox any more.").font(.footnote).foregroundStyle(Theme.muted).padding(24)
            }
        }
        .background(Theme.window)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.panel, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .refreshable { await store.loadInbox(fresh: true) }
        .task { if let row { await store.seen(row) } }
        .accessibilityIdentifier("inbox.item")
    }

    @ViewBuilder private func content(_ row: RegistroInboxJSON.RowPayload, _ page: ItemPage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            (Text(page.kind.uppercased()).font(.system(size: 11, weight: .semibold)).foregroundColor(InboxInk.tone(page.tone))
                + Text("  " + page.place).font(.system(size: 11, weight: .medium)).foregroundColor(Theme.muted))
                .accessibilityIdentifier("inbox.item.kind")
            Text(page.title).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14).padding(.bottom, page.what.isEmpty ? 0 : 14)
                .accessibilityIdentifier("inbox.item.title")
            if !page.what.isEmpty { words(page.what, 13, Theme.ink).textSelection(.enabled) }
            ForEach(page.notes, id: \.self) { note($0) }
            ForEach(Array(page.blocks.enumerated()), id: \.offset) { _, block in self.block(block) }
            buttons(row, page)
            chosen(row, page)
            state(row, page)
            if let closed = page.closed {
                Label(closed, systemImage: "checkmark").font(.system(size: 12)).foregroundStyle(InboxInk.green).padding(.top, 20)
                    .accessibilityIdentifier("inbox.item.closed")
            }
            if !page.timeline.isEmpty {
                heading("Timeline")
                timeline(page.timeline)
            }
            provenance(page)
        }
    }

    // MARK: - What it says

    private func words(_ text: String, _ size: CGFloat, _ color: Color) -> some View {
        Text(text).font(.system(size: size)).foregroundStyle(color).mockLine(size).fixedSize(horizontal: false, vertical: true)
    }

    private func note(_ text: String) -> some View { words(text, 12, Theme.muted).padding(.top, 8) }

    private func heading(_ title: String) -> some View {
        Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.66).foregroundStyle(InboxInk.faint)
            .padding(.top, 16).padding(.bottom, 6)
    }

    private func box<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9).fill(Theme.panel))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(InboxInk.line2, lineWidth: 1))
    }

    @ViewBuilder private func block(_ block: ItemPage.Block) -> some View {
        if let title = block.heading { heading(title) }
        switch block.body {
        case .live(let last, let next, let note, let good):
            box {
                (Text("Last check ") + Text(last).fontWeight(.semibold) + Text("   Next: \(next)")).font(.system(size: 13)).foregroundStyle(Theme.ink).mockLine(13)
                words(note, 12, good ? InboxInk.green : Theme.muted).padding(.top, 8)
            }
        case .boxed(let text, let strong):
            box { (Text(strong ?? "").fontWeight(.semibold) + Text(text)).font(.system(size: 13)).foregroundStyle(Theme.ink).mockLine(13)
                .fixedSize(horizontal: false, vertical: true) }
        case .act(let act, let deadline):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    cls(act.kind, 11)
                    words(deadline.map { "at \(ItemWords(now: store.clock()).when($0))" } ?? "no deadline", 12, Theme.muted)
                    Spacer(minLength: 6)
                    Text(act.hash).font(.system(size: 11, design: .monospaced)).foregroundStyle(InboxInk.faint)
                }
                ForEach(Array(act.parts.enumerated()), id: \.offset) { _, part in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        cls(part.kind, 10)
                        Text(part.text).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(InboxInk.soft)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                ForEach(act.preconditions, id: \.self) { words("checked first: \($0)", 11.5, Theme.muted) }
                words("Class by rule, from the act type" + (act.parts.count > 1 ? "; a bundle takes its worst part." : "."), 12, Theme.muted)
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line, lineWidth: 1)).padding(.top, 8)
        case .words(let text):
            words(text, 12.5, InboxInk.soft)
        case .command(let command):
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(command).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(InboxInk.command).fixedSize().textSelection(.enabled)
                }
                Button {
                    UIPasteboard.general.string = command
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "square.on.square")
                }
                .buttonStyle(InboxPageButtonStyle(style: .plain)).accessibilityIdentifier("inbox.item.copy")
            }
            .padding(.leading, 9).padding(.trailing, 4).padding(.vertical, 4)
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.line, lineWidth: 1))
        case .proposal(let proposal, let account):
            box {
                (Text(proposal.name).fontWeight(.semibold) + Text(" · \(proposal.agent) · \(TeamChange.tokens(proposal.estimated ?? proposal.tokens)) tokens a week"
                    + (proposal.reportsTo.map { " · reports to \($0)" } ?? "") + " · account \(account), from the project"))
                    .font(.system(size: 13)).foregroundStyle(Theme.ink).mockLine(13).fixedSize(horizontal: false, vertical: true)
                if proposal.why != row?.detail { words(proposal.why, 12, Theme.muted).padding(.top, 8) }
            }
        }
    }

    private func cls(_ kind: String, _ size: CGFloat) -> some View {
        let color: Color = kind == ActClass.reversible.label ? InboxInk.green : kind == ActClass.outward.label ? InboxInk.amber
            : kind == ActClass.destructive.label || kind == ActClass.crossAccount.label ? InboxInk.red : InboxInk.soft
        return Text(kind).font(.system(size: size, weight: .semibold)).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.14)))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(color.opacity(0.35), lineWidth: 1))
    }

    private func timeline(_ lines: [ItemLine]) -> some View {
        let form = ItemWords(now: store.clock())
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(line.tone == "bad" ? InboxInk.redDot : line.tone == "good" ? InboxInk.greenDot : InboxInk.line2)
                        .frame(width: 7, height: 7)
                    (Text(form.when(line.at)).fontWeight(.medium).foregroundColor(InboxInk.soft)
                        + Text("  " + line.text + (line.until.map { " \(form.when($0))" } ?? "")).foregroundColor(Theme.muted))
                        .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        // The line its dots are on.
        .background(alignment: .leading) { Rectangle().fill(InboxInk.line2).frame(width: 1).padding(.leading, 3) }
        .accessibilityIdentifier("inbox.item.timeline")
    }

    private func provenance(_ page: ItemPage) -> some View {
        InboxFlow(spacing: 8, lineSpacing: 4) {
            Text(page.provenance.joined(separator: " · ")).font(.system(size: 11.5)).foregroundStyle(InboxInk.faint)
                .fixedSize(horizontal: false, vertical: true)
            if let session = page.session, reachable(session) {
                Button(session.title) { press(session, nil) }.font(.system(size: 11.5)).foregroundStyle(Theme.accent)
                    .accessibilityIdentifier("inbox.item.session")
            }
        }
        .padding(.top, 18)
    }

    // MARK: - The buttons

    /// «Open session» only for a conversation this phone has a row for.
    private func reachable(_ action: ItemPage.Action) -> Bool {
        if case .open(let id) = action.kind { return store.session(id) != nil }
        if case .resume = action.kind { return store.itemTarget(rowId).flatMap { store.actions(forSource: $0.source.id) } != nil }
        return true
    }

    @ViewBuilder private func buttons(_ row: RegistroInboxJSON.RowPayload, _ page: ItemPage) -> some View {
        let takes = store.takesActions(onItem: row.id)
        let shown = page.actions.filter { reachable($0) && (takes || !sends($0)) }
        if !shown.isEmpty {
            InboxFlow(spacing: 6, lineSpacing: 6) {
                ForEach(shown) { action in
                    Button(action.title + (action.small.map { " (\($0))" } ?? "")) { press(action, row) }
                        .buttonStyle(InboxPageButtonStyle(style: action.style))
                        .accessibilityIdentifier("inbox.item.\(action.id)")
                }
            }
            .disabled(store.inboxBoard.state(row.id) == .sending)
            .padding(.top, 16)
        }
        if !takes, row.section != "history" {
            note("This machine takes answers only with its action key paired.")
        }
    }

    private func sends(_ action: ItemPage.Action) -> Bool {
        switch action.kind {
        case .link, .open: return false
        default: return true
        }
    }

    private func press(_ action: ItemPage.Action, _ row: RegistroInboxJSON.RowPayload?) {
        switch action.kind {
        case .link(let url): openURL(url)
        case .open(let id): if let session = store.session(id) { open(store.destination(for: session)) }
        case .resume(let session, let folder): resume(session, folder)
        case .give: opened = opened == .give ? nil : .give
        case .snooze: opened = opened == .snooze ? nil : .snooze
        case .reply:
            opened = opened == .reply ? nil : .reply
            replying = opened == .reply
        case .option(let id):
            guard let row, let button = InboxButton.buttons(for: row).first(where: { $0.option == id }) else { return }
            Task { await store.press(button, on: row) }
        case .did: send(.did, row)
        case .done: send(.done, row)
        case .undo: send(.undo, row)
        case .clear: send(.clear, row)
        case .acceptUnverified: send(.acceptUnverified, row)
        case .split: send(.split, row)
        case .run: send(.run, row)
        }
    }

    private func send(_ verb: RegistroAction.Verb, _ row: RegistroInboxJSON.RowPayload?, text: String? = nil, until: Date? = nil, to: String? = nil) {
        guard let row else { return }
        opened = nil
        Task {
            let went = await store.act(verb, on: row, text: text, until: until, to: to)
            // Kept when it did not go: the person's words are not lost to a link down.
            if went, verb == .answer { reply = "" } else if !went, verb == .answer { opened = .reply }
        }
    }

    private func resume(_ session: String, _ folder: String) {
        guard let source = store.itemTarget(rowId)?.source.id, let actions = store.actions(forSource: source) else { return }
        Task {
            let started = await store.perform("Resuming on \(actions.machineName)…", title: "Resume") {
                try await actions.start(folder: folder, name: nil, start: .resume(sessionId: session, permissions: actions.startMode))
            }
            guard let tmux = started else { return }
            open(.live(LiveTerminal(sourceId: source, kind: .tmux(tmux), title: (folder as NSString).lastPathComponent, sessionId: session)))
        }
    }

    @ViewBuilder private func chosen(_ row: RegistroInboxJSON.RowPayload, _ page: ItemPage) -> some View {
        switch opened {
        case .give?:
            heading("Give to an agent")
            InboxFlow(spacing: 6, lineSpacing: 6) {
                ForEach(page.give, id: \.id) { target in
                    Button(target.name + (target.live ? "" : " (when it next runs)")) { send(.give, row, to: target.id) }
                        .buttonStyle(InboxPageButtonStyle(style: .plain)).accessibilityIdentifier("inbox.item.give.\(target.name)")
                }
            }
        case .snooze?:
            heading("Snooze until")
            InboxFlow(spacing: 6, lineSpacing: 6) {
                ForEach(ItemPage.snoozes(now: store.clock()), id: \.title) { choice in
                    Button(choice.title) { send(.snooze, row, until: choice.until) }.buttonStyle(InboxPageButtonStyle(style: .plain))
                }
            }
            HStack {
                DatePicker("or", selection: $day, in: Date()..., displayedComponents: .date).font(.system(size: 12)).foregroundStyle(InboxInk.faint)
                Button("Snooze to that date") { send(.snooze, row, until: ItemPage.snooze(day: day, now: store.clock())) }
                    .font(.system(size: 12)).foregroundStyle(Theme.accent)
            }
            .padding(.top, 6)
        case .reply?:
            HStack(spacing: 6) {
                TextField(page.replyHint, text: $reply, axis: .vertical).focused($replying).font(.system(size: 14))
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(InboxInk.line2, lineWidth: 1))
                    .accessibilityIdentifier("inbox.item.replyField")
                Button("Send") { send(.answer, row, text: reply.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    .buttonStyle(InboxPageButtonStyle(style: .primary))
                    .disabled(reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("inbox.item.send")
            }
            .padding(.top, 8)
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder private func state(_ row: RegistroInboxJSON.RowPayload, _ page: ItemPage) -> some View {
        switch store.inboxBoard.state(row.id) {
        case .sending?: note("Sending…")
        case .taken(let text)?: note(text)
        case .failed(let why)?:
            words(why, 12, .red).padding(.top, 8).accessibilityIdentifier("inbox.item.failed")
        case nil:
            if let status = page.status { note(status).accessibilityIdentifier("inbox.item.status") }
        }
    }
}

extension View {
    /// The mock's line of 1.4 times the size.
    func mockLine(_ size: CGFloat) -> some View { lineSpacing(size * 0.2).padding(.vertical, size * 0.1) }
}

/// The mock's inks for the Inbox's page.
enum InboxInk {
    private static func hex(_ value: UInt32) -> Color {
        Color(.sRGB, red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
    static let red = hex(0xF7C2BB), amber = hex(0xF3D59B), green = hex(0xA6DDB9), soft = hex(0xC9D1D7), faint = hex(0x6E7A84)
    static let line2 = hex(0x3A434B), command = hex(0xCFE2F4), redDot = hex(0xEF7466), greenDot = hex(0x5CC082), amberDot = hex(0xE9B04A)
    static let primaryFill = hex(0x22364A), primaryLine = hex(0x33526F)

    static func tone(_ tone: ItemPage.Tone) -> Color {
        switch tone {
        case .broken: return red
        case .needs: return amber
        case .back: return green
        case .fyi: return Theme.muted
        }
    }
}

/// The mock's `.btn` for a thumb: primary, plain, ghost.
struct InboxPageButtonStyle: ButtonStyle {
    let style: ItemPage.Action.Style
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13)).lineLimit(2).multilineTextAlignment(.leading)
            .foregroundStyle(style == .primary ? InboxInk.command : style == .ghost ? Theme.muted : Theme.ink)
            .padding(.horizontal, 11).frame(minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 7).fill(style == .primary ? InboxInk.primaryFill : style == .ghost ? Color.clear : Theme.soft))
            .overlay(RoundedRectangle(cornerRadius: 7)
                .strokeBorder(style == .primary ? InboxInk.primaryLine : style == .ghost ? Color.clear : InboxInk.line2, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : enabled ? 1 : 0.45)
            .padding(.vertical, 4).contentShape(Rectangle())
    }
}
