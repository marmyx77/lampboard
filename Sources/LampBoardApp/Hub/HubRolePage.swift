import LampBoardCore
import SwiftUI

/// What a role's page has open, beside what the machine says: kept by the feed, so
/// that the tests press it as a hand does.
@MainActor
final class HubRoleLook: ObservableObject {
    @Published var tab = CrewPage.Tab.now
    /// «Pausing stops this run»; «Take it out of the team?».
    @Published var asksPause = false
    @Published var asksRetire = false
    @Published var giving = false
    /// «Give it a task…»'s watchdog (A-M15): another role's slug, or none; the person's words for it.
    @Published var watcher = ""
    @Published var watchWords = ""
    @Published var asksChanges = false
    @Published var summary: String?
    @Published var whyOpen = false
    @Published var revision: Int?
    @Published var stoppedTwice = false
    @Published var test: EnvironmentTest?
    @Published var testing = false
    /// Its agent as the team's files say it now, read with the page (what Settings shows).
    @Published var filedAgent: RoleSettings.Agent?
    @Published var words = ""

    /// Another role's page starts with nothing of the last one's.
    func begin() {
        tab = .now
        asksPause = false; asksRetire = false; giving = false; asksChanges = false
        summary = nil; whyOpen = false; revision = nil; stoppedTwice = false; test = nil; testing = false; words = ""
        filedAgent = nil
    }
}

/// What every part of a role's page reads.
@MainActor
struct HubRoleContext {
    let ref: HubProjectRef
    let slug: String
    let host: String?
    let live: TeamLive
    let role: TeamLive.Role
    let page: CrewRolePage?
    let team: CrewTeam?
    let problem: String?
    let connected: Bool

    var machine: String { host ?? "this Mac" }
    var crew: CrewRole { page?.role ?? team?.role(slug) ?? CrewRole(slug: slug) }
    /// Nothing can be done on a machine that does not answer.
    var canAct: Bool { host != nil && connected }
    func name(_ slug: String) -> String { slug == "you" ? "you" : live.roles.first { $0.slug == slug }?.name ?? slug }
}

