import LampBoardCore
import SwiftUI
import UIKit

/// One item as a conversation, as the approved mock's phone draws it: what it asks,
/// where the person's words are, the thread, and the field that is always open.
/// What it says and offers is the Core's `InboxItem`.
struct InboxItemView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.openURL) private var openURL
    let id: String
    @Bindable var router: SceneRouter
    let wide: Bool
    /// The item's conversation, opened on the Sessions tab.
    let open: (Destination) -> Void

    /// A sheet opened under the buttons.
    enum Opened { case give, snooze, more, join }
    @State private var opened: Opened?
    @State private var copied: Int?
    @State private var details = false
    @State private var starting = false
    /// The question as it was when the page was opened: what is known to have been read.
    @State private var looked = false

    private var desk: InboxDesk { store.inboxDesk }
    /// The mock's `max-width` of what is in a wide page.
    static let widest: CGFloat = 620

    var body: some View {
        let row = desk.find(id)
        VStack(alignment: .leading, spacing: 0) {
            header(row)
            Rectangle().fill(InboxInk.line).frame(height: 1)
            if let row {
                page(row, desk.item(row))
            } else {
                Group {
                    if desk.loadedOnce { Text("This item is not in the Inbox any more.").ink(13).foregroundStyle(InboxInk.muted).accessibilityIdentifier("inbox.item.gone") }
                    else { ProgressView() }
                }
                .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .background(InboxInk.window.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .background(wide ? nil : InboxSwipeBack())
        .sheet(isPresented: $starting) {
            NewSessionView(sourceId: InboxDesk.split(id)?.source, folder: row?.facts?.route?.folder ?? row?.facts?.session?.folder) { destination in
                starting = false
                open(destination)
            }
            .preferredColorScheme(.dark)
        }
        .onAppear { desk.shown[id, default: 0] += 1; look(row) }
        .onDisappear { desk.shown[id] = max(0, (desk.shown[id] ?? 1) - 1); if desk.shown[id] == 0 { desk.clearSaid(id) } }
        .onChange(of: row?.replyId) { _, _ in look(desk.find(id)) }
        .onChange(of: row == nil) { _, _ in look(desk.find(id)) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inbox.item")
    }

    private func look(_ row: RegistroInboxJSON.RowPayload?) {
        guard let row, !looked || desk.isFresh(row) else { return }
        looked = true
        desk.look(row)
    }

    // MARK: - The header

    private func header(_ row: RegistroInboxJSON.RowPayload?) -> some View {
        let item = row.map(desk.item)
        return HStack(spacing: 8) {
            if wide {
                if let item {
                    let who = item.who
                    HStack(spacing: 7) {
                        if who.conversation { InboxLamp(status: lamp(item.row)) }
                        Text(who.name).inkLine(12.5, .semibold).foregroundStyle(InboxInk.ink).layoutPriority(1)
                        if !who.sub.isEmpty { Text(who.sub).inkLine(12.5).foregroundStyle(InboxInk.muted) }
                    }
                    .accessibilityElement(children: .combine).accessibilityIdentifier("inbox.item.who")
                }
            } else {
                Button { router.inbox.chosen = nil } label: {
                    HStack(spacing: 2) {
                        InboxIconView(.chevron).rotationEffect(.degrees(180))
                        Text("Inbox").inkLine(14)
                    }
                    .foregroundStyle(InboxInk.accent).padding(.vertical, 8).padding(.horizontal, 4)
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Back to Inbox").accessibilityIdentifier("inbox.item.back")
            }
            Spacer(minLength: 8)
            if let row, let button = item?.conversation {
                let words = wide && button.act == .conversation ? "Open conversation" : button.title
                Button { press(button, row) } label: {
                    // Its icon alone where the word has no line of its own.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            InboxIconView(.terminal)
                            Text(words).lineLimit(1).fixedSize()
                        }
                        InboxIconView(.terminal)
                    }
                }
                .accessibilityLabel(words)
                .buttonStyle(InboxButtonStyle()).accessibilityIdentifier("inbox.item.conversation")
            }
        }
        .padding(.horizontal, wide ? 22 : 12).padding(.vertical, wide ? 7 : 3)
        .frame(minHeight: wide ? 52 : 50)
    }

    /// Its conversation's lamp: the row's own, else whether its machine says it runs.
    private func lamp(_ row: RegistroInboxJSON.RowPayload) -> SessionStatus? {
        guard let session = row.facts?.session else { return row.facts?.route?.kind == .live ? .idle : nil }
        return store.session(session.id)?.status ?? (session.live ? .idle : nil)
    }

    // MARK: - The page

    @ViewBuilder private func page(_ row: RegistroInboxJSON.RowPayload, _ item: InboxItem) -> some View {
        let side: CGFloat = wide ? 22 : 16
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) { content(row, item) }
                .frame(maxWidth: Self.widest, alignment: .leading)
                .padding(EdgeInsets(top: wide ? 18 : 14, leading: side, bottom: 20, trailing: side))
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await store.loadInbox(fresh: true) }
        .accessibilityIdentifier("inbox.item.scroll")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            InboxComposer(id: id, row: row, item: item, takes: desk.takes(id), wide: wide) { press($0, row) }
        }
        .inboxDrop(takes: item.takesFiles && desk.takes(id)) { desk.attach($0, to: id) }
    }

    @ViewBuilder private func content(_ row: RegistroInboxJSON.RowPayload, _ item: InboxItem) -> some View {
        chips(item)
        InboxBalanced {
            Text(item.title).tracking(wide ? -0.3 : -0.285).ink(wide ? 20 : 19, .bold, line: 1.25).foregroundStyle(InboxInk.ink).textSelection(.enabled)
        }
        .accessibilityAddTraits(.isHeader).accessibilityIdentifier("inbox.item.title")
        if !item.say.isEmpty {
            Text(item.say).ink(14, line: 1.5).foregroundStyle(InboxInk.ink2).textSelection(.enabled).padding(.top, 6).accessibilityIdentifier("inbox.item.say")
        }
        if let leave = item.leave {
            (Text("If you leave it:").fontWeight(.semibold).foregroundColor(InboxInk.ink2) + Text(" " + leave)).ink(13)
                .foregroundStyle(InboxInk.muted).padding(.top, 10).accessibilityIdentifier("inbox.item.leave")
        }
        if let act = item.act { InboxAct(act: act.act, deadline: act.deadline, now: store.inboxClock()) }
        if let proposal = item.proposal { role(proposal, item) }
        ForEach(item.notes, id: \.self) { Text($0).ink(13).foregroundStyle(InboxInk.muted).padding(.top, 10) }
        ForEach(Array(boxes(item).enumerated()), id: \.offset) { _, box in
            InboxTripBoxView(box: box, disabled: desk.busy[id] != nil) { press($0, row) }
        }
        if desk.takes(id) {
            InboxAsk(id: id, row: row, item: item, opened: $opened, copied: copied) { press($0, row) }
        } else {
            // Read only: what it asks is there, and why nothing can be pressed.
            InboxAskRead(item: item, copied: copied) { press($0, row) }
        }
        InboxHolds(holding: desk.list(router.inbox).holding(row), comes: InboxList.comesLines(row), said: InboxList.machineSaid(row))
        if desk.busy[id] != nil, !desk.checking.contains(id) {
            Text("Sending…").ink(12.5).foregroundStyle(InboxInk.muted).padding(.top, 10).accessibilityIdentifier("inbox.item.busy")
        }
        if let said = desk.said[id] {
            Text(said.text).ink(12.5).foregroundStyle(said.bad ? InboxInk.redInk : InboxInk.muted).padding(.top, 10)
                .accessibilityIdentifier("inbox.item.said")
        }
        InboxThread(id: id, item: item) { press($0, row) }
        InboxDetailsView(item: item, open: $details)
    }

    /// Where the words are: worked out again at each beat while its seconds run.
    private func boxes(_ item: InboxItem) -> [InboxTripBox] {
        guard item.here.local?.stage == .held else { return item.boxes }
        _ = desk.beatAt
        return desk.item(item.row).boxes
    }

    private func chips(_ item: InboxItem) -> some View {
        InboxFlow(spacing: 6, lineSpacing: 4) {
            let kind = item.kind
            Text(kind.text).ink(11.5, .semibold).foregroundStyle(Self.ink(kind.tone))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5).fill(Self.fill(kind.tone)))
                .accessibilityIdentifier("inbox.item.kind")
            ForEach(Self.words(item, wide: wide), id: \.self) { Text($0).ink(12).foregroundStyle(InboxInk.muted) }
        }
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine).accessibilityIdentifier("inbox.item.chips")
    }

    /// The quiet words beside the kind: on the phone, who it is with goes before the age.
    static func words(_ item: InboxItem, wide: Bool) -> [String] {
        var chips = item.chips
        guard !wide, item.who.conversation else { return chips }
        chips.insert(item.who.name, at: max(0, chips.count - (item.view == .done ? 0 : 1)))
        return chips
    }

    static func ink(_ tone: String) -> Color {
        switch tone {
        case "decide": return InboxInk.accentInk
        case "do": return InboxInk.amberInk
        case "know": return InboxInk.redInk
        default: return InboxInk.greenInk
        }
    }

    static func fill(_ tone: String) -> Color {
        switch tone {
        case "decide": return InboxInk.accentSoft
        case "do": return InboxInk.amberSoft
        case "know": return InboxInk.redSoft
        default: return InboxInk.greenSoft
        }
    }

    private func role(_ proposal: ItemFacts.Proposal, _ item: InboxItem) -> some View {
        var parts = [proposal.agent, "\(TeamChange.tokens(proposal.estimated ?? proposal.tokens)) tokens a week"]
        if let boss = proposal.reportsTo { parts.append("reports to \(boss)") }
        parts.append("account \(item.row.account), from the project")
        return VStack(alignment: .leading, spacing: 0) {
            (Text(proposal.name).fontWeight(.semibold) + Text(" · " + parts.joined(separator: " · "))).ink(13).foregroundStyle(InboxInk.ink)
            if proposal.why != item.say { Text(proposal.why).ink(12).foregroundStyle(InboxInk.muted).padding(.top, 8) }
        }
        .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
        .inboxBox().padding(.top, 14)
    }

    // MARK: - The buttons

    private func press(_ button: ItemButton, _ row: RegistroInboxJSON.RowPayload) {
        let held = desk.drafts.local[id]
        guard !desk.press(button, on: row) else {
            // Said: what was opened under it is done with; a wide list keeps it in sight.
            if !Self.keepsSheet(button) { opened = nil }
            if wide, held == nil { router.inbox.sticky = id }
            if case .again = button.act { opened = nil }
            return
        }
        switch button.act {
        case .next: next()
        case .copy(let step): copy(step, row)
        case .popGive: opened = opened == .give ? nil : .give
        case .popSnooze: opened = opened == .snooze ? nil : .snooze
        case .popMore: opened = opened == .more ? nil : .more
        case .popJoin: opened = .join
        case .link(let url): openURL(url)
        case .conversation: conversation(row)
        case .start: start(row)
        case .resume: resume(row)
        case .show(let other): if let row = desk.find(other) { router.choose(row, in: desk) }
        default: break
        }
    }

    private static func keepsSheet(_ button: ItemButton) -> Bool {
        if case .tick = button.act { return true }
        return false
    }

    /// On an iPhone the list again, as in the mock; beside the list, the next of To do.
    private func next() {
        guard wide else { return router.inbox.chosen = nil }
        router.inbox.sticky = nil
        router.inbox.view = .todo
        router.inbox.chosen = desk.list(router.inbox).next(after: id)?.id
    }

    private func copy(_ step: Int, _ row: RegistroInboxJSON.RowPayload) {
        guard let command = desk.item(row).steps.first(where: { $0.index == step })?.command else { return }
        UIPasteboard.general.string = command
        copied = step
        UIAccessibility.post(notification: .announcement, argument: "Copied")
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if copied == step { copied = nil }
        }
    }

    private func conversation(_ row: RegistroInboxJSON.RowPayload) {
        guard let session = row.facts?.session else { return }
        if let known = store.session(session.id) {
            router.from = InboxFrom(id: id, title: row.title, session: known.id)
            return open(store.destination(for: known))
        }
        guard !session.live, session.folder != nil else {
            let machine = InboxDesk.split(id).map { store.machineName(for: $0.source) } ?? "its machine"
            return desk.tell(id, "This \(InboxDesk.device) does not see that conversation now: it runs on \(machine).", bad: true)
        }
        resume(row)
    }

    private func start(_ row: RegistroInboxJSON.RowPayload) {
        if store.isDemo { return startDemo(row) }
        starting = true
    }

    private func resume(_ row: RegistroInboxJSON.RowPayload) {
        if store.isDemo { return startDemo(row) }
        guard let source = InboxDesk.split(id)?.source, let actions = store.actions(forSource: source),
              let session = row.facts?.session, let folder = session.folder else { return }
        Task {
            let started = await store.perform("Starting \(desk.item(row).name) on \(actions.machineName)…", title: "Resume") {
                try await actions.start(folder: folder, name: nil, start: .resume(sessionId: session.id, permissions: actions.startMode))
            }
            guard let tmux = started else { return }
            router.from = InboxFrom(id: id, title: row.title, session: session.id)
            open(.live(LiveTerminal(sourceId: source, kind: .tmux(tmux), title: (folder as NSString).lastPathComponent, sessionId: session.id)))
        }
    }

    /// The demo starts its invented conversation at once.
    private func startDemo(_ row: RegistroInboxJSON.RowPayload) {
        store.demoWorld?.registro.start(row.project)
        Task { await store.loadInbox(fresh: true) }
    }
}

