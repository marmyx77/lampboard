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
    @State private var busy = false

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
                }
                Text(looked).crewWords(12).foregroundStyle(HubPalette.muted).padding(.top, 8)
            } else { CrewSkeleton(rows: 3) }
        }
        .task(id: context.slug) { await load() }
    }

    private func asked(_ revision: CrewRevision) -> some View {
        CrewNote(icon: .file, title: "\(context.role.name)'s files were changed by \(revision.run == nil ? "somebody else" : "a run")", text: revision.summary + ". It is on the disk, and holds until you say.") {
            Button("Keep it") { keep(revision) }.crew(.primary, .small)
            Button("Put it back as it was") { putBack(revision) }.crew(.plain, .small)
            Button("See the change") { look.revision = revision.seq }.crew(.ghost, .small)
        }
    }

    private func box(_ revisions: [CrewRevision]) -> some View {
        CrewBox {
            CrewBoxHead(title: "Changes") { EmptyView() }
            ForEach(Array(revisions.enumerated()), id: \.element.seq) { index, one in
                CrewRow(title: one.summary, small: one.who(clock: .init(), now: HubClock.now()), first: index == 0) {
                    Button("See") { look.revision = look.revision == one.seq ? nil : one.seq }.crew(look.revision == one.seq ? .on : .ghost, .small)
                    if index == 0 { CrewTag(text: "now") } else {
                        Button("Restore") { restore(one) }.crew(.plain, .small).disabled(busy || one.restores(project: context.ref.name, role: context.slug).isEmpty)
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

    /// When the machine last looked, and what that look cannot see (D271).
    private var looked: String {
        let when = context.live.filesLookedAt.map { "Looked at \(CrewWords.Clock().day($0, now: HubClock.now())). " } ?? ""
        return when + TeamLive.filesLimit
    }

    /// Back to it as a new change, one file at a time, so no other role's files move;
    /// the first one refused stops the rest, and says so.
    private func restore(_ revision: CrewRevision) {
        guard let host = context.host else { return }
        let asks = revision.restores(project: context.ref.name, role: context.slug)
        busy = true
        Task {
            var done = 0
            for ask in asks {
                // Not done, it says why; the files before it stay put back, and that is said too.
                guard await crew.act(ask, host: host)?.ok == true else {
                    if done > 0, let why = crew.refused { crew.refused = "\(done) of \(asks.count) files put back. \(why)" }
                    busy = false
                    await load()
                    return
                }
                done += 1
            }
            crew.show("Restored as a new change. The cap stays as it is.")
            busy = false
            await load()
        }
    }

    private func putBack(_ revision: CrewRevision) {
        guard let host = context.host, let item = revision.item else { return }
        if teams.answerItem(RegistroAction(item: item, verb: .answer, option: "restore"), host: host) { crew.show("Put back as it was") }
        else { crew.refused = "Not sent: \(context.machine) is not connected." }
        Task { try? await Task.sleep(for: .seconds(2)); await load() }
    }

    private func keep(_ revision: CrewRevision) {
        guard let host = context.host, let item = revision.item else { return }
        if teams.answerItem(RegistroAction(item: item, verb: .answer, option: "keep"), host: host) { crew.show("Kept") }
        else { crew.refused = "Not sent: \(context.machine) is not connected." }
        Task { try? await Task.sleep(for: .seconds(2)); await load() }
    }
}