/// A role's page (approved mock 4): its life and its run, its log, its settings and
/// instructions, its changes.
struct HubRolePage: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    @ObservedObject var crew: HubCrew
    @ObservedObject var look: HubRoleLook
    let ref: HubProjectRef
    let slug: String
    @FocusState private var focused: Bool

    private var context: HubRoleContext? {
        guard let (host, live) = teams.team(ref) else { return nil }
        let key = HubCrew.Key(host: host ?? "", project: ref.name, role: slug)
        // One that is leaving, or left, is no more in the team's files: its page is still its own.
        let kept = crew.teams[HubCrew.Key(host: host ?? "", project: ref.name, role: nil)]?.role(slug)
        guard let role = live.roles.first(where: { $0.slug == slug }) ?? kept.map({ TeamLive.Role(slug: $0.slug, name: $0.slug, agent: "claude", how: "leaving the team") }) else { return nil }
        return HubRoleContext(ref: ref, slug: slug, host: host, live: live, role: role, page: crew.pages[key],
                              team: crew.teams[HubCrew.Key(host: host ?? "", project: ref.name, role: nil)], problem: crew.problems[key],
                              connected: host.map { crew.reaches($0) } ?? false)
    }

    var body: some View {
        VStack(spacing: 0) {
            HubRoleCrumb(model: model, ref: ref, name: context?.role.name ?? slug)
            if let context { content(context) } else { gone }
        }
        .background(HubPalette.window).foregroundStyle(HubPalette.ink)
        .overlay(alignment: .bottom) { if let toast = crew.toast { CrewToast(text: toast.text, undo: toast.undo == nil ? nil : { crew.undo() }) { crew.closeToast() } } }
        .focusable().focusEffectDisabled().focused($focused)
        .onKeyPress(action: key)
        .onAppear { focused = true; look.begin() }
        .task(id: slug) { await watch() }
        .accessibilityIdentifier("hub.role.page")
    }

    /// Read when it opens, then as often as it has something to say.
    private func watch() async {
        while !Task.isCancelled {
            guard let host = teams.team(ref)?.host else { return }
            await crew.reload(role: slug, project: ref.name, host: host)
            if crew.teams[HubCrew.Key(host: host, project: ref.name, role: nil)] == nil { await crew.reload(team: ref.name, host: host) }
            let role = crew.pages[HubCrew.Key(host: host, project: ref.name, role: slug)]?.role
            let moving = role?.run?.state.isLive == true || role?.state.isWorkPending == true
            // The head names the agent its files name now, as Settings does, not the chart's last word;
            // read when it opens and when nothing moves.
            if look.filedAgent == nil || !moving, let found = await teams.package(ref), let mine = found.team.role(slug) { look.filedAgent = mine.settings.agent }
            try? await Task.sleep(for: .seconds(moving ? 3 : 20))
        }
    }

    private var gone: some View {
        VStack(spacing: 4) {
            Text("This role is not in the team any more").css(16, .semibold)
            Text("What it did and what it cost are kept.").css(13).foregroundStyle(HubPalette.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func content(_ c: HubRoleContext) -> some View {
        let state = CrewWords.state(c.crew, needs: c.role.state == .needsYou ? c.role.doing ?? "you" : nil, waiting: c.role.state == .waiting ? c.role.doing : nil,
                                    agent: CrewWords.agentLabel(c.role.agent, file: look.filedAgent, adapter: c.page?.adapter), machine: c.machine)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                CrewLamp(lamp: state.lamp)
                Text(c.role.name).tracking(-0.2).css(20, .bold)
            }
            Text("\(state.text) · \(CrewWords.agentLabel(c.role.agent, file: look.filedAgent, adapter: c.page?.adapter)), \(c.machine)").crewWords(12.5).foregroundStyle(HubPalette.muted).padding(.top, 3)
            actions(c).padding(.top, 10)
            tabs.padding(.top, 12)
        }
        .padding(.horizontal, 24).padding(.top, 16)
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                if let problem = c.problem { old(c, problem) }
                if c.host == nil { CrewNote(icon: .off, title: "No lampd runs this team", text: "Its files are on this Mac. A machine with lampd is what runs a role, stops it and says what it does.") }
                if look.asksPause, let run = c.crew.run { pauseQuestion(c, run) }
                if look.asksRetire { HubRoleRetire(teams: teams, crew: crew, look: look, context: c) }
                if let refused = crew.refused { Text(refused).crewWords(12.5).foregroundStyle(CrewInk.redInk).padding(.top, 12).accessibilityIdentifier("hub.crew.refused") }
                switch look.tab {
                case .now:
                    if c.page == nil, c.host != nil, c.problem == nil { CrewSkeleton() } else { HubRoleNow(model: model, crew: crew, look: look, context: c) }
                case .log: HubRoleLog(crew: crew, context: c)
                case .settings: HubRoleSettings(teams: teams, crew: crew, look: look, context: c)
                case .history: HubRoleHistory(teams: teams, crew: crew, look: look, context: c)
                }
            }
            .padding(.horizontal, 24).padding(.top, 4).padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func old(_ c: HubRoleContext, _ why: String) -> some View {
        let at = c.page.map { CrewWords.Clock().hm($0.at) } ?? "never"
        return CrewNote(look: .warn, icon: .off, title: "As of \(at)",
                        text: c.connected ? why : "\(c.machine) does not answer. Nothing here can be changed until it does.")
    }

    // MARK: - The buttons

    private func actions(_ c: HubRoleContext) -> some View {
        HStack(spacing: 6) {
            if ![.terminating, .cleaningUp, .terminated, .pendingApproval].contains(c.crew.state) {
                if c.crew.holds.contains(.manual) {
                    Button { resume(c) } label: { CrewLabel(text: "Resume", icon: .play) }.crew(.primary, .acts).disabled(!c.canAct).help("P")
                } else {
                    Button { pause(c) } label: { CrewLabel(text: "Pause", icon: .pause) }.crew(.plain, .acts).disabled(!c.canAct).help("P")
                        .accessibilityIdentifier("hub.role.pause")
                }
            }
            Button { if let id = conversation(c) { model.openConversation(id) } } label: { CrewLabel(text: "Open conversation", icon: .log) }
                .crew(.plain, .acts).disabled(conversation(c) == nil).help(conversation(c) == nil ? "It has no conversation open now" : "")
            Menu {
                let run = c.crew.runsHere ? nil : "lampd wakes \(c.role.name) on its own trigger only"
                Button("Run now") { act(c, .init(.wake, project: ref.name, role: slug), "\(c.role.name) is woken") }.disabled(!c.canAct || run != nil)
                Button("Test it") { look.tab = .now; test(c) }.disabled(!c.canAct)
                if CrewWords.clears(c.crew) {
                    Button("Clear error") { clear(c) }.disabled(!c.canAct)
                }
                Button("Duplicate") { act(c, .init(.duplicate, project: ref.name, role: slug), "A copy is being set up: it is on the chart, in no team yet") }.disabled(!c.canAct)
                Button("Copy its instructions") { copy(c) }.disabled(!c.canAct)
                Button("Change…") { look.tab = .settings }
                Divider()
                Button("Take it out of the team…", role: .destructive) { look.asksRetire = true }.disabled(!c.canAct)
            } label: { CrewGlyph(icon: .dots) }
                .menuStyle(.button).buttonStyle(CrewButtonStyle(kind: .ghost, place: .acts)).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("More").accessibilityIdentifier("hub.role.more")
            Spacer(minLength: 0)
        }
    }

    private func conversation(_ c: HubRoleContext) -> String? {
        let id = c.live.director == slug && c.live.mode == .org ? c.live.directorSession ?? c.role.session : c.role.session
        return id.flatMap { model.deps.store.state.sessions[$0] == nil ? nil : $0 }
    }

    private var tabs: some View {
        VStack(spacing: 0) {
            HStack(spacing: 18) {
                ForEach(CrewPage.Tab.allCases, id: \.self) { tab in
                    Button { look.tab = tab } label: {
                        Text(tab.label).css(13, look.tab == tab ? .semibold : .regular).foregroundStyle(look.tab == tab ? HubPalette.ink : HubPalette.muted)
                            .padding(.vertical, 8)
                            .overlay(alignment: .bottom) { if look.tab == tab { Rectangle().fill(HubPalette.accent).frame(height: 2) } }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(look.tab == tab ? .isSelected : []).accessibilityIdentifier("hub.role.tab.\(tab.rawValue)")
                }
                Spacer(minLength: 0)
            }
            CrewRule()
        }
    }

    // MARK: - What they do

    private func act(_ c: HubRoleContext, _ ask: CrewAsk, _ said: String? = nil) {
        guard let host = c.host else { return }
        Task { await crew.act(ask, host: host, said: said) }
    }

    /// «Clear error»: lampd's words say whether a task held at its start went on (T-L20, E-F13).
    private func clear(_ c: HubRoleContext) {
        guard let host = c.host else { return }
        Task { if let answer = await crew.act(.init(.clear, project: ref.name, role: slug), host: host), answer.ok { crew.show(CrewWords.cleared(answer.words)) } }
    }

    private func pause(_ c: HubRoleContext) {
        // Choice 5: a role that works is asked about, because it stops its run.
        if c.crew.run?.state.isLive == true { look.asksPause = true; return }
        guard let host = c.host else { return }
        Task {
            await crew.act(.init(.pause, project: ref.name, role: slug), host: host, said: "\(c.role.name) paused") {
                Task { await crew.act(.init(.resume, project: ref.name, role: slug), host: host) }
            }
        }
    }

    private func resume(_ c: HubRoleContext) {
        guard let host = c.host else { return }
        Task {
            let answer = await crew.act(.init(.resume, project: ref.name, role: slug), host: host)
            guard answer?.ok == true else { return }
            let left = crew.pages[HubCrew.Key(host: host, project: ref.name, role: slug)]?.role
            let holds = left.map { CrewWords.holds($0).map { $0.text.lowercased() } } ?? []
            crew.show(holds.isEmpty ? "\(c.role.name) runs again" : "Yours is gone. \(c.role.name) is still held: \(holds.joined(separator: ", "))")
        }
    }

    private func pauseQuestion(_ c: HubRoleContext, _ run: CrewRun) -> some View {
        CrewBox {
            CrewBoxHead(title: "\(c.role.name) is working: \(run.title), \(CrewPage.minutes(run.startedAt, HubClock.now())) min in") { EmptyView() }
            HStack(spacing: 8) {
                Text("Pausing stops this run. What is in line is kept and starts when you resume.").crewWords(12.5).foregroundStyle(HubPalette.muted)
                Spacer(minLength: 8)
                Button("Pause and stop the run") { look.asksPause = false; act(c, .init(.pause, project: ref.name, role: slug)) }.crew(.primary)
                    .accessibilityIdentifier("hub.role.pauseGo")
                Button("Cancel") { look.asksPause = false }.crew(.ghost).keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
        }
    }

    private func test(_ c: HubRoleContext) {
        guard let host = c.host, !look.testing else { return }
        look.testing = true
        look.test = nil
        Task {
            let answer = await crew.act(.init(.test, project: ref.name, role: slug), host: host)
            look.testing = false
            look.test = answer?.test
        }
    }

    private func copy(_ c: HubRoleContext) {
        guard let host = c.host else { return }
        Task {
            guard let text = await crew.ask(.init(.file, project: ref.name, role: slug, path: RoleBundle.entry), host: host)?.text else { return }
            if !AppConfig.isUsingHomeOverride {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            crew.show("Instructions copied")
        }
    }

    // MARK: - Keys

    private func key(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isEmpty, let c = context else { return .ignored }
        switch press.characters {
        case "s":
            guard let run = c.crew.run, run.state.isLive, c.canAct else { return .ignored }
            act(c, .init(.stop, project: ref.name, role: slug, task: run.task))
        case "p":
            guard c.canAct else { return .ignored }
            c.crew.holds.contains(.manual) ? resume(c) : pause(c)
        case "1", "2", "3", "4": look.tab = CrewPage.Tab.allCases[(Int(press.characters) ?? 1) - 1]
        case "j", "k":
            let all = c.live.roles.map(\.slug)
            guard let at = all.firstIndex(of: slug) else { return .ignored }
            let next = max(0, min(all.count - 1, at + (press.characters == "j" ? 1 : -1)))
            guard next != at else { return .handled }
            teams.page = .role(ref, all[next])
        default: return .ignored
        }
        return .handled
    }
}

/// `.crumb`: the project, then the page.
struct HubRoleCrumb: View {
    @ObservedObject var model: HubModel
    let ref: HubProjectRef
    let name: String
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(ref.name) { model.openProject(ref) }.buttonStyle(MockLinkStyle()).accessibilityIdentifier("hub.role.project")
                Text("/").css(13).foregroundStyle(HubPalette.muted)
                Text(name).css(13, .semibold).lineLimit(1)
                Spacer(minLength: 8)
                Button("New session") { model.openNewSession?(ref.host, ref.root) }.crew(.primary)
            }
            .padding(.horizontal, 24).frame(height: 56)
            CrewRule()
        }
    }
}

