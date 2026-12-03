import LampBoardCore
import SwiftUI

/// Before anything is written, on a machine: its own `lampd team preview` says what
/// joins and what is there already, and `install` writes it (T-F17, F18, F20, F23,
/// F27). A project that has a team takes this one into it.
struct HubTeamPlanRemote: View {
    @ObservedObject var teams: HubTeams
    let id: String
    let host: String
    /// The project's folder there, and its name; nil folder: a new project, made first.
    let project: HubProjectRef?
    let fresh: NewProject?
    let gallery: () -> Void
    let team: () -> Void
    let done: (HubProjectRef) -> Void
    @State private var card: TeamGallery.Card?
    @State private var out: Set<String> = []
    @State private var same = TeamInstallLine.Same.rename
    @State private var paused = true
    @State private var looked = false
    @State private var plan: TeamInstallPlan.Payload?
    @State private var why: String?
    @State private var reading = false
    @State private var adding = false

    private var folder: String { project?.root ?? fresh?.folder ?? "" }
    private func line(_ roles: [String]) -> TeamInstallLine {
        TeamInstallLine(team: id, folder: folder, roles: out.isEmpty ? nil : Set(roles.filter { !out.contains($0) }), same: same, paused: paused,
                        // A new project runs on the account chosen at creation (J3); one there keeps its own.
                        account: project == nil ? fresh?.account : nil)
    }

    var body: some View {
        CraftPage(toast: nil, closeToast: {}) {
            Button("Ready-made teams", action: gallery).buttonStyle(MockLinkStyle(size: 12, weight: .regular))
            Text("/").css(13).foregroundStyle(HubPalette.muted)
            Button(card?.name ?? "", action: team).buttonStyle(MockLinkStyle(size: 12, weight: .regular))
            Text("/").css(13).foregroundStyle(HubPalette.muted)
            Text("Use it").css(13, .bold)
        } content: {
            if let card { page(card) }
        }
        .task(id: id) { card = await Task.detached { TeamGallery.cards().first { $0.id == id } }.value }
        .task(id: "\(out.sorted())\(same)\(paused)\(card != nil)") { await preview() }
        .accessibilityIdentifier("hub.teamPlan")
    }

    /// What the machine would do: asked again at each change of the page, and nothing written.
    private func preview() async {
        guard let card, project != nil || fresh?.problems.isEmpty == true else { return }
        let l = line(TeamGallery.roles(card).map(\.id))
        if let problem = l.problem { (plan, why) = (nil, problem); return }
        // A new project's folder is not there yet: it is looked at as an empty one.
        reading = true
        let said = TeamInstallLine.plan(await ProjectSource.ssh(host, l.script(install: false)))
        reading = false
        (plan, why) = said
    }

    @ViewBuilder private func page(_ card: TeamGallery.Card) -> some View {
        let trust = TeamGallery.said(card.trust)
        Text("\(card.name), before anything is written").tracking(-0.2).css(20, .bold)
        CraftCard(title: "Where") {
            CraftField(label: "Project") { Text("\(project?.name ?? fresh?.folderName ?? "") on \(host)").css(12.5) }
            CraftField(label: "Reports to") { Text("you").css(12.5) }
        }
        .padding(.top, 14)
        RecBox {
            HStack(spacing: 8) {
                Text("What happens").css(12.5, .bold)
                Spacer(minLength: 8)
                RecHint(reading ? "asking \(host)…" : "untick what you do not want")
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            RecRule()
            ForEach(Array(TeamGallery.roles(card).enumerated()), id: \.element.id) { index, role in
                if index > 0 { RecRule() }
                let step = plan?.roles.first { $0.slug == role.id }
                CraftPick(on: !out.contains(role.id), title: role.name, small: out.contains(role.id) ? "Left out" : step.map(TeamInstallLine.said) ?? "Joins", plain: true) {
                    if out.remove(role.id) == nil { out.insert(role.id) }
                }
            }
            if plan?.roles.contains(where: { $0.action != .create }) == true {
                RecRule()
                HStack(spacing: 6) {
                    Text("When a role of the same name is there").css(12.5).foregroundStyle(HubPalette.muted)
                    Spacer(minLength: 6)
                    Button("New name") { same = .rename }.buttonStyle(RecButtonStyle(kind: same == .rename ? .on : .plain, size: .small))
                    Button("Keep mine") { same = .skip }.buttonStyle(RecButtonStyle(kind: same == .skip ? .on : .plain, size: .small))
                    CrewOffControl(title: "Replace", why: "Not from here: a role of yours is never written over by a team")
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
            }
            ForEach(plan?.skills ?? [], id: \.ref) { need in
                RecRule()
                CraftLine(title: need.ref, small: "Skill, \(need.type.rawValue)") { RecTag(text: "skill") }
            }
            ForEach(plan?.routines ?? [], id: \.slug) { r in
                RecRule()
                CraftLine(title: r.title, small: (r.schedules.first.map { "Recurring, \(RecurringWords.schedule($0.cron).lowercased())" } ?? "Recurring, no time set") + (r.paused ? ": arrives paused" : "")) { RecTag(text: "recurring") }
            }
        }
        if let inputs = plan?.inputs.filter({ !$0.isSet }), !inputs.isEmpty {
            RecBox {
                HStack(spacing: 8) { Text("It needs").css(12.5, .bold); RecHint("kept in the project on \(host), never in the team's files") }.padding(.horizontal, 12).padding(.vertical, 9)
                ForEach(inputs, id: \.input.key) { need in
                    RecRule()
                    CraftLine(title: need.input.key, small: (need.input.required ? "Needed" : "Optional") + ": given after, with lampd team inputs on \(host)") { EmptyView() }
                }
            }
            .padding(.top, 14)
        }
        if trust.warns {
            RecBox { CraftPick(on: looked, title: "I have looked at its programs", small: "They are in its files. They are never run by adding the team.") { looked.toggle() } }.padding(.top, 14)
        }
        RecBox { CraftPick(on: paused, title: "Start it paused", small: "Its recurring work waits until you turn it on.") { paused.toggle() } }.padding(.top, 14)
        ForEach(plan?.warnings ?? [], id: \.self) { RecHint($0).padding(.top, 6) }
        if let why { RecNote(tone: .bad, icon: .know, title: "It cannot be added like this", text: why) { EmptyView() }.padding(.top, 12) }
        let block = why ?? (trust.warns && !looked ? "Look at its programs first" : plan == nil ? "Waiting for \(host)'s plan" : nil)
        HStack(spacing: 6) {
            Button(adding ? "Adding…" : "Add it") { Task { await add(card) } }.buttonStyle(RecButtonStyle(kind: .primary))
                .why(block).disabled(adding || teams.busy).accessibilityIdentifier("hub.teamPlan.add")
            Button("Back", action: team).buttonStyle(RecButtonStyle(kind: .ghost))
            if let block { RecHint(block) }
        }
        .padding(.top, 14)
    }

    private func add(_ card: TeamGallery.Card) async {
        adding = true
        defer { adding = false }
        var ref = project
        if ref == nil, var new = fresh {
            new.team = nil
            guard await teams.create(new) else { return }
            ref = HubProjectRef(root: new.folder, host: host)
        }
        guard let ref else { return }
        let said = TeamInstallLine.read(await ProjectSource.ssh(host, line(TeamGallery.roles(card).map(\.id)).script(install: true)))
        teams.said(said.text)
        guard said.done else { return why = said.text.isEmpty ? "Not added." : said.text }
        teams.reload(ref)
        if paused { teams.addedPaused.insert(ref) }
        done(ref)
    }
}
