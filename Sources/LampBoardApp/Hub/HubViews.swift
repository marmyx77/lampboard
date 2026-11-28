import AppKit
import ClarcChatKit
import LampBoardCore
import SwiftUI

/// LampMaster as the first row (D151), drawn as the proposal draws it: its lamp
/// (working while a round runs, green while cards wait), the spark, its count,
/// the time of its last round, and the line the panel's strip says.
struct HubLampMasterRow: View {
    @ObservedObject var service: LampMasterService
    let selected: Bool
    let open: () -> Void

    private var status: SessionStatus {
        if service.snapshot.running { return .working }
        return service.snapshot.open.isEmpty ? .idle : .ready
    }

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 7) {
                HubLamp(color: StatusPalette.color(for: status)).padding(.top, 3)
                Image(systemName: "sparkle").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(StatusPalette.lampMasterTint).padding(.top, 2)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text("LampMaster").font(.system(size: 13, weight: .semibold)).foregroundStyle(HubPalette.ink)
                        if !service.snapshot.open.isEmpty {
                            Text("\(service.snapshot.open.count)").font(.system(size: 10, weight: .bold)).monospacedDigit()
                                .foregroundStyle(StatusPalette.lampMasterTint)
                        }
                        Spacer(minLength: 4)
                        if let last = service.snapshot.lastRound {
                            Text(RelativeTime.label(for: last.at, now: Date())).font(.system(size: 12))
                                .monospacedDigit().foregroundStyle(HubPalette.muted)
                        }
                    }
                    Text(LampMasterLine.text(open: service.snapshot.open.count, last: service.snapshot.lastRound,
                                             running: service.snapshot.running,
                                             time: { $0.formatted(date: .omitted, time: .shortened) }))
                        .font(.system(size: 11)).foregroundStyle(HubPalette.muted)
                        .lineLimit(1).truncationMode(.tail)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(selected ? HubPalette.accentSoft : .clear))
            .overlay(alignment: .leading) {
                if selected { Rectangle().fill(HubPalette.accent).frame(width: 3) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hub.lampmaster")
        .accessibilityLabel("LampMaster, \(service.snapshot.open.count) cards")
    }
}

/// The first column: LampMaster's row, then the panel's own rows (D150).
struct HubSidebarView: View {
    @ObservedObject var model: HubModel
    let panel: AnyView

    var body: some View {
        VStack(spacing: 0) {
            // The mock's `.askrow`: «Search or ask…» and «+», above everything.
            HubAskRow(model: model, ask: model.ask)
            // The Inbox first (ADR-69): where what waits on the person lives.
            if let feed = model.deps.inbox {
                HubInboxRow(feed: feed, selected: model.selected == HubModel.inboxId) {
                    model.selected = HubModel.inboxId
                }
                .padding(.horizontal, 6)
            }
            // Today under it (D4, the Today mock): what to read, never what to do.
            if let feed = model.deps.today {
                HubTodayRow(feed: feed, selected: model.selected == HubModel.todayId) {
                    model.selected = HubModel.todayId
                }
                .padding(.horizontal, 6)
            }
            // LampMaster has no row here, as in the mock: it is «Search or ask…», and
            // what it has for the person (cards, a failed round) comes in the band over the centre.
            Color.clear.frame(height: 6)
            // The mock's `.sep`: inset, a little above, more below.
            Rectangle().fill(HubPalette.line).frame(height: 1).padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 6)
            // One scroll, as the mock's `.rows`: the label, the projects with their
            // conversations (the panel's own rows, drawn as the mock draws them),
            // the hidden ones, those at rest.
            ScrollView(.vertical) {
                if let teams = model.deps.teams {
                    HubProjectsSection(model: model, projects: model.deps.projects, store: model.deps.store, teams: teams,
                                       rows: AnyView(HubPanelRows(model: model, teams: teams, panel: panel)))
                } else {
                    panel.environment(\.columnFillsWidth, true).environment(\.hubSelection, model.selected)
                }
            }
        }
        .frame(minWidth: 220, maxHeight: .infinity, alignment: .top)
        // The mock's column: the panel's grey, under a hairline from the centre.
        .background(HubPalette.panel.ignoresSafeArea())
    }
}

/// The second column: the open conversation, its waiting card, the line that
/// says what the session's own box holds, and the composer with its bar.
struct HubConversationView: View {
    @ObservedObject var model: HubModel
    /// The rows' state: the lamp and the time follow the session.
    @ObservedObject var store: StateStore

