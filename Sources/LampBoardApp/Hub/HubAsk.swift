import Combine
import LampBoardCore
import SwiftUI

/// When the panel gives no command bar (the tests' Hub without a panel): an idle one.
@MainActor
enum HubNoBar {
    static let bar = CommandBarModel()
}

/// The field's state: the bar, what is listed under it, which line is chosen,
/// and what choosing one does. Apart from the view so that the tests go through
/// the same list and the same choice a click does.
@MainActor
final class HubAskModel: ObservableObject {
    let bar: CommandBarModel
    private weak var model: HubModel?
    @Published var selected = 0
    /// Where the field and its list are drawn, in the column's own space (top-left origin): a click
    /// anywhere else in the window closes the list (item 63).
    var frame: CGRect = .zero
    /// Counts the times the field closed because the centre moved: the row lets the keyboard go.
    @Published private(set) var closedOnMove = 0
    private var watch: AnyCancellable?
    private var centre: AnyCancellable?
    private var typed = ""

    init(model: HubModel, bar: CommandBarModel) {
        self.model = model
        self.bar = bar
        // A conversation opens here, in the Hub; one that runs nowhere is the bar's own answer.
        bar.onOpenSession = { [weak model] id in model?.openConversation(id) }
        let elsewhere = bar.onConversation
        bar.onConversation = { [weak model] id, cwd, host in
            guard let model else { return elsewhere(id, cwd, host) }
            switch CommandBar.reach(sessionId: id, open: model.deps.store.state.session(named: id) != nil, cwd: cwd) {
            case .open:
                model.openConversation(id)
                return "Opened."
            case .resume(let folder):
                // Taken up here, as «Resume a past conversation» does: no command to paste. The
                // bar closes, and the conversation comes up at the centre.
                model.resumeFound(id, folder: folder, host: host)
                return ""
            case .command:
                return elsewhere(id, cwd, host)
            }
        }
        // A conversation found whose folder its machine no longer has is not offered (101).
        bar.onFound = { [weak model, weak bar] hits in
            guard let model else { return }
            Task { @MainActor in
                let gone = await model.goneOf(hits, opened: bar?.openedAt)
                if let bar, !gone.isSubset(of: bar.goneFolders) { bar.goneFolders.formUnion(gone) }
            }
        }
        // A project found by its name opens its page, a new one with no session too.
        bar.onOpenProject = { [weak model] p in model?.openProject(HubProjectRef(root: p.root, host: p.host)) }
        watch = bar.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.barChanged() }
        let page = model.deps.teams?.$page.eraseToAnyPublisher() ?? Just(nil).eraseToAnyPublisher()
        centre = model.$selected.combineLatest(page)
            .removeDuplicates { $0.0 == $1.0 && $0.1 == $1.1 }
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.centreMoved() }
    }

    /// Another page or conversation at the centre (item 91): `CommandBar.hubFieldOnMove`.
    private func centreMoved() {
        guard CommandBar.hubFieldOnMove(hasAnswer: bar.answer != nil) == .closes else { return }
        if bar.isEditing || !bar.text.isEmpty { bar.clear() }
        closedOnMove += 1
    }

    /// The column's projects, by the names it shows them with.
    static func projects(_ model: HubModel) -> [CommandBar.ProjectHit] {
        ProjectColumn.searchable(HubProjectsSection.entries(model: model), gone: model.goneFolders).map {
            CommandBar.ProjectHit(name: HubColumnData.name($0, model: model), root: $0.path, host: $0.host)
        }
    }

    /// Nothing while an answer is shown: the band over the centre says it.
    var entries: [CommandBar.HubEntry] {
        bar.answer == nil ? CommandBar.hubEntries(bar.text, isOpen: bar.isEditing, results: bar.shownResults) : []
    }

    private func barChanged() {
        // Read as the field opens or the words change: a project made a moment ago is found.
        if bar.isEditing, bar.text != typed, let model { bar.projects = Self.projects(model) }
        if bar.text != typed { typed = bar.text; selected = 0 }
        selected = min(selected, max(0, entries.count - 1))
        objectWillChange.send()
    }

    func move(_ step: Int) { selected = CommandBar.move(selected, by: step, count: entries.count) }

    func submit() {
        guard entries.indices.contains(selected) else { return }
        choose(entries[selected])
    }

    func choose(_ entry: CommandBar.HubEntry) {
        switch entry {
        case .talkToLampMaster:
            bar.clear()
            model?.startLampMaster()
        case .ask(let question):
            bar.ask(question)
        case .result(let result):
            bar.choose(result)
        }
    }

    /// A line's words: its title, then what it does.
    func words(_ entry: CommandBar.HubEntry) -> (title: String, detail: String) {
        switch entry {
        case .talkToLampMaster:
            // The line LampMaster's row said, and when its last round was.
            guard let service = model?.deps.lampMaster else { return (CommandBar.talkTitle, "Its conversation, here in the Hub") }
            let s = service.snapshot
            return (CommandBar.talkTitle, LampMasterLine.text(open: s.open.count, last: s.lastRound, running: s.running,
                                                              time: { $0.formatted(date: .omitted, time: .shortened) })
                        + (s.lastRound.map { " · " + RelativeTime.label(for: $0.at, now: Date()) } ?? ""))
        case .ask(let question):
            return ("Ask LampMaster: " + question,
                    bar.lampMasterEnabled ? "LampMaster reads your sessions and answers here" : "LampMaster is switched off in Settings")
        case .result(let result): return (result.title, result.detail)
        }
    }
}

