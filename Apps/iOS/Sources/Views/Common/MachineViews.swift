import LampBoardCore
import LampBoardNodeLink
import SwiftUI
import UIKit

/// Adding a machine: where it is, then the key it presents, confirmed by the
/// person before anything of theirs is sent to it (TOFU, made explicit). The key
/// is pinned from then on: if the machine ever presents another, nothing is sent.
struct AddMachineView: View {
    let add: (Machine) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var host = ""
    @State private var port = "22"
    @State private var user = ""
    @State private var step: Step = .entry

    enum Step: Equatable {
        case entry
        case asking
        case confirm(Machine, NodeHostKey)
        case failed(String)
    }

    private var problems: [String] { Machine.problems(name: name, host: host, port: port, user: user) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (optional)", text: $name)
                        .accessibilityIdentifier("machine.name")
                    TextField("Host", text: $host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .accessibilityIdentifier("machine.host")
                    TextField("Port", text: $port)
                        .keyboardType(.numberPad)
                        .accessibilityIdentifier("machine.port")
                    TextField("User", text: $user)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("machine.user")
                } footer: {
                    if !host.isEmpty || !user.isEmpty, let first = problems.first {
                        Text(first).foregroundStyle(Theme.warning)
                    } else {
                        Text("LampBoard reaches the machine over ssh, as this user. 22 is ssh's own port.")
                    }
                }
                .disabled(step != .entry && !isFailed)

                switch step {
                case .entry:
                    EmptyView()
                case .asking:
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Asking \(host) for its host key…").foregroundStyle(Theme.muted)
                        }
                    }
                case .confirm(let machine, let key):
                    confirmSection(machine, key)
                case .failed(let why):
                    Section {
                        Label(why, systemImage: "wifi.exclamationmark")
                            .foregroundStyle(Theme.ink)
                            .accessibilityIdentifier("machine.failed")
                    } footer: {
                        Text("Check the host and the port, and that this phone can reach it (the same network, or Tailscale).")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.window)
            .navigationTitle("Add a machine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if case .confirm = step {
                        EmptyView()
                    } else {
                        Button(isFailed ? "Try Again" : "Next") { ask() }
                            .disabled(!problems.isEmpty || step == .asking)
                            .accessibilityIdentifier("machine.save")
                    }
                }
            }
        }
    }

    private var isFailed: Bool {
        if case .failed = step { return true }
        return false
    }

    private func confirmSection(_ machine: Machine, _ key: NodeHostKey) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("Is this \(machine.name)?")
                    .font(.system(.headline, design: .rounded))
                    .foregroundStyle(Theme.ink)
                Text("\(machine.address) presents this host key:")
                    .font(.system(.subheadline, design: .rounded))
                    .foregroundStyle(Theme.muted)
                Text(key.fingerprint)
                    .font(.system(.callout, design: .monospaced).weight(.medium))
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("machine.fingerprint")
                Text(Self.algorithm(of: key))
                    .font(.system(.footnote, design: .rounded))
                    .foregroundStyle(Theme.muted)
            }
            .padding(.vertical, 4)
            Button {
                var pinned = machine
                pinned.hostKey = key.openSSH
                add(pinned)
                dismiss()
            } label: {
                Text("Trust This Machine").frame(maxWidth: .infinity)
            }
            .buttonStyle(AskButtonStyle(prominent: true))
            .listRowBackground(Color.clear)
            .accessibilityIdentifier("machine.trust")
            Button {
                step = .entry
            } label: {
                Text("It Is Not").frame(maxWidth: .infinity)
            }
            .buttonStyle(AskButtonStyle(prominent: false))
            .listRowBackground(Color.clear)
            .accessibilityIdentifier("machine.notIt")
        } footer: {
            Text("Compare it with what the machine itself says: `ssh-keygen -lf` on its host key, for example `/etc/ssh/ssh_host_ed25519_key.pub`. LampBoard keeps this key: if the machine ever presents another, nothing is sent to it.")
        }
    }

    private func ask() {
        guard let machine = Machine.make(name: name, host: host, port: port, user: user) else { return }
        step = .asking
        Task {
            do {
                let key = try await NodeLink.presentedHostKey(machine.endpoint, deadlines: NodeDeadlines(connect: 10))
                step = .confirm(machine, key)
            } catch {
                step = .failed("\(machine.host) did not show its key: \(MachineFailure.words(error)).")
            }
        }
    }

    static func algorithm(of key: NodeHostKey) -> String {
        let kind = key.openSSH.split(separator: " ").first.map(String.init) ?? ""
        switch kind {
        case "ssh-ed25519": return "An Ed25519 key."
        case "ecdsa-sha2-nistp256": return "An ECDSA P-256 key."
        case "ssh-rsa": return "An RSA key."
        default: return kind.isEmpty ? "" : "A \(kind) key."
        }
    }
}

