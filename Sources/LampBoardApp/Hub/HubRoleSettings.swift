import LampBoardCore
import SwiftUI

/// The Settings tab: what a role runs with, what it may do, its skills and its
/// instructions. Nothing is saved before Save, and Save says what it was made from.
struct HubRoleSettings: View {
    @ObservedObject var teams: HubTeams
    @ObservedObject var crew: HubCrew
    @ObservedObject var look: HubRoleLook
    let context: HubRoleContext
    @State private var read: (team: TeamPackage, files: [String: String])?
    @State private var draft: TeamDraft.Role?
    /// The team's account, chosen here among those its machine registered (J3); saved with the role.
    @State private var account = "default"
    @State private var problem: String?
    @State private var stale = false
    @State private var saving = false
    @State private var unread = false
    @State private var pending: [String: Bool] = [:]
    @State private var pendingEngine: ClaudeEngine?
    @State private var pendingModel: String?
    @State private var pendingEffort: String?


    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if stale {
                CrewNote(look: .warn, icon: .know, title: "Changed while you were editing", text: "Nothing of yours is saved yet.") {
                    Button("Load that one") { Task { await load() } }.crew(.plain, .small)
                    Button("Keep mine, show both") { Task { await keepMine() } }.crew(.primary, .small)
                }
            }
            if let draft { form(draft) } else if unread { note("The settings could not be read: \(context.machine) did not answer.") } else { CrewSkeleton(rows: 4) }
            HubRoleInstructions(crew: crew, context: context)
        }
        .task(id: context.slug) { if draft == nil { await load() } }
    }

    private func note(_ text: String) -> some View {
        CrewNote(look: .bad, icon: .know, title: "Not read", text: text) { Button("Try again") { Task { await load() } }.crew(.plain, .small) }
    }

    private func load() async {
        stale = false
        problem = nil
        guard let found = await teams.package(context.ref), let role = found.team.role(context.slug) else { unread = true; return }
        unread = false
        read = (found.team, found.files)
        account = found.team.account
        draft = TeamDraft(found.team, files: found.files).roles.first { $0.slug == role.slug }
    }

    /// Theirs is under it now; mine is on the page, and nothing is written yet.
    private func keepMine() async {
        guard let mine = draft, let found = await teams.package(context.ref) else { return }
        read = (found.team, found.files)
        draft = mine
        stale = false
        if let theirs = found.team.role(context.slug) {
            // What this page can change; a role's settings are carried as they are (D222).
            let changed = [("name", theirs.name != mine.name), ("title", theirs.title != mine.title), ("reports to", theirs.reportsTo != mine.reportsTo),
                           ("skills", theirs.skills != mine.skills), ("instructions", theirs.instructions != mine.instructions)].filter(\.1).map(\.0)
            problem = changed.isEmpty ? "Yours and theirs say the same." : "Yours and theirs differ in: \(changed.joined(separator: ", ")). Save writes yours."
        }
    }

    // MARK: - The form

    private func binding<T>(_ path: WritableKeyPath<TeamDraft.Role, T>, _ otherwise: T) -> Binding<T> {
        Binding(get: { draft?[keyPath: path] ?? otherwise }, set: { draft?[keyPath: path] = $0 })
    }

    private func form(_ role: TeamDraft.Role) -> some View {
        let bosses = (read?.team.roles ?? []).filter { $0.slug != role.slug }
        let attended = role.settings.runs == .terminal
        return VStack(alignment: .leading, spacing: 0) {
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    CrewLabelled(label: "Agent") { fixed(context.page?.adapter.map(CrewWords.adapterLabel) ?? AgentChoice(role.settings.agent).label) }
                    CrewLabelled(label: "Account, the team's") { HubAccountChoice(host: context.host, account: $account, id: "hub.role.account") }
                }
                // Claude Code's engine and effort, only where its runs really start on Claude Code (T-L29).
                let claude = context.page?.runsClaudeCode(agent: role.settings.agent) ?? false
                if let engine = context.page?.engine, claude { engineRow(engine) }
                if let model = context.page?.model, !RoleModel.choices(agent: role.settings.agent.rawValue).isEmpty { modelRow(model, agent: role.settings.agent) }
                if let effort = context.page?.effort, claude, !RoleEfforts.choices(agent: "claude", model: pendingModel ?? context.page?.model?.model).isEmpty {
                    effortRow(effort)
                }
                GridRow {
                    CrewLabelled(label: "Folder") { fixed(context.ref.root) }
                    CrewLabelled(label: "Reports to") {
                        CrewPick(label: "Reports to", value: binding(\.reportsTo, nil), choices: [(String?.none, "You")] + bosses.map { (String?.some($0.slug), $0.name) })
                            .disabled(read?.team.mode != .org || role.slug == read?.team.director)
                    }
                }
                GridRow {
                    // lampd's clock, not the file's: what is shown is what rings (E-W21).
                    CrewLabelled(label: "Wakes") { fixed(HubRoleWakes.clockLine(context.page?.clock)) }
                    CrewLabelled(label: "Runs") { fixed(TeamPickers.runs.first { $0.value == role.settings.runs }?.label ?? role.settings.runs.rawValue) }
                }
                GridRow {
                    CrewLabelled(label: "What it may do by itself") {
                        fixed(TeamPickers.permissions(attended: attended).first { $0.value == role.settings.permissions }?.label ?? role.settings.permissions.rawValue)
                    }
                    CrewLabelled(label: "Cap a week") { fixed(role.settings.tokens.map { "\(TeamChange.tokens($0)) tokens" } ?? "none") }
                }
            }
            .frame(maxWidth: 640)
            .padding(.top, 14)
            // Kept in the team's file, set by nothing here: what lampd does with them is said (D220, D222).
            Text(TeamStanding.roles(teams.place(context.ref))).crewWords(12).foregroundStyle(HubPalette.muted).frame(maxWidth: 640, alignment: .leading).padding(.top, 8)
            Text(CrewOff.settings).crewWords(12).foregroundStyle(HubPalette.muted).frame(maxWidth: 640, alignment: .leading).padding(.top, 4)
            switches
            if context.host != nil { HubRoleClockEditor(crew: crew, context: context) }
            if let problem { Text(problem).crewWords(12.5).foregroundStyle(CrewInk.redInk).padding(.top, 10).accessibilityIdentifier("hub.role.settings.problem") }
            if look.testing { hint("Testing these settings, nothing is saved…") }
            else if let test = look.test, test.agent == AgentChoice(role.settings.agent).rawValue {
                let failure = test.verdict.map { CrewFailure($0, agent: context.role.agentLabel, machine: context.machine) }
                hint(failure.map { "They do not work: \($0.title)." } ?? "They work. Nothing is saved yet.")
            }
            HStack(spacing: 6) {
                Button("Test") { test(role) }.crew(.plain, .acts).disabled(!context.canAct || look.testing)
                Button("Save") { save(role) }.crew(.primary, .acts).disabled(saving || (context.host != nil && !context.canAct))
                    .accessibilityIdentifier("hub.role.save")
            }
            .padding(.top, 14)
            CrewBox {
                CrewRow(title: "Skills", small: role.skills.isEmpty ? "none" : role.skills.joined(separator: ", "))
            }
        }
    }

    // MARK: - Its engine (E-E33)

    /// How Claude Code runs for it, said by the person and kept by lampd; what is shown is what lampd said.
    private func engineRow(_ engine: ClaudeEngine.Selection) -> some View {
        let shown = Binding<ClaudeEngine>(get: { pendingEngine ?? engine.engine }, set: { choose($0) })
        return GridRow {
            CrewLabelled(label: "Engine") {
                CrewPick(label: "Engine", value: shown, choices: ClaudeEngine.allCases.map { ($0, $0.label) })
                    .disabled(!context.canAct || pendingEngine != nil)
                    .accessibilityIdentifier("hub.role.engine")
            }
            CrewLabelled(label: "Chosen by") {
                fixed(engine.explicit ? "You. If it cannot start, the run stops." : "The default. If it cannot start, the run stops.")
            }
        }
    }

    private func choose(_ engine: ClaudeEngine) {
        guard let host = context.host, engine != context.page?.engine?.engine || context.page?.engine?.explicit != true else { return }
        pendingEngine = engine
        Task {
            await crew.act(.init(.engine, project: context.ref.name, role: context.slug, text: engine.rawValue), host: host,
                           said: engine == .acp ? "Runs on ACP from its next run" : "Runs on the command line from its next run")
            pendingEngine = nil
        }
    }

    // MARK: - Its model (E-N6)

    /// The person's word, kept by lampd: the agent's list, newest of each family first, and its default.
    private func modelRow(_ model: RoleModel, agent: RoleSettings.Agent) -> some View {
        let shown = Binding<String>(get: { pendingModel ?? model.model ?? "default" }, set: { chooseModel($0) })
        let listed = RoleModel.choices(agent: agent.rawValue)
        // One said by hand that the list has not is shown as it is.
        let extra = model.model.map { listed.contains($0) ? [] : [$0] } ?? []
        return GridRow {
            CrewLabelled(label: "Model") {
                CrewPick(label: "Model", value: shown, choices: [("default", "Its default")] + (extra + listed).map { ($0, $0) })
                    .disabled(!context.canAct || pendingModel != nil)
                    .accessibilityIdentifier("hub.role.model")
            }
            CrewLabelled(label: "Chosen by") { fixed(model.explicit ? "You, from its next run." : "The team or the agent.") }
        }
    }

    private func chooseModel(_ model: String) {
        guard let host = context.host, model != (context.page?.model?.model ?? "default") else { return }
        pendingModel = model
        Task {
            await crew.act(.init(.model, project: context.ref.name, role: context.slug, text: model), host: host,
                           said: model == "default" ? "Its default model from its next run" : "\(model) from its next run")
            pendingModel = nil
        }
    }

    // MARK: - Its effort (T-L29)

    /// The efforts of the model it runs, as Paperclip's agent settings offer them; the team's by default.
    private func effortRow(_ effort: RoleEffort) -> some View {
        let shown = Binding<String>(get: { pendingEffort ?? effort.effort ?? "default" }, set: { chooseEffort($0) })
        let listed = RoleEfforts.choices(agent: "claude", model: pendingModel ?? context.page?.model?.model)
        let extra = effort.effort.map { listed.contains($0) ? [] : [$0] } ?? []
        return GridRow {
            CrewLabelled(label: "Effort") {
                CrewPick(label: "Effort", value: shown, choices: [("default", "The team's")] + (listed + extra).map { ($0, $0) })
                    .disabled(!context.canAct || pendingEffort != nil)
                    .accessibilityIdentifier("hub.role.effort")
            }
            CrewLabelled(label: "Chosen by") { fixed(effort.explicit ? "You, from its next run." : "The team.") }
        }
    }

    private func chooseEffort(_ effort: String) {
        guard let host = context.host, effort != (context.page?.effort?.effort ?? "default") else { return }
        pendingEffort = effort
        Task {
            await crew.act(.init(.effort, project: context.ref.name, role: context.slug, text: effort), host: host,
                           said: effort == "default" ? "The team's effort from its next run" : "Effort \(effort) from its next run")
            pendingEffort = nil
        }
    }

    private func fixed(_ text: String) -> some View {
        Text(text).css(13).foregroundStyle(HubPalette.inkSoft).truncationMode(.middle).frame(height: 32)
    }

    private func hint(_ text: String) -> some View { Text(text).crewWords(12).foregroundStyle(HubPalette.muted).padding(.top, 10) }

    // MARK: - What it may do

    private static let may: [(key: String, label: String)] = [
        ("assign", "May give tasks to other roles"), ("propose", "May propose new roles"), (RoleInteraction.commentOnOthers.rawValue, "May write to other roles"),
        (RoleInteraction.editOthers.rawValue, "May change other roles' tasks"),
    ]

    @ViewBuilder private var switches: some View {
        if let page = context.page {
            CrewBox {
                ForEach(Array(Self.may.enumerated()), id: \.element.key) { index, one in
                    let on = pending[one.key] ?? page.may[one.key] ?? true
                    CrewRow(title: one.label, first: index == 0) {
                        CrewSwitch(label: one.label, on: on) { flip(one.key, to: !on) }.disabled(!context.canAct || pending[one.key] != nil)
                    }
                }
            }
        }
    }

    private func flip(_ key: String, to on: Bool) {
        guard let host = context.host else { return }
        pending[key] = on
        Task {
            await crew.act(.init(.may, project: context.ref.name, role: context.slug, text: key, on: on), host: host)
            pending[key] = nil
        }
    }

    // MARK: - Test and save

    private func test(_ role: TeamDraft.Role) {
        guard let host = context.host else { return }
        look.testing = true
        look.test = nil
        let words = (try? JSONEncoder().encode(["agent": AgentChoice(role.settings.agent).rawValue])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        Task {
            let answer = await crew.act(.init(.test, project: context.ref.name, role: context.slug, text: words), host: host)
            look.testing = false
            look.test = answer?.test
        }
    }

    private func save(_ role: TeamDraft.Role) {
        guard let read else { return }
        var whole = TeamDraft(read.team, files: read.files)
        guard let at = whole.roles.firstIndex(where: { $0.slug == role.slug }) else { return }
        whole.roles[at] = role
        whole.account = account
        let problems = whole.problems
        guard problems.isEmpty else { problem = problems.joined(separator: " "); return }
        let files = whole.files(slug: TeamDraft.slug(folder: context.ref.name))
        saving = true
        problem = nil
        Task {
            defer { saving = false }
            guard let host = context.host else {
                let done = await teams.apply(context.ref, files: files, base: read.files)
                problem = done ? nil : teams.result
                stale = teams.result?.contains("changed since you read it") == true
                if done { crew.show("Saved"); await load() }
                return
            }
            let answer = await crew.act(.init(.save, project: context.ref.name, role: context.slug, change: CrewChange(files: files, was: read.files)), host: host, said: "Saved")
            if answer?.ok == true { look.test = nil; await load() } else if answer?.stale == true { stale = true; crew.refused = nil } else { problem = answer?.words; crew.refused = nil }
        }
    }
}

