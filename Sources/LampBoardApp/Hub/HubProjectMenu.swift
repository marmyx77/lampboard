import AppKit
import LampBoardCore
import SwiftUI

/// A project's menu wherever it is drawn (D193): its row in the column with or
/// without conversations, the hidden ones, the menu bar's Project. What it can
/// do now, and doing it; what is stored by folder needs no row to be stored.
@MainActor
struct ProjectMenuContext {
    let ref: HubProjectRef
    let model: HubModel
    let teams: HubTeams
    let panel: PanelController
    let row: ColumnRow?
    /// Whether the column has a place above it and under it.
    let moves: (up: Bool, down: Bool)

    /// `row` and `moves` from the column when it is the column that asks; else looked for.
    init?(_ ref: HubProjectRef, model: HubModel, row: ColumnRow? = nil, moves: (up: Bool, down: Bool)? = nil) {
        guard let teams = model.deps.teams, let panel = model.deps.panel() else { return nil }
        self.ref = ref
        self.model = model
        self.teams = teams
        self.panel = panel
        let workspace = Workspace(path: ref.root, host: ref.host)
        self.row = row ?? model.deps.everything().first { $0.workspace.key == workspace.key }
        if let moves {
            self.moves = moves
        } else {
            let keys = panel.visibleKeys(), at = keys.firstIndex(of: workspace.key)
            self.moves = (at.map { $0 > 0 } ?? false, at.map { $0 < keys.count - 1 } ?? false)
        }
    }

    private var workspace: Workspace { Workspace(path: ref.root, host: ref.host) }
    private var attached: Bool { teams.projects.attached.contains { $0.path == ref.root && $0.host == ref.host } }
    private var repository: String? { row?.workspace.isRemote == false ? row?.primary.git?.repo : nil }

    private var conversations: [ProjectMenuState.Conversation] {
        let directors = teams.directors
        if let row { return row.members.map { .init(id: $0.id, name: $0.name, isDirector: directors.contains($0.id)) } }
        return model.deps.store.state.sessions.values.filter { $0.workspace.key == workspace.key }
            .sorted { $0.updatedAt > $1.updatedAt }
            .map { .init(id: $0.id, name: $0.displayName, isDirector: directors.contains($0.id)) }
    }

    var state: ProjectMenuState {
        let preferences = panel.preferences, key = workspace.key
        let team: ProjectMenuState.Team = teams.team(ref).map { found in
            found.live.projectStopped == true ? .stopped(teams.reach(ref)) : .running(teams.reach(ref))
        } ?? .none
        var state = ProjectMenuState(
            host: ref.host, accounts: NewSession.Account.found(in: AppConfig.homeDirectory.path), conversations: conversations, team: team,
            isAttached: attached, alias: RowNames.name(of: key, in: preferences.rowNames), folder: workspace.name,
            isHidden: preferences.hiddenWorkspaces.contains(key), isMuted: preferences.mutedWorkspaces.contains(key),
            isCalm: preferences.calmBlinkWorkspaces.contains(key), blinks: row?.status == .awaiting,
            notificationsEnabled: preferences.notificationsEnabled, canMoveUp: moves.up, canMoveDown: moves.down,
            repository: repository, pinned: repository.map { panel.decisionBoard?.current.decisions(for: $0).map(\.text) ?? [] } ?? [],
            // Its window's, not one conversation's: said here while there is no list to say it in.
            hostsNewConversation: row.map { $0.count == 1 && $0.hostsNewConversation } ?? false)
        state.startsIn = preferences.sessionPermissions
        return state
    }

    var entries: [MenuEntry] { Menus.project(state) }

