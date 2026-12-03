import LampBoardCore
import SwiftUI

/// «Settings for N…» under the chart (T-L29): the chosen roles of one agent given one model, as
/// Paperclip's bulk settings sheet: who changes, from what to what, who has it already. Each
/// change is lampd's `model` ask, the one the role's own Settings sends.
struct HubCrewBulkSheet: View {
    @ObservedObject var crew: HubCrew
    let project: String
    let host: String
    /// The chosen roles, as the chart knows them: slug, name, agent, and the name of what lampd starts them on.
    let chosen: [(slug: String, name: String, agent: RoleSettings.Agent, label: String)]
    let close: () -> Void
    @State private var members: [CrewBulk.Member]?
    @State private var group = 0
    @State private var model = "default"
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let members {
                let groups = CrewBulk.groups(members)
                if groups.isEmpty {
                    Text(CrewBulk.none(chosen.map(\.label).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } })).crewWords(13).foregroundStyle(HubPalette.muted)
                } else {
                    let one = groups[min(group, groups.count - 1)]
                    let plan = CrewBulk.plan(one.members, chosen: members.count, model: model)
                    if groups.count > 1 {
                        CrewPick(label: "Agent", value: $group, choices: groups.enumerated().map { index, one in (index, AgentChoice(one.agent).label) })
                            .frame(width: 220)
                    }
                    Text(plan.title).css(15, .semibold).accessibilityIdentifier("hub.crew.bulk.title")
                    Text(plan.note).crewWords(12.5).foregroundStyle(HubPalette.muted)
                    Text(one.members.map(\.name).joined(separator: ", ")).crewWords(12.5)
                    CrewLabelled(label: "Default model, now " + plan.now) {
                        CrewPick(label: "Model", value: $model,
                                 choices: [("default", CrewBulk.byDefault)] + RoleModel.choices(agent: one.agent.rawValue).map { ($0, $0) })
                            .accessibilityIdentifier("hub.crew.bulk.model")
                    }
                    if !plan.changes.isEmpty {
                        Text("CHANGES TO APPLY").css(11, .semibold).foregroundStyle(HubPalette.muted).padding(.top, 4)
                        ForEach(plan.changes, id: \.slug) { change in
                            CrewRow(title: change.name, small: change.from + " → " + change.to, first: change.slug == plan.changes.first?.slug) { EmptyView() }
                        }
                    }
                    if let already = plan.already { Text(already).crewWords(12).foregroundStyle(HubPalette.muted) }
                    HStack(spacing: 6) {
                        Button(saving ? "Changing…" : "Change \(plan.changes.count)") { apply(plan.changes) }.crew(.primary, .acts)
                            .disabled(plan.changes.isEmpty || saving).accessibilityIdentifier("hub.crew.bulk.apply")
                        Button("Cancel", action: close).crew(.ghost, .acts).keyboardShortcut(.cancelAction)
                    }
                    .padding(.top, 6)
                }
            } else {
                CrewSkeleton(rows: 3)
            }
        }
        .padding(20).frame(width: 460, alignment: .leading)
        .background(HubPalette.window)
        .task { await read() }
        .accessibilityElement(children: .contain).accessibilityIdentifier("hub.crew.bulk")
    }

    /// Each chosen role's model, as lampd says it on its page.
    private func read() async {
        var out: [CrewBulk.Member] = []
        for one in chosen {
            await crew.reload(role: one.slug, project: project, host: host)
            let said = crew.pages[HubCrew.Key(host: host, project: project, role: one.slug)]?.model?.model
            out.append(CrewBulk.Member(slug: one.slug, name: one.name, agent: one.agent, model: said))
        }
        members = out
    }

    private func apply(_ changes: [CrewBulk.Change]) {
        saving = true
        let model = self.model
        Task {
            var done = 0
            for change in changes {
                if await crew.act(.init(.model, project: project, role: change.slug, text: model), host: host)?.ok == true { done += 1 }
            }
            crew.show("\(done) of \(changes.count) changed from their next run")
            saving = false
            close()
        }
    }
}