/// One machine: how it stands, how old its lights are, the key it is pinned to,
/// the phone's own public key to authorise there, and Remove.
struct MachineDetailView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let machineId: UUID
    @State private var publicKey: String?
    @State private var keyProblem: String?
    @State private var copied = false
    @State private var confirmRemove = false

    private var machine: Machine? { store.machines.first { $0.id == machineId } }

    var body: some View {
        Form {
            if let machine {
                statusSection(machine)
                Section("Connection") {
                    LabeledContent("Address", value: machine.address)
                        .accessibilityIdentifier("machineDetail.address")
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Host key").foregroundStyle(Theme.ink)
                        Text(machine.fingerprint ?? "not confirmed")
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                            .textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                }
                keySection
                Section {
                    Button("Remove Machine", role: .destructive) { confirmRemove = true }
                        .accessibilityIdentifier("machineDetail.remove")
                } footer: {
                    Text("Its rows leave the column. Nothing on the machine changes.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.window)
        .navigationTitle(machine?.name ?? "Machine")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove \(machine?.name ?? "this machine")?", isPresented: $confirmRemove,
                            titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                store.removeMachine(machineId)
                dismiss()
            }
        }
        .task { loadKey() }
    }

    private func statusSection(_ machine: Machine) -> some View {
        let (title, detail, symbol) = Self.words(store.condition(of: machine))
        return Section {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Theme.ink)
                    if let detail {
                        Text(detail).font(.footnote).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } icon: {
                Image(systemName: symbol).foregroundStyle(Theme.muted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("machineDetail.status")
            TimelineView(.periodic(from: .now, by: 1)) { context in
                LabeledContent("Last reading",
                               value: store.stateAt(of: machine).map { ShortSpan.label(since: $0, now: context.date) + " ago" } ?? "none yet")
            }
            LabeledContent("Sessions", value: "\(store.sessionCount(of: machine))")
            if Self.canRetry(store.condition(of: machine)) {
                Button("Try Again") { store.retry(machine) }
                    .accessibilityIdentifier("machineDetail.retry")
            }
        }
    }

    private var keySection: some View {
        Section {
            if let publicKey {
                Text(publicKey)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("machineDetail.publicKey")
                Button {
                    UIPasteboard.general.string = publicKey
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy Public Key", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .accessibilityIdentifier("machineDetail.copyKey")
            } else if let keyProblem {
                Text(keyProblem).foregroundStyle(Theme.warning)
            }
        } header: {
            Text("This phone's key")
        } footer: {
            Text("""
            \(ActionKeyStore.shared.isHardwareBacked ? "Made in this phone's Secure Enclave: it never leaves it, and it signs only after Face ID." : "A software key: the simulator has no Secure Enclave.") One key for every machine. Add the line above to ~/.ssh/authorized_keys on the machine when you want this key to be what lets the phone in.

            Where Tailscale SSH is on, port 22 over the tailnet is Tailscale's own server: it lets your tailnet's devices in without looking at this key. The key counts where OpenSSH answers.
            """)
        }
    }

    private func loadKey() {
        do {
            publicKey = try ActionKeyStore.shared.publicKey()
        } catch {
            keyProblem = error.localizedDescription
        }
    }

    /// A machine that is not answering, or not taking the key, can be asked again by hand.
    static func canRetry(_ condition: MachineCondition?) -> Bool {
        switch condition {
        case .unreachable?, .keyRefused?: return true
        default: return false
        }
    }

    static func words(_ condition: MachineCondition?) -> (String, String?, String) {
        switch condition {
        case .live?:
            return ("Connected", "It serves LampBoard's protocol: every light is heard.", "checkmark.circle")
        case .limited?:
            return ("Connected · lights from session files",
                    "LampBoard's service does not run there yet. Working and idle show; a question waiting for you, an answer to read and a failure do not, until it does.",
                    "eye.slash")
        case .connecting?, nil:
            return ("Connecting…", nil, "ellipsis.circle")
        case .unreachable(let why)?:
            return ("Unreachable", why.prefix(1).uppercased() + why.dropFirst() + ".", "wifi.exclamationmark")
        case .keyRefused?:
            return ("This phone's key was refused", "Add the key below to its authorized_keys.", "key.slash")
        case .hostKeyChanged(let presented)?:
            let fingerprint = (try? NodeHostKey(openSSH: presented))?.fingerprint ?? presented
            return ("Another host key", "It now presents \(fingerprint). Nothing was sent. If the machine was reinstalled, remove it and add it again.",
                    "exclamationmark.shield")
        }
    }
}
