import AppKit
import Combine
import Foundation
import LampBoardCore
import SwiftUI

/// Builds the Hub and wires it to the panel, the mod's reports and the Dock.
@MainActor
enum HubSetup {

    static func make(
        store: StateStore, panel: PanelController, live: LiveWindowController, server: SignalServer?, port: UInt16,
        inbox: HubInboxLink? = nil,
        teams: AnyPublisher<[String: TeamsWire], Never>? = nil,
        todays: AnyPublisher<[String: TodayJSON.Payload], Never>? = nil,
        recurring: HubRecurring? = nil,
        skills: HubSkills? = nil,
        interview: HubInterview? = nil,
        isConnected: @escaping (String) -> Bool = { _ in false },
        sendToNode: @escaping (MacToNode, String) -> Bool = { _, _ in false },
        crewAnswers: AnyPublisher<CrewAnswer, Never> = Empty().eraseToAnyPublisher(),
        spendAnswers: AnyPublisher<SpendAnswer, Never> = Empty().eraseToAnyPublisher(),
        lampdHosts: @escaping () -> [String] = { [] }
    ) -> HubWindowController {
        var deps = HubDependencies(
            store: store,
            queue: panel.queue,
            lampMaster: panel.lampMaster,
            lampMasterActions: panel.lampMaster.map { panel.lampMasterActions(for: $0) },
            sidebar: { [weak panel] select in panel?.hubSidebar(select: select) ?? AnyView(EmptyView()) },
            chatSource: { id in chatSource(for: id, store: store) },
            openRealWindow: { [weak panel] id in
                guard let panel, let session = store.state.session(named: id) else { return }
                panel.activate(session: session)
            },
            project: { id in
                guard let session = store.state.session(named: id) else { return nil }
                guard let host = session.workspace.host else { return (session.workspace.path, nil) }
                let cwd = store.remoteSessions[host]?.first(where: { $0.sessionId == id })?.cwd ?? session.workspace.path
                return (cwd, host)
            },
            tools: { [weak panel] id in
                (panel?.activity?.logs[id]?.entries ?? []).compactMap { entry in
                    if case .tool(let name, let detail) = entry.kind { return (name, detail) }
                    return nil
                }
            },
            target: { [weak panel] id in
                guard let panel, let session = store.state.session(named: id) else { return nil }
                // A temporary session's own terminal first (D168): it has no tmux to be found by.
                return live.directTarget(for: session.id) ?? panel.liveTarget(session)
            },
            live: live,
            move: { [weak panel] id in
                guard let panel, let row = panel.movableRow(id) else { return nil }
                return { [weak panel] in panel?.moveHere(row) }
            },
            projects: ProjectStore(),
            hosts: { store.remoteHosts + (HubTestNode.host.map { [$0] } ?? []) },
            liveOn: { host in Set((store.remoteSessions[host] ?? []).map(\.sessionId)) },
            holders: { id in
                guard let host = store.state.sessions[id]?.workspace.host else { return [] }
                return store.remoteHolders(sessionId: id, host: host)
            },
            end: { [weak panel] id in
                guard let panel, let session = store.state.session(named: id) else { return }
                panel.endSession(session, name: session.displayName)
            },
            endConfirmed: { [weak panel] id in
                guard let panel, let session = store.state.session(named: id) else { return }
                panel.endSession(session, name: session.displayName, confirmed: true)
            }
        )
        deps.inbox = inbox.map { HubInboxFeed(link: $0) }
        deps.bar = panel.hubBar
        deps.panel = { [weak panel] in panel }
        deps.footActions = { [weak panel] in panel?.makeActions() }
        // Not the panel's flags, which read the agents' settings from the disk.
        deps.footState = { [weak panel] in
            panel.map { PanelMenuState(onlyWaiting: $0.preferences.showsOnlyWaiting, mutedUntil: $0.preferences.mutedUntil,
                                       isAway: $0.away?.isAway ?? false, hiddenCount: $0.preferences.hiddenWorkspaces.count) }
        }
        deps.column = { [weak panel] in
            guard let panel else { return (.empty, []) }
            return (ColumnLayout.render(store.state, options: panel.columnOptions, now: Date()), panel.preferences.expandedRows)
        }
        deps.everything = { [weak panel] in
            guard let panel else { return [] }
            let all = ColumnLayout.render(store.state, options: panel.columnOptions.everything)
            return all.rows
        }
        deps.expandProject = { [weak panel] key in
            guard let panel else { return }
            let rendering = ColumnLayout.render(store.state, options: panel.columnOptions, now: Date())
            let rows = rendering.rows + (rendering.resting?.rows ?? [])
            guard let row = rows.first(where: { $0.workspace.key == key }), !panel.preferences.expandedRows.contains(row.id) else { return }
            panel.toggleExpansion(row)
        }
        // Under a fake home the machine «test» takes the team's and the items' lines, and keeps
        // them whole for a check to read and to replay on a real lampd (verifier five, T-H01).
        func line(_ line: MacToNode, _ host: String) -> Bool {
            if AppConfig.isUsingHomeOverride, host == "test" { return HubCrewTestMachine.shared.take(line) }
            return sendToNode(line, host)
        }
        deps.teams = HubTeams(nodes: HubTeams.withTestTeams(teams ?? Just([:]).eraseToAnyPublisher()), projects: deps.projects,
                              sendTeam: { host, action in line(MacToNode(team: action, at: Date()), host) }) { host, action in
            line(MacToNode(item: action, at: Date()), host)
        }
        if let made = deps.teams { HubAutoOpen.later(made) }
        deps.teams?.isConnected = isConnected
        let crew = HubCrew(answers: crewAnswers.merge(with: HubCrewTestMachine.shared.answers).eraseToAnyPublisher()) { line, host in
            // Under a fake home the machine «test» answers what the tests told it to.
            if AppConfig.isUsingHomeOverride, host == "test" { return HubCrewTestMachine.shared.take(line) }
            return sendToNode(line, host)
        }
        crew.isConnected = { host in AppConfig.isUsingHomeOverride && host == "test" ? HubCrewTestMachine.shared.isOnline : isConnected(host) }
        deps.teams?.crew = crew
        let spend = HubSpend(answers: spendAnswers.merge(with: HubCrewTestMachine.shared.spendAnswers).eraseToAnyPublisher()) { line, host in
            if AppConfig.isUsingHomeOverride, host == "test" { return HubCrewTestMachine.shared.take(line) }
            return sendToNode(line, host)
        }
        spend.hosts = { AppConfig.isUsingHomeOverride && HubCrewTestMachine.shared.keepsCaps ? (HubCrewTestMachine.shared.isOnline ? ["test"] : []) : lampdHosts() }
        deps.teams?.spend = spend
        deps.teams?.allowance = { [weak panel] in panel?.allowance.reports ?? [] }
        deps.teams?.readAllowance = { [weak panel] in panel?.allowance.readAgain() }
        deps.recurring = recurring
        deps.skills = skills
        deps.interview = interview
        deps.today = todays.map { publisher in
            HubTodayFeed(todays: publisher,
                         inbox: deps.inbox?.$inbox.eraseToAnyPublisher() ?? Just(nil).eraseToAnyPublisher(),
                         sessions: HubTodayFeed.sessions(store))
        }
        // Under a fake home, the item the tests and the screenshots open first.
        if AppConfig.isUsingHomeOverride,
           let chosen = try? String(contentsOf: AppConfig.homeDirectory.appendingPathComponent(".lampboard/test-inbox-chosen"),
                                    encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !chosen.isEmpty {
            deps.inbox?.looking.chosen = "test/" + chosen
        }
        let model = HubModel(deps: deps)
        let hub = HubWindowController(model: model)
        deps.inbox?.hands = inboxHands(model: model, store: store)
        // What is addressed to the person, told by the system's notifications (A-U19).
        if let feed = deps.inbox {
            feed.toasts = HubInboxToasts(inbox: feed, enabled: { [weak panel] in panel?.preferences.notificationsEnabled == true },
                                         onScreen: { [weak hub, weak model, weak feed] in
                                             hub?.window?.isVisible == true && model?.selected == HubModel.inboxId ? feed?.chosen : nil })
            HubInboxToasts.open = { [weak hub, weak model, weak feed] id in
                model?.choose(HubModel.inboxId)
                hub?.show()
                feed?.open(id)
            }
            // A link to a view of the Inbox, or to an item (A-U08).
            HubInboxLinks.open = { [weak hub, weak model, weak feed] link in
                guard let feed else { return }
                model?.choose(HubModel.inboxId)
                hub?.show()
                HubInboxLinks.show(link, on: feed)
            }
        }
        panel.openHub = { [weak hub] id in hub?.show(session: id) }
        panel.hubProject = { [weak model] ref in model.map { HubColumnData.project(ref, model: $0) } ?? ProjectColumn.Project() }
        panel.hubDirectors = { [weak model] in model.map { HubColumnData.shared($0).directors } ?? [] }
        panel.openHubProject = { [weak hub, weak model] ref in
            // Chosen first: opening, the Hub goes back to what it was left on when nothing is.
            model?.openProject(ref)
            hub?.show()
        }
        model.rowActions = { [weak panel, weak model] in panel?.hubRowActions { id in model?.choose(id) } }
        let launcher = SessionLauncher(store: store) { [weak hub] started in hub?.show(started) }
        model.launcher = launcher
        panel.ending = { [weak launcher] id in launcher?.forget(id) }
        let conductor = LampMasterConductor(
            store: store, launcher: launcher, port: port,
            target: { [weak panel] id in store.state.sessions[id].flatMap { panel?.liveTarget($0) } },
            openInHub: { [weak hub] id in hub?.show(session: id) })
        model.conductor = conductor
        panel.hubCentreSession = { [weak model] in model?.centreSessionId }
        // From the server's queue; the conductor answers on the main actor itself.
        server?.onLampMasterHands = { body in conductor.answer(body) }
        panel.startedTarget = { [weak model] id in model?.pending[id]?.target }
        panel.resumeElsewhere = { host, folder, id, name in
            launcher.launch(folder: folder, host: host, start: .resume(sessionId: id), name: name, checkBusy: false) { reason in
                // The Move's lock over there goes once the conversation is taken
                // up, or could not be (W3c: it holds until then, so no second Move
                // starts a second writer meanwhile).
                if let unlock = RemoteMove.unlock(session: id) { Task { _ = await ProjectSource.ssh(host, unlock) } }
                if let reason { Alerts.tell(title: "The conversation was not taken up", message: reason) }
            }
        }
        panel.proposeInHub = { [weak hub] id, text in
            guard let hub else { return false }
            hub.show()
            return hub.model.propose(text, to: id)
        }
        // One that ends when closed needs no tmux: it is the Hub's terminal's own (D168).
        panel.startInHub = { [weak model] host, folder, name, keepsRunning, permissions, account, agent in
            guard let model, host != nil || (!keepsRunning && agent == nil) || LocalTmuxPlaces.executable() != nil else { return false }
            model.startSession(folder: folder, host: host, name: name, keepsRunning: keepsRunning,
                               permissions: permissions, account: account, agent: agent)
            return true
        }
        panel.forkInHub = { [weak model] from, host, folder, name, permissions, account in
            guard let model, host != nil || LocalTmuxPlaces.executable() != nil else { return false }
            model.forkSession(from, folder: folder, host: host, name: name, permissions: permissions, account: account)
            return true
        }
        // «New session…» and «New session here…» in the Hub: the panel's form (D188).
        model.openNewSession = { [weak panel] host, folder in panel?.newSession.show(host: host, folder: folder) }
        // Move to LampBoard ends in tmux, in the Hub (hub-terminale R6).
        live.resumeInTmux = { folder, id, name, failed in
            launcher.launch(folder: folder, host: nil, start: .resume(sessionId: id), name: name) { if let reason = $0 { failed(reason) } }
            return true
        }
        live.remoteFolder = { target in
            switch target {
            case .newTmux(let host, let folder, _, _, _): return (host, folder)
            case .direct(let host?, let folder, _): return (host, folder)
            case .tmux(let host?, _, let id):
                guard let session = store.state.sessions[id] else { return nil }
                return (host, store.remoteSessions[host]?.first(where: { $0.sessionId == id })?.cwd ?? session.workspace.path)
            default: return nil
            }
        }
        live.openInHub = { [weak panel] target in panel?.showInHub(target) ?? false }
        panel.hubIsOpen = { [weak hub] in hub?.isOpen ?? false }
        panel.hubIsKey = { [weak hub] in hub?.isKey ?? false }
        panel.closeHub = { [weak hub] in hub?.close() }
        panel.onRebuilt = { [weak hub] in hub?.refreshSidebar() }
        live.keepsDock = { [weak hub] in hub?.isOpen ?? false }
        hub.onVisibilityChange = { [weak live, weak model, weak hub, weak panel] in
            live?.refreshDockPresence()
            panel?.lights?.changed()
            // Hidden into the lights, what the Hub holds stays, as minimised.
            if hub?.isPutAwayForGood == true { model?.close() }
        }
        return hub
    }

    /// What the Inbox's buttons do outside the Registro. Under a fake home
    /// nothing leaves the app: no browser, no pasteboard, no Touch ID.
    static func inboxHands(model: HubModel, store: StateStore) -> HubInboxHands {
        var hands = HubInboxHands()
        hands.show = { [weak model] row, id in
            guard let model, store.state.session(named: id) != nil else { return false }
            model.openFromItem(HubFromItem(row, session: id))
            return true
        }
        hands.resume = { [weak model] id, folder, host, row, name in
            if let row { model?.fromItem = HubFromItem(row, session: id) }
            guard !AppConfig.isUsingHomeOverride else { return }
            model?.resumeSession(id, folder: folder, host: host, reveal: row != nil, name: name)
        }
        hands.start = { [weak model] project, folder, host, failed in
            guard let model, let host else { return false }
            let known = folder ?? projectFolder(project, host: host, model: model, store: store)
            guard let known else {
                // Where it is, only the person knows: the form asks.
                model.openNewSession?(host, nil)
                return false
            }
            guard !AppConfig.isUsingHomeOverride else { return true }
            model.startSession(folder: known, host: host, reveal: false, failed: failed)
            return true
        }
        hands.project = { [weak model] project, folder, host in
            guard let model else { return false }
            // The Hub's own list first, then the team, then the conversation's folder.
            let attached = model.deps.projects.attached.first { $0.host == host && ($0.path as NSString).lastPathComponent == project }?.path
            let team = host.flatMap { h in model.deps.teams?.nodes[h]?.teams.first { $0.project == project }?.folder }
            let seen = host.flatMap { projectFolder(project, host: $0, model: model, store: store) }
            guard let root = attached ?? team ?? seen ?? folder else { return false }
            // The test machine's teams are drawn as this Mac's, as its proposals are.
            model.openProject(HubProjectRef(root: root, host: host == "test" ? nil : host))
            return true
        }
        // The test machine's files are this Mac's, as its teams are.
        hands.openMade = { [weak model] host, folder, path in model?.openMade(folder: folder, path: path, host: host == "test" ? nil : host) }
        hands.status = { id in store.state.sessions[id]?.status }
        hands.proposal = { [weak model] host, item, add in
            guard let teams = model?.deps.teams else { return false }
            for team in teams.nodes[host]?.teams ?? [] {
                guard let proposal = team.proposals.first(where: { $0.item == item }) else { continue }
                let ref = HubProjectRef(root: team.folder, host: host == "test" ? nil : host)
                Task { await teams.answer(proposal, host: host, ref: ref, add: add) }
                return true
            }
            return false
        }
        guard AppConfig.isUsingHomeOverride else {
            hands.open = { NSWorkspace.shared.open($0) }
            return hands
        }
        hands.copy = { _ in }
        hands.confirm = { _, answer in answer(true) }
        hands.pictures = { HubInboxTestMachine.shared.choosesForReal ? HubInboxPictures.choose(several: $0) : [] }
        return hands
    }

    /// Where a project of a machine is, when a row, the Hub's list or a team says.
    private static func projectFolder(_ project: String, host: String, model: HubModel, store: StateStore) -> String? {
        if let session = store.state.sessions.values.first(where: { $0.workspace.host == host && $0.workspace.name == project }) {
            return store.remoteSessions[host]?.first { $0.sessionId == session.id }?.cwd ?? session.workspace.path
        }
        if let entry = model.deps.projects.attached.first(where: { $0.host == host && ProjectName.of($0.path) == project }) { return entry.path }
        return model.deps.teams?.nodes[host]?.teams.first { $0.project == project }?.folder
    }

    /// Where a session's transcript is read: the file here, or its path on its machine.
    static func chatSource(for id: String, store: StateStore) -> LiveChatModel.Source? {
        guard let session = store.state.session(named: id) else { return nil }
        if let host = session.workspace.host {
            let cwd = store.remoteSessions[host]?.first(where: { $0.sessionId == id })?.cwd ?? session.workspace.path
            return .remote(host: host, path: LiveChatSource.remotePath(sessionId: id, cwd: cwd))
        }
        return .local(session.transcriptPath.map { URL(fileURLWithPath: $0) }
            ?? TranscriptLocator.candidateURL(sessionId: session.id, cwd: session.workspace.path))
    }
}