/// The frozen act, whole, as it would run (§5).
struct InboxAct: View {
    let act: ItemFacts.Act
    let deadline: Date?
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            InboxFlow(spacing: 8, lineSpacing: 4) {
                kind(act.kind, 11)
                Text(deadline.map { "at \(ItemWords(now: now).when($0))" } ?? "no deadline").ink(12).foregroundStyle(InboxInk.muted)
                Text(act.hash).ink(11, mono: true).foregroundStyle(InboxInk.faint)
            }
            ForEach(Array(act.parts.enumerated()), id: \.offset) { _, part in
                InboxFlow(spacing: 6, lineSpacing: 2) {
                    kind(part.kind, 10)
                    Text(part.text).ink(11.5, mono: true).foregroundStyle(InboxInk.ink2)
                }
            }
            ForEach(act.preconditions, id: \.self) { Text("checked first: \($0)").ink(11.5).foregroundStyle(InboxInk.muted) }
            Text("Class by rule, from the act type" + (act.parts.count > 1 ? "; a bundle takes its worst part." : ".")).ink(12).foregroundStyle(InboxInk.muted)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .inboxBox(.clear, InboxInk.line, radius: 8).padding(.top, 10)
        .accessibilityElement(children: .combine).accessibilityIdentifier("inbox.item.act")
    }

    private func kind(_ kind: String, _ size: CGFloat) -> some View {
        let color: Color = kind == ActClass.reversible.label ? InboxInk.greenInk : kind == ActClass.outward.label ? InboxInk.amberInk
            : kind == ActClass.destructive.label || kind == ActClass.crossAccount.label ? InboxInk.redInk : InboxInk.ink2
        return Text(kind).ink(size, .semibold).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.14)))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(color.opacity(0.35), lineWidth: 1))
    }
}