/// «Take … out of the team?»: what stops, who it leaves, where its items go.
struct HubRoleRetire: View {
    @ObservedObject var teams: HubTeams
    @ObservedObject var crew: HubCrew
    @ObservedObject var look: HubRoleLook
    let context: HubRoleContext
    @State private var working = false

    var body: some View {
        CrewBox {
            CrewBoxHead(title: "Take \(context.role.name) out of the team?") { EmptyView() }
            if let page = context.page {
                ForEach(Array(CrewPage.leaving(page, name: context.role.name, names: context.name).enumerated()), id: \.offset) { index, line in
                    CrewRow(title: line.line, small: line.small, first: index == 0)
                }
            }
            CrewBoxFoot {
                Button("Take it out") { go() }.crew(.warn).disabled(working || !context.canAct).accessibilityIdentifier("hub.role.retireGo")
                Button("Cancel") { look.asksRetire = false }.crew(.ghost).keyboardShortcut(.cancelAction)
                if working { Text("Asked…") }
            }
        }
    }

    private func go() {
        guard let host = context.host else { return }
        working = true
        Task {
            defer { working = false }
            guard let read = await teams.package(context.ref) else { crew.refused = "The team's files could not be read: nothing was done."; return }
            var draft = TeamDraft(read.team, files: read.files)
            guard let at = draft.roles.firstIndex(where: { $0.slug == context.slug }) else { return }
            draft.roles[at].on = false
            let problems = draft.problems
            guard problems.isEmpty else { crew.refused = problems.joined(separator: " "); return }
            let change = CrewChange(files: draft.files(slug: TeamDraft.slug(folder: context.ref.name)), was: read.files, removing: [context.slug])
            let answer = await crew.act(.init(.save, project: context.ref.name, role: context.slug, change: change), host: host, said: "\(context.role.name) is leaving the team")
            if answer?.ok == true { look.asksRetire = false; teams.page = .project(context.ref) }
        }
    }
}