    func perform(_ command: MenuCommand) {
        switch command {
        case .start(let plan):
            model.startSession(folder: ref.root, host: ref.host, keepsRunning: plan.keepsRunning,
                               permissions: plan.permissions, account: plan.account)
        case .newSessionHere: model.openNewSession?(ref.host, ref.root)
        case .openConversation(let id): model.openConversation(id)
        case .resumePast:
            model.revealSidebar?()
            model.resumeAsked = ProjectList.key(path: ref.root, host: ref.host)
        case .projectPage: model.openProject(ref)
        case .team: model.revealTeam?(ref)
        case .addTeam: teams.open(.addTeam(ref), from: teams.page)
        case .changeTeam: teams.open(.changeTeam(ref), from: teams.page)
        case .howTeamWorks: model.openTeamHow(ref)
        // One team stopped on its machine (`lampd stop --project`); the others go on.
        case .stopTeam:
            model.openProject(ref)
            teams.stopAsk = ref
        case .resumeTeam: teams.act(TeamAction(verb: .resume, project: ref.name), ref: ref)
        case .rename: panel.rename(workspace, shownAs: RowNames.name(of: workspace.key, in: panel.preferences.rowNames) ?? workspace.name)
        case .hide: panel.toggleHidden(workspace.key)
        case .dontAlert: panel.toggleMuted(workspace.key)
        case .dontBlink: panel.toggleCalmBlink(workspace.key)
        case .moveUp: panel.move(project: workspace.key, by: -1)
        case .moveDown: panel.move(project: workspace.key, by: 1)
        case .newConversation: if let row { panel.newConversation(in: row) }
        case .revealInFinder: FinderReveal.open(ref.root)
        case .pinDecision: if let repository { panel.pinDecision(in: repository) }
        case .unpinDecision(let number): if let repository { panel.unpinDecision(number, in: repository) }
        case .removeFromProjects: removeAsked()
        case .keepInProjects: _ = teams.projects.add(path: ref.root, host: ref.host)
        default: break
        }
    }

    /// The mock's `removeAsk` (§4.7), one gesture: LampBoard forgets the project (the person's decision, 5 December 2026, rows 74–75).
    /// Its sessions stop and leave the column, a project of a machine also has its team stopped and forgotten there and
    /// its open items closed; its folder stays, and the question says so. An agent at work is named, and the button
    /// says «Stop and remove».
    private func removeAsked() {
        let host = teams.team(ref)?.host ?? ref.host
        let names = Dictionary(row?.members.map { ($0.id, $0.name) } ?? [], uniquingKeysWith: { first, _ in first })
        let working = ProjectRemoval.working(of: workspace, in: model.deps.store.state) { names[$0.id] ?? $0.displayName }
        // Under a fake home with no answer given, a modal question would hold the test.
        guard (AppConfig.isUsingHomeOverride && Alerts.testAnswer == nil) || Alerts.confirm(
            title: RemoveProjectQuestion.title(ref.name), message: RemoveProjectQuestion.message(host: host, working: working),
            confirmTitle: RemoveProjectQuestion.confirm(working: working)) else { return }
        panel.forget(project: workspace)
        // Nothing of it stays open either (items 88, 104): its page, its team's or a role's, or one of its sessions,
        // leave for the Inbox; the column on the right lets it go.
        let side = model.files.source.map { Workspace(path: $0.root, host: $0.host) }
        let page = teams.page?.project.map { Workspace(path: $0.root, host: $0.host) }
        let leave = ProjectRemoval.leaving(workspace, page: page, selected: model.files.session == nil ? nil : side, side: side)
        if leave.toInbox { model.choose(HubModel.inboxId) }
        if leave.clearSide { model.files.show(session: nil, root: nil, host: nil) }
        // Its folder with it: a project with no team is known there by no other (item 93).
        if let host { teams.act(TeamAction(verb: .forget, project: ref.name, folder: ref.root), host: host) }
        teams.projects.remove(ProjectList.key(path: ref.root, host: ref.host))
    }
}

extension ProjectMenuContext {
    /// A test's «Remove from Projects…» under a fake home: `root`, `host`, and the answer to the question.
    static func testRemove(_ wish: [String: Any], model: HubModel) {
        guard let root = wish["root"] as? String,
              let context = ProjectMenuContext(HubProjectRef(root: root, host: wish["host"] as? String), model: model) else { return }
        Alerts.testAnswer = wish["answer"] as? Bool ?? false
        context.perform(.removeFromProjects)
        Alerts.testAnswer = nil
    }
}

/// The menu itself, as SwiftUI draws it.
struct HubProjectMenu: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    let ref: HubProjectRef
    var row: ColumnRow?
    var moves: (up: Bool, down: Bool)?

    var body: some View {
        if let context = ProjectMenuContext(ref, model: model, row: row, moves: moves) {
            MenuEntriesView(entries: context.entries) { context.perform($0) }
        }
    }
}
