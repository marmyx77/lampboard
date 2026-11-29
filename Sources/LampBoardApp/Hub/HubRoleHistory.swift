import LampBoardCore
import SwiftUI

/// The History tab: each change of the role, what it was, and a way back to it as a
/// new change. One a run made by itself is the person's to keep or to put back.
struct HubRoleHistory: View {
    @ObservedObject var teams: HubTeams
    @ObservedObject var crew: HubCrew
    @ObservedObject var look: HubRoleLook
    let context: HubRoleContext
    @State private var revisions: [CrewRevision]?
    @State private var failed: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let failed {
                CrewNote(look: .bad, icon: .know, title: "Its changes could not be read", text: failed) { Button("Try again") { Task { await load() } }.crew(.plain, .small) }
            } else if context.host == nil {
                Text("A machine with lampd keeps a team's changes: this Mac's folder keeps none.").crewWords(12.5).foregroundStyle(HubPalette.muted).padding(.top, 14)
            } else if let revisions {
                ForEach(revisions.filter { $0.item != nil }) { asked($0) }
                if revisions.isEmpty {
                    Text("Nothing was changed yet.").css(12.5).foregroundStyle(HubPalette.muted).padding(.top, 14)
                } else {
                    box(revisions)
                    Text("Restore adds a new change. The cap is never restored.").crewWords(12).foregroundStyle(HubPalette.muted).padding(.top, 8)
                }
            } else { CrewSkeleton(rows: 3) }
        }
        .task(id: context.slug) { await load() }
    }

    private func asked(_ revision: CrewRevision) -> some View {
        CrewNote(icon: .file, title: "\(context.role.name)'s files were changed by \(revision.run == nil ? "somebody else" : "a run")", text: revision.summary + ". It is on the disk, and holds until you say.") {
            Button("Keep it") { answer(revision, "keep") }.crew(.primary, .small)
            Button("Put it back as it was") { answer(revision, "restore") }.crew(.plain, .small)
            Button("See the change") { look.revision = revision.seq }.crew(.ghost, .small)
        }
    }

    private func box(_ revisions: [CrewRevision]) -> some View {
        CrewBox {
            CrewBoxHead(title: "Changes") { EmptyView() }
            ForEach(Array(revisions.enumerated()), id: \.element.seq) { index, one in
                CrewRow(title: one.summary, small: one.who(clock: .init(), now: Date()), first: index == 0) {
                    Button("See") { look.revision = look.revision == one.seq ? nil : one.seq }.crew(look.revision == one.seq ? .on : .ghost, .small)
                    if index == 0 { CrewTag(text: "now") } else {
                        Button("Restore") { restore(one) }.crew(.plain, .small).disabled(working || !context.canAct)
                    }
                }
                if look.revision == one.seq {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(one.lines.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(line.hasPrefix("+") ? HubPalette.greenInk : line.hasPrefix("-") ? CrewInk.redInk : HubPalette.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if one.lines.isEmpty { Text("Its words did not change.").css(12).foregroundStyle(HubPalette.muted) }
                    }
                    .textSelection(.enabled).padding(.horizontal, 12).padding(.vertical, 8)
                }
            }
        }
    }

    private func load() async {
        guard let host = context.host else { return }
        let answer = await crew.ask(.init(.history, project: context.ref.name, role: context.slug), host: host)
        revisions = answer?.history ?? revisions
        failed = answer?.history == nil ? answer?.words ?? "\(context.machine) does not answer." : nil
    }

    private func restore(_ revision: CrewRevision) {
        guard let host = context.host else { return }
        working = true
        Task {
            defer { working = false }
            await crew.act(.init(.restore, project: context.ref.name, role: context.slug, seq: revision.seq), host: host, said: "Restored as a new change. The cap stays as it is.")
            await load()
        }
    }

    private func answer(_ revision: CrewRevision, _ option: String) {
        guard let host = context.host, let item = revision.item else { return }
        if teams.answerItem(RegistroAction(item: item, verb: .answer, option: option), host: host) { crew.show(option == "keep" ? "Kept" : "Put back as it was") }
        else { crew.refused = "Not sent: \(context.machine) is not connected." }
        Task { try? await Task.sleep(for: .seconds(2)); await load() }
    }
}