/// The mock's `.askrow`: «Search or ask…» with ⌘K, and «+». The field is the
/// panel's own command bar — the same search of the conversations and the same
/// question to LampMaster —; a conversation found opens in the Hub, LampMaster's
/// answer comes over the centre (`HubAnswerBand`). «+» starts a session, makes a
/// project, or attaches one.
struct HubAskRow: View {
    @ObservedObject var model: HubModel
    @ObservedObject var ask: HubAskModel
    private var bar: CommandBarModel { ask.bar }
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                HStack(spacing: 8) {
                    Path { p in
                        p.addEllipse(in: CGRect(x: 2.5, y: 2.5, width: 9, height: 9))
                        p.move(to: CGPoint(x: 10.5, y: 10.5)); p.addLine(to: CGPoint(x: 13.5, y: 13.5))
                    }
                    .applying(CGAffineTransform(scaleX: 14 / 16, y: 14 / 16))
                    .stroke(style: StrokeStyle(lineWidth: 1.6 * 14 / 16, lineCap: .round))
                    .frame(width: 14, height: 14)
                    TextField("", text: Binding(get: { bar.text }, set: { typed($0) }), prompt: Text("Search or ask…").foregroundColor(HubPalette.muted))
                        .textFieldStyle(.plain).css(12, box: 18.8).padding(.leading, 2).foregroundStyle(HubPalette.ink)
                        .focused($focused)
                        .onSubmit { ask.submit() }
                        .onKeyPress(.downArrow) { ask.move(1); return .handled }
                        .onKeyPress(.upArrow) { ask.move(-1); return .handled }
                        .onKeyPress(.escape) { bar.clear(); focused = false; return .handled }
                        // The field editor takes Escape as «cancel» before a key press is seen.
                        .onExitCommand { bar.clear(); focused = false }
                        .accessibilityIdentifier("hub.ask")
                    // `kbd`: 10.5 points, a frame one point wide and two at the bottom.
                    Text("⌘K").css(10.5).foregroundStyle(HubPalette.muted)
                        .padding(.horizontal, 5).padding(.top, 1).padding(.bottom, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(HubPalette.line2))
                        .overlay(RoundedRectangle(cornerRadius: 4).fill(HubPalette.soft).padding(.horizontal, 1).padding(.top, 1).padding(.bottom, 2))
                        .overlay(Text("⌘K").css(10.5).foregroundStyle(HubPalette.muted).padding(.top, 1).padding(.bottom, 2))
                }
                .foregroundStyle(HubPalette.muted)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(HubPalette.window))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(HubPalette.line, lineWidth: 1))
                Menu {
                    HubPlusMenu(model: model)
                } label: {
                    Text("+").font(.system(size: 13)).foregroundStyle(HubPalette.ink)
                        .frame(width: 32).frame(maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 8).fill(HubPalette.soft))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(HubPalette.line2, lineWidth: 1))
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .tooltip(Menus.plusTooltip)
                .accessibilityIdentifier("hub.plus")
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            // ⌘K: into the field, from anywhere in the Hub.
            Button("") { model.revealSidebar?(); focused = true }.keyboardShortcut("k", modifiers: .command).opacity(0).frame(width: 0, height: 0)
            // Escape elsewhere in the window: `HubWindowController`'s own watch on the keys (item 63).
            if !ask.entries.isEmpty { results }
        }
        .onChange(of: focused) { _, on in if on { bar.focus() } else { bar.blurred() } }
        // Measured for `HubWindowController`'s watch on the clicks: one outside closes the list.
        .background(GeometryReader { g in
            Color.clear
                .onAppear { ask.frame = g.frame(in: .global) }
                .onChange(of: g.frame(in: .global)) { _, frame in ask.frame = frame }
        })
        .onChange(of: ask.closedOnMove) { _, _ in focused = false }
    }

    /// What is typed in the field: only the field sets it, so it has the keys. Typed after a message's
    /// OK gave them back with no new focus, it opens the list again (109).
    private func typed(_ text: String) {
        if !bar.isEditing, !text.isEmpty { bar.focus() }
        bar.text = text
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(ask.entries.prefix(10).enumerated()), id: \.element.id) { index, entry in
                let words = ask.words(entry)
                Button { ask.choose(entry) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(words.title).css(12.5).foregroundStyle(HubPalette.ink)
                        if !words.detail.isEmpty { Text(words.detail).css(11).foregroundStyle(HubPalette.muted) }
                    }
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(index == ask.selected ? HubPalette.soft : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hub.ask.\(entry.id)")
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line2, lineWidth: 1))
        .padding(.horizontal, 10).padding(.bottom, 6)
        // Contained: an identifier on a plain stack is given to every line of it.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hub.ask.results")
    }
}