/// A role's instructions: its files, and one of them to read and change. What was
/// typed stays when somebody changed the file first.
struct HubRoleInstructions: View {
    @ObservedObject var crew: HubCrew
    let context: HubRoleContext
    @State private var files: [RoleBundle.File] = []
    @State private var path = RoleBundle.entry
    @State private var text = ""
    @State private var readText: String?
    @State private var token: String?
    @State private var said: String?
    @State private var stale = false
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("INSTRUCTIONS").tracking(0.66).css(11, .semibold).foregroundStyle(CrewInk.faint).padding(.top, 22).padding(.bottom, 6)
            if context.host == nil {
                Text("They are in the team's folder, agents/\(context.slug).").crewWords(12.5).foregroundStyle(HubPalette.muted)
            } else {
                if stale {
                    CrewNote(look: .warn, icon: .know, title: "Changed while you were editing", text: "\(path) was changed by somebody else. Nothing of yours is saved yet.") {
                        Button("Load that one") { Task { await load(path) } }.crew(.plain, .small)
                        Button("Keep mine") { Task { await keepMine() } }.crew(.primary, .small)
                    }
                }
                editor
            }
        }
        .task(id: context.slug) { await list(); await load(RoleBundle.entry) }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(files, id: \.path) { file in
                            Button { Task { await load(file.path) } } label: {
                                HStack(spacing: 10) {
                                    CrewGlyph(icon: .file)
                                    Text(file.path).css(13).truncationMode(.middle)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 7).fill(file.path == path ? HubPalette.accentSoft : .clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).disabled(file.binary)
                            .opacity(file.binary ? 0.45 : 1)
                        }
                    }
                    .padding(6)
                }
                .frame(width: 170)
                Rectangle().fill(HubPalette.line).frame(width: 1)
                TextEditor(text: $text).font(.system(size: 12, design: .monospaced)).scrollContentBackground(.hidden).foregroundStyle(HubPalette.ink)
                    .padding(.horizontal, 4).padding(.vertical, 4)
                    .disabled(readText == nil)
                    .accessibilityLabel("Instructions")
            }
            .frame(height: 220)
            CrewBoxFoot {
                Text(said ?? "Read at the next new conversation")
                Spacer(minLength: 8)
                Button("Save") { Task { await save() } }.crew(.primary, .small)
                    .disabled(saving || readText == nil || text == readText || !context.canAct).accessibilityIdentifier("hub.role.instructions.save")
            }
        }
        .padding(1)
        .background(RoundedRectangle(cornerRadius: 10).fill(HubPalette.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(HubPalette.line, lineWidth: 1))
        .frame(maxWidth: 640, alignment: .leading)
    }

    private func ask(_ verb: CrewAsk.Verb, path: String? = nil, text: String? = nil, expect: String? = nil) async -> CrewAnswer? {
        guard let host = context.host else { return nil }
        return await crew.ask(.init(verb, project: context.ref.name, role: context.slug, text: text, path: path, expect: expect), host: host)
    }

    private func list() async { files = await ask(.files)?.files ?? files }

    private func load(_ next: String) async {
        let answer = await ask(.file, path: next)
        path = next
        stale = false
        guard let found = answer?.text else { readText = nil; text = ""; said = answer?.words ?? "Not read."; return }
        readText = found
        text = found
        token = answer?.token
        said = nil
    }

    private func keepMine() async {
        guard let answer = await ask(.file, path: path), let found = answer.text else { return }
        readText = found
        token = answer.token
        stale = false
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let answer = await ask(.write, path: path, text: text, expect: token ?? "none")
        guard answer?.ok == true else {
            stale = answer?.stale == true
            said = answer?.words ?? "Not saved: \(context.machine) does not answer."
            return
        }
        let mine = text
        await load(path)
        // What was typed while it was saved is not lost.
        if text != mine, readText == mine { text = mine }
        said = "Saved. Read at the next new conversation."
    }
}