    var body: some View {
        VStack(spacing: 0) {
            if model.guideShown { HubGuideBand(dismiss: model.dismissGuide) }
            if let bar = model.deps.bar { HubAnswerBand(bar: bar) }
            if let service = model.deps.lampMaster, model.selected != HubModel.lampMasterId {
                HubLampMasterBand(service: service) { model.selected = HubModel.lampMasterId }
            }
            if let teams = model.deps.teams {
                HubTeamPageSwitch(model: model, teams: teams) { content }
            } else {
                content
            }
        }
        .frame(minWidth: 320, minHeight: 360)
        .background(HubPalette.panel)
        .foregroundStyle(HubPalette.ink)
    }

    @ViewBuilder private var content: some View {
        switch model.centre {
        case .lampMaster(let target):
            lampMasterHeader(running: target != nil)
            if let target, !model.lampMasterCards {
                HubTerminalHost(model: model, target: target)
                    .accessibilityIdentifier("hub.terminal.lampmaster")
            } else {
                lampMaster
            }
        case .terminal(let target):
            header { terminalButtons(target) }
            HubTerminalHost(model: model, target: target)
                .accessibilityIdentifier("hub.terminal.session")
        case .inWindow:
            if model.heading != nil {
                header { EmptyView() }
                VStack(spacing: 12) {
                    Spacer()
                    Text("This session is open in a window of its own.").foregroundStyle(HubPalette.muted)
                    Button("Bring it here") { model.bringBack() }.buttonStyle(HubButtonStyle(kind: .primary))
                        .accessibilityIdentifier("hub.bringBack")
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            }
        case .reading:
            if let session = model.session { reading(session) }
        case .inbox:
            if let feed = model.deps.inbox { HubInboxView(feed: feed) }
        case .today:
            if let feed = model.deps.today { HubTodayView(feed: feed) { id in model.selected = id } }
        case .none:
            empty("Choose a session on the left: it opens here, in its own terminal.")
        }
    }

    /// LampMaster's line: talk to it in its own terminal (R10), or read its
    /// round's cards (R13).
    private func lampMasterHeader(running: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "sparkle").font(.system(size: 12, weight: .semibold)).foregroundStyle(StatusPalette.lampMasterTint)
                Text("LampMaster").font(.system(size: 15, weight: .bold))
                Text(running ? "your conductor across the sessions" : "not running")
                    .font(.system(size: 12)).foregroundStyle(HubPalette.muted).lineLimit(1)
                Spacer(minLength: 8)
                if running {
                    Picker("", selection: $model.lampMasterCards) {
                        Text("Conversation").tag(false)
                        Text("Cards").tag(true)
                    }
                    .pickerStyle(.segmented).fixedSize()
                    .accessibilityIdentifier("hub.lampmaster.view")
                    Button { model.restartLampMaster() } label: { Image(systemName: "arrow.counterclockwise") }
                        .buttonStyle(.borderless).foregroundStyle(HubPalette.muted)
                        .help("New conversation: the one running ends, and LampMaster starts again from nothing")
                        .accessibilityIdentifier("hub.lampmaster.restart")
                } else {
                    Button("Talk to LampMaster") { model.startLampMaster() }
                        .buttonStyle(HubButtonStyle(kind: .primary)).fixedSize()
                        .help("Starts LampMaster as a Claude Code session in its own terminal: it reads your sessions, and acts on them when you ask.")
                        .accessibilityIdentifier("hub.lampmaster.start")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            // Claude Code asks once whether to trust LampMaster's folder; a No,
            // or an Esc, ends it before it says anything (a person, 14 October 2026).
            if LampMasterConductor.willAskTrust() {
                Text("The first time, Claude Code asks whether to trust LampMaster's folder, with the arrow on «No, exit»: press ↓, then Enter, for «Yes, I trust this folder».")
                    .font(.system(size: 11)).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.bottom, 6)
                    .accessibilityIdentifier("hub.lampmaster.trust")
            }
            line
        }
    }

    @ViewBuilder private var lampMaster: some View {
        if let service = model.deps.lampMaster, let actions = model.deps.lampMasterActions {
            LampMasterPlanciaContent(service: service, actions: actions)
        } else {
            empty("LampMaster is off. Turn it on in Settings › LampMaster.")
        }
    }

    /// A session LampBoard has no terminal into: its transcript, read, and the
    /// ways to reach it.
    private func reading(_ session: SessionState) -> some View {
        VStack(spacing: 0) {
            header {
                if let move = model.deps.move(session.id) {
                    Button("Move to LampBoard…", action: move).buttonStyle(HubButtonStyle(kind: .primary)).fixedSize()
                        .help("Its VS Code tab stops, and the conversation goes on here, in its own terminal.")
                        .accessibilityIdentifier("hub.move")
                }
                Button(Self.openTitle(session)) { model.deps.openRealWindow(session.id) }
                    .buttonStyle(HubButtonStyle()).fixedSize()
                    .keyboardShortcut(.return, modifiers: .command)
                    .accessibilityIdentifier("hub.openReal")
            }
            Text(Self.readingLine(session))
                .font(.system(size: 11)).foregroundStyle(HubPalette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(HubPalette.soft)
                .accessibilityIdentifier("hub.readingLine")
            line
            if let reader = model.reader {
                LiveChatView(model: reader)
                    .id(ObjectIdentifier(reader))
            } else {
                empty("No transcript to read for this session yet.")
            }
        }
    }

    private func terminalButtons(_ target: LiveTarget) -> some View {
        HStack(spacing: 8) {
            if model.hasLeft(target) {
                Button("Open again") { model.reattach(target) }.buttonStyle(HubButtonStyle(kind: .primary)).fixedSize()
                    .accessibilityIdentifier("hub.reattach")
            }
            if let id = model.selected, model.session != nil {
                Button {
                    model.deps.end(id)
                } label: {
                    Image(systemName: "power")
                }
                .buttonStyle(HubButtonStyle()).fixedSize()
                .help("End this session: Claude Code stops, and a tmux session closes with it. The conversation is kept.")
                .accessibilityIdentifier("hub.endSession")
            }
            Button {
                model.popOut()
            } label: {
                Image(systemName: "macwindow.on.rectangle")
            }
            .buttonStyle(HubButtonStyle()).fixedSize()
            .help("In a window of its own; the same terminal, the session goes on")
            .accessibilityIdentifier("hub.popOut")
        }
    }

    private var line: some View { Rectangle().fill(HubPalette.line).frame(height: 1) }

    private func header<Trailing: View>(@ViewBuilder trailing: () -> Trailing) -> some View {
        let heading = model.heading
        return VStack(spacing: 0) {
            if let warning = model.twoWriters {
                Text(warning)
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(HubPalette.red)
                    .accessibilityIdentifier("hub.twoWriters")
            }
            HStack(spacing: 10) {
                HubLamp(color: heading?.status.map(StatusPalette.color(for:)) ?? HubPalette.muted)
                Text(heading?.name ?? "").font(.system(size: 15, weight: .bold)).lineLimit(1).layoutPriority(2)
                Text(heading?.meta ?? "").font(.system(size: 12)).foregroundStyle(HubPalette.muted).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            line
        }
    }

    static func surface(_ session: SessionState) -> String {
        switch session.entrypoint {
        case "claude-vscode": return "VS Code"
        case "claude-desktop": return "Claude app"
        default: return session.origin == .background ? "background" : "terminal"
        }
    }

    static func openTitle(_ session: SessionState) -> String {
        switch session.entrypoint {
        case "claude-vscode": return "Show in VS Code ⌘↩"
        case "claude-desktop": return "Show in the Claude app ⌘↩"
        default: return "Show its window ⌘↩"
        }
    }

    static func readingLine(_ session: SessionState) -> String {
        switch session.entrypoint {
        case "claude-vscode":
            return "This session runs in VS Code's panel: LampBoard reads it. Move it here to write to it in its own terminal."
        case "claude-desktop":
            return "This session runs in the Claude app: LampBoard reads it. Write to it there."
        default:
            return "LampBoard has no terminal into this session (not in tmux, not in the background): it reads it."
        }
    }

    private func empty(_ text: String) -> some View {
        VStack { Spacer(); Text(text).foregroundStyle(HubPalette.muted).multilineTextAlignment(.center); Spacer() }
            .frame(maxWidth: .infinity)
            .padding()
    }
}

/// The session's terminal in the centre: the live view's frame, seated here,
/// and the keys given to it whenever the session changes.
struct HubTerminalHost: NSViewRepresentable {
    let model: HubModel
    let target: LiveTarget

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        seat(in: container, context: context)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        seat(in: container, context: context)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor final class Coordinator { var seated: String? }

    private func seat(in container: NSView, context: Context) {
        // Once a terminal: `hosted` attaches, or takes a terminal back from its
        // window, so it is asked only when the terminal changes. Its key, not the
        // target: a session just started becomes its row's target, the same
        // terminal, and seating it again dropped the keys typed meanwhile (T4).
        // A terminal that left for a window of its own is not called back by a redraw.
        guard context.coordinator.seated != target.key else { return }
        // Out of SwiftUI's update: `hosted` may close a window, start a process
        // and leave another session's attach.
        let was = context.coordinator.seated
        context.coordinator.seated = target.key
        let model = self.model, target = self.target, coordinator = context.coordinator
        DispatchQueue.main.async { [weak container] in
            guard let container else { return }
            // Nothing could open it: asked again at the next redraw.
            guard HubTerminalHost.place(model: model, target: target, in: container) else {
                if coordinator.seated == target.key { coordinator.seated = nil }
                return
            }
            Diagnostics.log("hub: terminal seated \(target.key) (was \(was ?? "-"))")
        }
    }

    @discardableResult
    private static func place(model: HubModel, target: LiveTarget, in container: NSView) -> Bool {
        guard let frame = model.terminalView(for: target) else { return false }
        container.subviews.forEach { $0.removeFromSuperview() }
        frame.removeFromSuperview()
        frame.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(frame)
        NSLayoutConstraint.activate([
            frame.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            frame.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            frame.topAnchor.constraint(equalTo: container.topAnchor),
            frame.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        DispatchQueue.main.async { [weak model] in
            guard let terminal = model?.terminal(for: target) else { return }
            terminal.window?.makeFirstResponder(terminal)
        }
        return true
    }
}

/// The first time the Hub opens: where things are, in four lines, until read.
struct HubGuideBand: View {
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lightbulb").foregroundStyle(HubPalette.accent).padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text("This is the Hub").font(.system(size: 13, weight: .semibold))
                Group {
                    Text("Your sessions on the left, the panel's rows in your order. The one you choose opens here, in its own terminal: Claude Code itself, with / for commands, Shift-Tab for the mode and Esc to stop.")
                    Text("A session in VS Code's panel is read here; Move to LampBoard brings it into a terminal of its own.")
                    Text("Files, the open file and a shell in the project come and go with the icons at the top right.")
                }
                .font(.system(size: 12)).foregroundStyle(HubPalette.muted)
            }
            Spacer(minLength: 8)
            Button("Got it", action: dismiss).buttonStyle(HubButtonStyle(kind: .primary)).accessibilityIdentifier("hub.guide.done")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(HubPalette.accentSoft)
        .overlay(alignment: .bottom) { Rectangle().fill(HubPalette.line).frame(height: 1) }
        .accessibilityIdentifier("hub.guide")
    }
}

/// The panel's rows in the Hub's column, told to draw themselves as the mock's
/// projects: which page is open, who directs, what a click and the menu do.
struct HubPanelRows: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    let panel: AnyView

    var body: some View {
        let open: String? = teams.page?.project.map { ref in ref.host.map { $0 + ":" + ref.root } ?? ref.root }
        panel.environment(\.columnFillsWidth, true).environment(\.hubSelection, model.selected)
            .environment(\.hubMock, HubMockContext(
                selectedProject: open, directors: teams.directors,
                openProject: { row in model.openProject(HubProjectRef(root: row.workspace.path, host: row.workspace.host)) },
                projectMenu: { row in AnyView(HubProjectMenu(model: model, teams: teams, ref: HubProjectRef(root: row.workspace.path, host: row.workspace.host))) }))
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// What the Hub adds to a project's menu (the mock's `projMenu`): its page, its
/// team, a past conversation, Stop this team, and Projects.
struct HubProjectMenu: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    let ref: HubProjectRef

    private var here: [SessionState] {
        model.deps.store.state.sessions.values.filter { $0.workspace.path == ref.root && $0.workspace.host == ref.host }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var body: some View {
        Button("Project page") { model.openProject(ref) }
        // What runs here now, a click away in the Hub.
        ForEach(here, id: \.id) { session in Button("Open “\(session.displayName)”") { model.selected = session.id } }
        Button("Resume a past conversation…") { model.resumeAsked = ProjectList.key(path: ref.root, host: ref.host) }
        Button("Team") { model.revealTeam?(ref) }
        if teams.team(ref) != nil {
            Button("Change team…") { teams.open(.changeTeam(ref), from: teams.page) }
            Button("How the team works") { model.openTeamHow(ref) }
            // One team stopped on its machine (`lampd stop --project`); the others go on.
            if teams.team(ref)?.live.projectStopped == true {
                Button("Resume this team") { teams.act(TeamAction(verb: .resume, project: ref.name), ref: ref) }
            } else {
                Button("Stop this team…") { model.openProject(ref); teams.stopAsk = ref }
                    .disabled(teams.team(ref)?.host == nil)
            }
        } else {
            Button("Add a team…") { teams.open(.addTeam(ref), from: teams.page) }
        }
        let attached = teams.projects.attached.contains { $0.path == ref.root && $0.host == ref.host }
        if attached {
            Button("Remove from Projects") { teams.projects.remove(ProjectList.key(path: ref.root, host: ref.host)) }
        } else {
            Button("Keep in Projects") { _ = teams.projects.add(path: ref.root, host: ref.host) }
        }
    }
}
