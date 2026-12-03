import LampBoardCore
import SwiftUI

/// The account a team runs on (J3), chosen from those the machine's lampd registered
/// (`lampd team account --json`), with what is wrong with it said plainly: not
/// registered there, or its week spent. On this Mac nothing runs a team.
struct HubAccountChoice: View {
    /// The machine whose lampd runs the team; nil for this Mac.
    let host: String?
    @Binding var account: String
    var id = "hub.account"
    @State private var read: TeamAccounts?
    @State private var asked = false
    /// Chosen by the person: never changed under them after that.
    @State private var touched = false
    /// Said when the page moved off an account with no credit left.
    @State private var moved: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let host {
                RecSelect(options: options.map { (value: $0, title: $0) }, value: Binding(get: { account }, set: { touched = true; moved = nil; account = $0 }), least: 188, id: id)
                if let read {
                    let said = read.status(account, host: host)
                    Text(said.text).wraps(11.5).foregroundStyle(said.bad ? RecInk.redInk : HubPalette.muted).accessibilityIdentifier(id + ".status")
                    if let moved { Text(moved).wraps(11.5).foregroundStyle(HubPalette.muted).accessibilityIdentifier(id + ".moved") }
                    if let full = read.full() { Text(full).wraps(11.5).foregroundStyle(HubPalette.faint).accessibilityIdentifier(id + ".full") }
                } else if asked {
                    Text("The accounts of \(host) could not be read: lampd team account there lists them.").wraps(11.5).foregroundStyle(HubPalette.muted)
                }
            } else {
                Text(account).font(.system(size: 12)).foregroundStyle(HubPalette.muted).frame(minWidth: 64, alignment: .leading)
                Text(TeamStanding.ThisMac.account.sentence).wraps(11.5).foregroundStyle(HubPalette.faint)
            }
        }
        .task(id: host ?? "") { await load() }
    }

    /// Those registered, and the one chosen when it is not: never taken away unasked.
    private var options: [String] {
        let names = read?.names ?? ["default"]
        return names.contains(account) ? names : names + [account]
    }

    private func load() async {
        read = nil
        asked = false
        guard let host else { return }
        let out = await ProjectSource.ssh(host, TeamAccounts.script)
        guard host == self.host else { return }
        read = TeamAccounts.read(out)
        asked = true
        // One with credit, in place of one whose week is used up, until the person chooses (J7).
        if !touched, let better = read?.preferred(over: account) {
            moved = "\(account)'s week is used up: \(better) is chosen in its place."
            account = better
        }
    }
}