/// «Details», folded: why, as filed, the check, the item, its timeline.
struct InboxDetailsView: View {
    let item: InboxItem
    @Binding var open: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open.toggle() } label: {
                HStack(spacing: 4) {
                    InboxDisclosure(open: open)
                    Text("Details").ink(12)
                }
                .foregroundStyle(InboxInk.faint).contentShape(Rectangle().inset(by: -14))
            }
            .buttonStyle(.plain).accessibilityIdentifier("inbox.item.details").accessibilityValue(open ? "expanded" : "collapsed")
            if open {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(item.details.enumerated()), id: \.offset) { _, detail in
                        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
                        layout {
                            Text(detail.name).ink(12).foregroundStyle(InboxInk.faint).frame(width: typeSize.isAccessibilitySize ? nil : 110, alignment: .leading)
                            Text(detail.text).ink(detail.code ? 11 : 12, mono: detail.code).foregroundStyle(InboxInk.muted).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .accessibilityElement(children: .contain).accessibilityIdentifier("inbox.item.details.list")
            }
        }
        .padding(.top, 22)
    }
}

/// The header is the mock's own, so the system's bar is off: its swipe back stays.
private struct InboxSwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        private weak var before: UIGestureRecognizerDelegate?
        private weak var pop: UIGestureRecognizer?

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            guard pop == nil, let recognizer = navigationController?.interactivePopGestureRecognizer else { return }
            pop = recognizer
            before = recognizer.delegate
            recognizer.delegate = self
            recognizer.isEnabled = true
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            if pop?.delegate === self { pop?.delegate = before }
            pop = nil
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool { (navigationController?.viewControllers.count ?? 0) > 1 }
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { true }
    }
}