/// The mock's `.answer`: LampMaster's answer over the centre, until closed.
struct HubAnswerBand: View {
    @ObservedObject var bar: CommandBarModel

    var body: some View {
        if let answer = bar.answer {
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkle").font(.system(size: 11, weight: .semibold))
                        Text("LampMaster").css(13, .semibold)
                    }
                    .foregroundStyle(Color(hub: 0x40C7B8))
                    VStack(alignment: .leading, spacing: 6) {
                    if !bar.weekTiles.isEmpty { WeekTiles(tiles: bar.weekTiles).frame(maxWidth: 560) }
                    Text(answer).css(13, lines: nil).foregroundStyle(HubPalette.ink).frame(maxWidth: 560, alignment: .leading)
                        .textSelection(.enabled)
                    }
                    Spacer(minLength: 0)
                    Button("Close") { bar.clear() }.buttonStyle(MockButtonStyle(kind: .ghost))
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Color(hub: 0x141C1E))
                Rectangle().fill(HubPalette.line).frame(height: 1)
            }
            .accessibilityIdentifier("hub.answer")
        }
    }
}

/// What LampMaster's row used to say, where the mock puts LampMaster: the band
/// over the centre — its cards waiting, or its last round failing — with Open.
struct HubLampMasterBand: View {
    @ObservedObject var service: LampMasterService
    let open: () -> Void

    var body: some View {
        let snapshot = service.snapshot
        let failed = snapshot.lastRound?.failure != nil
        if snapshot.enabled, failed || !snapshot.open.isEmpty {
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkle").font(.system(size: 11, weight: .semibold))
                        Text("LampMaster").css(13, .semibold)
                    }
                    .foregroundStyle(Color(hub: 0x40C7B8))
                    Text(failed ? "Its last round did not finish. Open it to see why."
                                : "\(snapshot.open.count) card\(snapshot.open.count == 1 ? "" : "s") for you.")
                        .css(13).foregroundStyle(failed ? Color(hub: 0xF7C2BB) : HubPalette.ink)
                    Spacer(minLength: 0)
                    Button("Open", action: open).buttonStyle(MockButtonStyle(kind: .ghost))
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Color(hub: 0x141C1E))
                Rectangle().fill(HubPalette.line).frame(height: 1)
            }
            .accessibilityIdentifier("hub.lampmaster.band")
        }
    }
}

/// «+» and «+ Add»: one menu (the mock's `plusmenu`, P11).
struct HubPlusMenu: View {
    let model: HubModel

    static let entries = Menus.plus(lampMaster: true)

    var body: some View {
        MenuEntriesView(entries: Self.entries) { command in
            switch command {
            case .newSession: model.newSessionHere()
            case .newProject: model.deps.teams?.page = .newProject
            case .attachProject: model.deps.teams?.page = .attach
            case .talkToLampMaster: model.startLampMaster()
            case .newWithLampMaster: model.restartLampMaster()
            default: break
            }
        }
    }
}
