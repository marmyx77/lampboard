import LampBoardCore
import SwiftUI

/// An existing project's account, on its page (J7): every account its machine's lampd registered,
/// each with its week, full or how much is used; «Use it» puts the project there through lampd,
/// as team apply writes `account:`, and what the old one's quota held goes on with no command typed.
struct HubProjectAccount: View {
    @ObservedObject var teams: HubTeams
    let ref: HubProjectRef
    let host: String
    let current: String
    @State private var read: TeamAccounts?
    @State private var chosen = ""
    @State private var said: (text: String, done: Bool)?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Account").css(12.5).foregroundStyle(HubPalette.muted).frame(width: 150, alignment: .leading)
                RecSelect(options: names.map { (value: $0, title: read?.label($0) ?? $0) }, value: $chosen, least: 260, id: "hub.project.account")
                Button(busy ? "Moving…" : "Use it") { Task { await use() } }.buttonStyle(RecButtonStyle(kind: .primary, size: .small))
                    .disabled(busy || chosen.isEmpty || chosen == current).accessibilityIdentifier("hub.project.account.use")
            }
            if let full = read?.full() { Text(full).wraps(11.5).foregroundStyle(HubPalette.faint).padding(.leading, 158) }
            if let said { Text(said.text).wraps(11.5).foregroundStyle(said.done ? HubPalette.muted : RecInk.redInk).padding(.leading, 158).accessibilityIdentifier("hub.project.account.said") }
        }
        .task(id: host + ref.name) {
            chosen = current
            read = TeamAccounts.read(await ProjectSource.ssh(host, TeamAccounts.script))
        }
    }

    private var names: [String] {
        let all = read?.names ?? [current]
        return all.contains(current) ? all : all + [current]
    }

    private func use() async {
        guard let script = TeamAccounts.use(project: ref.name, account: chosen) else { said = ("Not an account's name.", false); return }
        busy = true
        said = TeamInstallLine.read(await ProjectSource.ssh(host, script))
        busy = false
        if said?.done == true { teams.reload(ref) }
    }
}
