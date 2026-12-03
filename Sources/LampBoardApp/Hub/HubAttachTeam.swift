import LampBoardCore
import SwiftUI

/// What Attach does with the team already in the folder (J7): registered as it is, or with
/// the person's edit of its `.lampboard.yaml`, the files it was read from beside it.
struct HubAttachTeam {
    var edit: TeamBringIn.Edit?
    var base: [String: String]
}

/// «Its team»: what lampd will run of it and what it will not, and the two changes the
/// person may ask for — roles in tmux made lampd tasks, an account picked or registered.
/// Nothing is written here: the diff is shown, and Attach writes it.
struct HubAttachTeamSection: View {
    @ObservedObject var teams: HubTeams
    let reading: TeamBringIn.Reading
    let host: String?
    @Binding var toTasks: Bool
    @Binding var account: String
    let edit: TeamBringIn.Edit?
    let kept: String
    /// An account was registered: the team is read again.
    let reread: () -> Void
    @State private var newName = ""
    @State private var newFolder = ""
    @State private var said: String?

    var body: some View {
        HubPageSection(title: "Its team", sub: "Attach registers it; nothing starts") {
            ForEach(Array(TeamBringIn.findings(reading).enumerated()), id: \.offset) { _, f in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(f.mark == .ok ? "✓" : f.mark == .warn ? "!" : "·").font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(f.mark == .ok ? HubPalette.greenInk : f.mark == .warn ? HubPalette.amberInk : HubPalette.muted)
                        .frame(width: 14)
                    Text(f.text).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !reading.tmux.isEmpty {
                Toggle("Switch \(reading.tmux.joined(separator: ", ")) to lampd tasks", isOn: $toTasks).toggleStyle(.checkbox)
                    .accessibilityIdentifier("hub.attach.toTasks")
            }
            if let current = reading.account, !isKnown(current) {
                if !reading.accounts.isEmpty {
                    HubPageField(label: "Run on") {
                        Picker("", selection: $account) {
                            Text("Keep \(name(current))").tag("")
                            ForEach(reading.accounts, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden().fixedSize().accessibilityIdentifier("hub.attach.account")
                    }
                }
                if let host {
                    HubPageField(label: "Register an account", hint: "Its name, and the Claude Code folder it is signed in with on \(host).") {
                        HStack {
                            TextField(unknownName ?? "work", text: $newName).textFieldStyle(.roundedBorder).frame(width: 120)
                            TextField("/home/you/.claude-work", text: $newFolder).textFieldStyle(.roundedBorder)
                            Button("Register") { Task { await register(host) } }.buttonStyle(HubButtonStyle())
                                .disabled(newFolder.isEmpty || (newName.isEmpty && unknownName == nil) || teams.busy)
                        }
                        if let said { Text(said).font(.system(size: 11)).foregroundStyle(HubPalette.muted) }
                    }
                }
            }
            if let edit {
                VStack(alignment: .leading, spacing: 3) {
                    Text("On Attach, .lampboard.yaml changes these lines; the old file is kept as \(kept):")
                        .font(.system(size: 12)).foregroundStyle(HubPalette.muted)
                    ForEach(edit.diff, id: \.self) { line in
                        Text(line).font(.system(size: 12, design: .monospaced))
                    }
                }
                .accessibilityIdentifier("hub.attach.diff")
            }
        }
    }

    private var unknownName: String? {
        if case .unknown(let name)? = reading.account { return name }
        return nil
    }

    private func isKnown(_ account: TeamBringIn.Account) -> Bool {
        if case .known = account { return true }
        return false
    }

    private func name(_ account: TeamBringIn.Account) -> String {
        switch account {
        case .machineDefault: return "default"
        case .known(let name, _), .unknown(let name): return name
        }
    }

    private func register(_ host: String) async {
        let name = newName.isEmpty ? unknownName ?? "" : newName
        let out = await teams.registerAccount(host, name: name, folder: newFolder)
        said = out.passed ? "Registered: \(out.text)" : out.text
        if out.passed {
            if name != unknownName { account = name }
            reread()
        }
    }
}
