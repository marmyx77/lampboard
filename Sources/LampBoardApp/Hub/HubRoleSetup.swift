import LampBoardCore
import SwiftUI

/// A role proposed, as it would be made, and the person's answer to it.
struct HubRoleProposalPage: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    @ObservedObject var crew: HubCrew
    @ObservedObject var look: HubRoleLook
    let ref: HubProjectRef
    let item: String
    @State private var answered: String?

    var body: some View {
        let found = teams.team(ref)
        let proposal = found?.live.proposals.first { $0.item == item }
        VStack(spacing: 0) {
            HubRoleCrumb(model: model, ref: ref, name: proposal?.name ?? "A role proposed")
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        CrewLamp(lamp: .ghost)
                        Text(proposal?.name ?? "It is not waiting any more").tracking(-0.2).css(20, .bold)
                    }
                    if let proposal, let found { content(proposal, found.live, host: found.host) } else if let answered { Text(answered).crewWords(12.5).foregroundStyle(HubPalette.muted).padding(.top, 8) }
                }
                .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(HubPalette.window).foregroundStyle(HubPalette.ink)
        .onAppear { look.begin() }
        .accessibilityIdentifier("hub.role.proposal")
    }

    @ViewBuilder private func content(_ p: TeamLive.Proposal, _ live: TeamLive, host: String?) -> some View {
        let agent = AgentChoice(RoleSettings.Agent(rawValue: p.agent) ?? .claude).label
        Text("waiting for your yes · \(agent), \(host ?? "this Mac")").crewWords(12.5).foregroundStyle(HubPalette.muted).padding(.top, 3)
        Text(p.why).crewWords(13).foregroundStyle(HubPalette.inkSoft).frame(maxWidth: 620, alignment: .leading).padding(.top, 12)
        if let asked = p.asked { Text("You asked before: \(asked)").crewWords(12.5).foregroundStyle(HubPalette.amberInk).padding(.top, 6) }
        CrewBox {
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(Self.fields(p, live, agent: agent, host: host), id: \.0) { name, value in
                    GridRow {
                        Text(name).css(12.5).foregroundStyle(HubPalette.muted).frame(width: 150, alignment: .leading)
                        Text(value).crewWords(12.5).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
        if let answered {
            Text(answered).crewWords(13).foregroundStyle(HubPalette.muted).padding(.top, 14)
        } else {
            HStack(spacing: 6) {
                Button("Add it to the team") { send(p, host, option: RoleProposal.add, "\(p.name): exactly what you read is being set up and tested.") }.crew(.primary, .acts).clickMark("proposal Add it to the team")
                    .accessibilityIdentifier("hub.role.hire")
                Button("Ask for changes") { look.asksChanges.toggle() }.crew(.plain, .acts).accessibilityIdentifier("hub.role.askChanges")
                Button("No") { send(p, host, option: RoleProposal.notNow, "Not added. \(p.by.map { $0 } ?? "Who proposed it") is told.") }.crew(.plain, .acts).clickMark("proposal No")
            }
            .disabled(host == nil)
            .padding(.top, 14)
            if look.asksChanges {
                HStack(spacing: 6) {
                    CrewField(label: "What to change", text: $look.words, width: 360) { revise(p, host) }
                    Button("Send to \(p.by ?? "who proposed it")") { revise(p, host) }.crew(.primary, .acts).disabled(look.words.trimmed.isEmpty)
                }
                .padding(.top, 14)
            }
        }
        if let refused = crew.refused { Text(refused).crewWords(12.5).foregroundStyle(CrewInk.redInk).padding(.top, 10) }
        Text("What you add is exactly this. If it is changed first, you are asked again.").crewWords(13).foregroundStyle(HubPalette.muted).padding(.top, 10)
    }

    static func fields(_ p: TeamLive.Proposal, _ live: TeamLive, agent: String, host: String?) -> [(String, String)] {
        let whole = p.whole
        let first = p.instructions.split(whereSeparator: \.isNewline).first.map(String.init) ?? p.why
        var out: [(String, String)] = [("What it does", first), ("Reports to", p.reportsTo.flatMap { slug in live.roles.first { $0.slug == slug }?.name } ?? p.reportsTo ?? "you"),
                                       ("Agent", "\(agent), on \(host ?? "this Mac")")]
        if let whole { out.append(("Wakes", TeamChange.wake(whole.wake, every: whole.every).capitalizedFirst)) }
        out.append(("Cap", "\(TeamChange.tokens(p.tokens)) tokens a week, only if you say yes"))
        if let skills = whole?.skills, !skills.isEmpty { out.append(("Skills", skills.joined(separator: ", "))) }
        if let whole { out.append(("May", whole.permissions == .skip ? "do everything without asking" : "what the settings let it, denied otherwise")) }
        out.append(("Proposed by", p.by ?? "a conversation of yours"))
        out.append(("Instructions", p.instructions))
        return out
    }

    private func send(_ p: TeamLive.Proposal, _ host: String?, option: String, _ said: String) {
        guard let host else { return }
        if teams.answerItem(RegistroAction(item: p.item, verb: .answer, option: option), host: host) { answered = said }
        else { crew.refused = "Not sent: \(host) is not connected. Nothing changed." }
    }

    private func revise(_ p: TeamLive.Proposal, _ host: String?) {
        guard let host, !look.words.trimmed.isEmpty else { return }
        Task {
            let answer = await crew.act(.init(.revise, project: ref.name, role: p.role, text: look.words.trimmed), host: host)
            if answer?.ok == true { answered = "Sent back: it is rewritten and asked again."; look.words = "" }
        }
    }
}

/// A role being set up: saved on its machine as it is written, in no team until it is
/// finished; tested without being saved.
struct HubRoleDraftPage: View {
    @ObservedObject var model: HubModel
    @ObservedObject var teams: HubTeams
    @ObservedObject var crew: HubCrew
    @ObservedObject var look: HubRoleLook
    let ref: HubProjectRef
    let id: String
    @State private var name = ""
    @State private var template = ""
    @State private var boss = ""
    @State private var agent = AgentChoice.claude
    @State private var cap = ""
    @State private var revision = 0
    @State private var loaded = false
    @State private var said: String?
    @State private var working = false

    private var host: String? { teams.team(ref)?.host }
    private var draft: CrewDraft? { crew.teams[HubCrew.Key(host: host ?? "", project: ref.name, role: nil)]?.drafts.first { $0.id == id } }

    var body: some View {
        VStack(spacing: 0) {
            HubRoleCrumb(model: model, ref: ref, name: name.isEmpty ? "new role" : name)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        CrewLamp(lamp: .off)
                        Text(name.isEmpty ? "new role" : name).tracking(-0.2).css(20, .bold)
                    }
                    Text("draft, not in the team yet · \(agent.label), \(host ?? "this Mac")").crewWords(12.5).foregroundStyle(HubPalette.muted).padding(.top, 3)
                    if loaded { form } else { CrewSkeleton(rows: 3) }
                }
                .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(HubPalette.window).foregroundStyle(HubPalette.ink)
        .overlay(alignment: .bottom) { if let toast = crew.toast { CrewToast(text: toast.text, undo: toast.undo == nil ? nil : { crew.undo() }) { crew.closeToast() } } }
        .task(id: id) { await load() }
        .accessibilityIdentifier("hub.role.draft")
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Saved on \(host ?? "this Mac") as you write. Not in the team until you finish.").crewWords(12).foregroundStyle(HubPalette.muted).padding(.top, 29)
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    CrewLabelled(label: "Name") { CrewField(label: "Name", text: $name) }
                    CrewLabelled(label: "Start from") {
                        CrewPick(label: "Start from", value: $template, choices: [("", "Empty")] + Self.templates)
                    }
                }
                GridRow {
                    CrewLabelled(label: "Reports to") { CrewPick(label: "Reports to", value: $boss, choices: (teams.team(ref)?.live.roles ?? []).map { ($0.slug, $0.name) }) }
                    CrewLabelled(label: "Agent") {
                        CrewPick(label: "Agent", value: $agent, choices: AgentChoice.allCases.map { ($0, $0.label) })
                    }
                }
                GridRow {
                    CrewLabelled(label: "Machine") { Text(host ?? "this Mac").css(13).foregroundStyle(HubPalette.inkSoft).frame(height: 32) }
                    CrewLabelled(label: TokenCap.label) {
                        VStack(alignment: .leading, spacing: 3) {
                            CrewField(label: "300k", text: $cap, wrong: Self.wrong(cap) != nil)
                            // J6: the unit said back, so 300 is never taken for 300,000.
                            if let shown = Self.wrong(cap) ?? Self.tokens(cap).map(TokenCap.said) {
                                Text(shown).crewWords(11.5).foregroundStyle(Self.wrong(cap) == nil ? HubPalette.muted : CrewInk.redInk)
                                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("hub.draft.capSaid")
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 640).padding(.top, 10)
            Text(CrewOff.agents).crewWords(12).foregroundStyle(HubPalette.muted).padding(.top, 6)
            if look.testing || look.test != nil {
                let failure = look.test.flatMap { $0.verdict.map { CrewFailure($0, agent: agent.label, machine: host ?? "this Mac") } }
                CrewBox {
                    CrewBoxHead(title: look.testing ? "Testing it, nothing is saved" : failure == nil ? "Passed" : "Not passed") { EmptyView() }
                    HubRoleSteps(steps: CrewFailure.steps.enumerated().map { index, step in
                        let mark: HubRoleSteps.Mark = look.testing ? .going : failure.map { index < $0.step ? .done : index == $0.step ? .failed : .waiting } ?? .done
                        return (step, mark, nil, failure.flatMap { index == $0.step ? $0.title + "." : nil })
                    })
                }
            }
            if let said { Text(said).crewWords(12.5).foregroundStyle(CrewInk.redInk).padding(.top, 10) }
            if let refused = crew.refused { Text(refused).crewWords(12.5).foregroundStyle(CrewInk.redInk).padding(.top, 10) }
            HStack(spacing: 6) {
                Button("Test") { test() }.crew(.plain, .acts).disabled(look.testing || working).accessibilityIdentifier("hub.draft.test")
                Button("Finish and add") { finish() }.crew(.primary, .acts).disabled(look.testing || working || name.trimmed.isEmpty).accessibilityIdentifier("hub.draft.finish")
                Button("Throw the draft away") { drop() }.crew(.ghost, .acts).disabled(working)
            }
            .padding(.top, 14)
            if agent != .claude { Text("It works only when its test passes on \(host ?? "that machine").").crewWords(13).foregroundStyle(HubPalette.muted).padding(.top, 10) }
        }
        // As it is written, a moment after the last letter.
        .task(id: "\(name)|\(template)|\(boss)|\(agent.rawValue)|\(cap)") {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { await save() }
        }
    }

    static let templates: [(value: String, label: String)] = [
        (RoleTemplate.coder.rawValue, "Coder"), (RoleTemplate.qa.rawValue, "Tester"), (RoleTemplate.security.rawValue, "Security"), (RoleTemplate.ux.rawValue, "User experience"),
    ]

    /// «2M», «300k», «300,000»: tokens (`TokenCap`); empty or wrong is no cap.
    static func tokens(_ text: String) -> Int? {
        if case .tokens(let n) = TokenCap.read(text) { return n }
        return nil
    }

    /// What is wrong with what was typed, said under the field.
    static func wrong(_ text: String) -> String? {
        if case .wrong(let why) = TokenCap.read(text) { return why }
        return nil
    }

    private func load() async {
        look.begin()
        guard let host else { return }
        if draft == nil { await crew.reload(team: ref.name, host: host) }
        guard let found = draft else { return }
        fill(found)
        loaded = true
    }

    private func fill(_ found: CrewDraft) {
        name = found.text("name")
        template = found.text("template")
        boss = found.text("reportsTo").isEmpty ? teams.team(ref)?.live.director ?? "" : found.text("reportsTo")
        agent = RoleSettings.Agent(rawValue: found.text("agent")).map { AgentChoice($0) } ?? .claude
        if case .number(let n)? = found.fields["tokens"] { cap = TeamChange.tokens(Int(n)) }
        revision = found.revision
    }

    /// Only what differs goes, with the writing it was made from.
    private func save() async {
        guard loaded, let host, let found = draft else { return }
        var patch: [String: Engine.JSON] = [:]
        func text(_ key: String, _ value: String) { if found.text(key) != value { patch[key] = value.isEmpty ? .null : .string(value) } }
        if !name.trimmed.isEmpty { text("name", name.trimmed) }
        text("template", template)
        text("reportsTo", boss)
        if found.text("agent") != agent.agent.rawValue { patch["agent"] = .string(agent.agent.rawValue) }
        if let words = RoleTemplate(rawValue: template)?.instructions(name: name.trimmed.isEmpty ? "this role" : name.trimmed, project: ref.name), found.text("instructions") != words {
            patch["instructions"] = .string(words)
        }
        let tokens = Self.tokens(cap)
        if case .number(let n)? = found.fields["tokens"] { if Int(n) != tokens { patch["tokens"] = tokens.map { .number(Double($0)) } ?? .null } }
        else if let tokens { patch["tokens"] = .number(Double(tokens)) }
        guard !patch.isEmpty, let data = try? JSONEncoder().encode(patch) else { return }
        let answer = await crew.act(.init(.draftSet, project: ref.name, text: String(decoding: data, as: UTF8.self), expect: String(revision), draft: id), host: host)
        if let now = draft { revision = now.revision }
        said = answer?.ok == true ? nil : answer?.words
        crew.refused = nil
    }

    private func test() {
        guard let host else { return }
        look.testing = true
        look.test = nil
        Task {
            await save()
            let answer = await crew.act(.init(.draftTest, project: ref.name, draft: id), host: host)
            look.testing = false
            look.test = answer?.test
        }
    }

    private func finish() {
        guard let host else { return }
        working = true
        Task {
            defer { working = false }
            await save()
            guard said == nil else { return }
            let answer = await crew.act(.init(.draftFinish, project: ref.name, draft: id), host: host)
            if answer?.ok == true { teams.page = .project(ref) } else { said = answer?.words; crew.refused = nil }
        }
    }

    private func drop() {
        guard let host, let found = draft else { return }
        let project = ref.name
        working = true
        Task {
            defer { working = false }
            let answer = await crew.act(.init(.draftDrop, project: project, draft: id), host: host, said: "Draft thrown away") {
                Task {
                    await crew.act(.init(.draftNew, project: project, text: found.text("name"), draft: found.id), host: host)
                    if let data = try? JSONEncoder().encode(found.fields) {
                        await crew.act(.init(.draftSet, project: project, text: String(decoding: data, as: UTF8.self), expect: "1", draft: found.id), host: host)
                    }
                }
            }
            if answer?.ok == true { teams.page = .project(ref) }
        }
    }
}
