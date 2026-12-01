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
    @State private var tailnetHost = ""
    @State private var tailnetPort = String(MachineAddressing.tailnetPort)
    @State private var step: Step = .entry
    /// The field with the keyboard, given back before the fields are disabled for
    /// the host key and before the sheet goes. Node-run, 30 November, iPhone: after
    /// a machine was added this way, the column's More opened with a keyboard and
    /// took no tap; the field left holding it is the suspect, and
    /// LampDNodeUITests.testMoreAnswersRightAfterAMachineIsAdded the proof.
    @FocusState private var field: Field?

    enum Field: Hashable { case name, host, port, user, tailnetHost, tailnetPort }

    enum Step: Equatable {
        case entry
        case asking
        case confirm(Machine, NodeHostKey)
        case failed(String)
    }

    private var problems: [String] {
        Machine.problems(name: name, host: host, port: port, user: user)
            + Machine.tailnetProblems(host: tailnetHost, port: tailnetPort)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (optional)", text: $name)
                        .focused($field, equals: .name)
                        .accessibilityIdentifier("machine.name")
                    TextField("Host", text: $host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .focused($field, equals: .host)
                        .accessibilityIdentifier("machine.host")
                    TextField("Port", text: $port)
                        .keyboardType(.numberPad)
                        .focused($field, equals: .port)
                        .accessibilityIdentifier("machine.port")
                    TextField("User", text: $user)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($field, equals: .user)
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

                Section {
                    TextField("Tailnet host (optional)", text: $tailnetHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .focused($field, equals: .tailnetHost)
                        .accessibilityIdentifier("machine.tailnetHost")
                    TextField("Tailnet port", text: $tailnetPort)
                        .keyboardType(.numberPad)
                        .focused($field, equals: .tailnetPort)
                        .accessibilityIdentifier("machine.tailnetPort")
                } header: {
                    Text("Away from home")
                } footer: {
                    Text(AddressWords.tailnetFooter)
                }
                .disabled(step != .entry && !isFailed)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.window)
            .navigationTitle("Add a machine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { field = nil; dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if case .confirm = step {
                        EmptyView()
                    } else {
                        Button(isFailed ? "Try again" : "Next") { ask() }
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
                field = nil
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
        guard let made = Machine.make(name: name, host: host, port: port, user: user),
              let machine = made.withAddresses(host: made.host, port: String(made.port),
                                               tailnetHost: tailnetHost, tailnetPort: tailnetPort) else { return }
        field = nil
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

/// One machine: how it stands, how old its lights are, its addresses, the key it
/// is pinned to, this phone's two public keys and the line that authorises them
/// there (gesture 17), and Remove.
struct MachineDetailView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let machineId: UUID
    @State private var readKey: String?
    @State private var actionKey: String?
    @State private var keyProblem: String?
    @State private var copied: String?
    @State private var confirmRemove = false
    @State private var editing = false

    private var machine: Machine? { store.machines.first { $0.id == machineId } }

    var body: some View {
        Form {
            if let machine {
                statusSection(machine)
                addressesSection(machine)
                Section("Host key") {
                    Text(machine.fingerprint ?? "not confirmed")
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("machineDetail.hostKey")
                }
                authoriseSection
                keysSection
                Section {
                    Button("Forget this machine…", role: .destructive) { confirmRemove = true }
                        .accessibilityIdentifier("machineDetail.remove")
                } footer: {
                    Text(ForgetMachineWords.message)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.window)
        .navigationTitle(machine?.name ?? "Machine")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(ForgetMachineWords.title(machine?.name), isPresented: $confirmRemove,
                            titleVisibility: .visible) {
            Button(ForgetMachineWords.confirm, role: .destructive) {
                store.removeMachine(machineId)
                dismiss()
            }
        } message: {
            Text(ForgetMachineWords.message)
        }
        .sheet(isPresented: $editing) {
            if let machine {
                EditAddressesView(machine: machine) { store.updateMachine($0) }
                    .preferredColorScheme(.dark)
            }
        }
        .task { loadKeys() }
    }

    private func addressesSection(_ machine: Machine) -> some View {
        Section {
            LabeledContent("At home", value: machine.address)
                .accessibilityIdentifier("machineDetail.address")
            LabeledContent("Tailnet", value: machine.tailnetAddress ?? "none")
                .accessibilityIdentifier("machineDetail.tailnetAddress")
            Button("Edit addresses…") { editing = true }
                .accessibilityIdentifier("machineDetail.editAddresses")
        } header: {
            Text("Addresses")
        } footer: {
            if machine.tailscaleSSHAddress != nil {
                Text(AddressWords.tailscaleSSHWarning).foregroundStyle(Theme.warning)
            } else {
                Text("At home the phone uses the home address; elsewhere the tailnet one. The host key decides who answers: another key at either address is said, and nothing is sent.")
            }
        }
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
            if store.launch.uiTesting {
                // For the UI tests: reading must never reach for the action key.
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text("Action key used \(ActionKeyStore.shared.uses) times · Face ID asked \(ActionKeyStore.shared.asks) times")
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .accessibilityIdentifier("machineDetail.faceIdAsks")
                }
            }
            if Self.canRetry(store.condition(of: machine)) {
                Button("Try again") { store.retry(machine) }
                    .accessibilityIdentifier("machineDetail.retry")
            }
        }
    }

    /// The line to run once on the machine (gesture 17), ready to copy.
    private var authoriseSection: some View {
        Section {
            if let readKey, let actionKey {
                let command = DeviceGesture.command(name: DeviceGesture.deviceName(UIDevice.current.name,
                                                                                  fallback: UIDevice.current.model),
                                                    readKey: readKey, actionKey: actionKey)
                Text(command)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("machineDetail.gesture")
                copyButton("Copy command", value: command, id: "machineDetail.copyGesture")
            } else if let keyProblem {
                Text(keyProblem).foregroundStyle(Theme.warning)
            }
        } header: {
            Text("Authorise this phone there")
        } footer: {
            Text("Run it once on the machine, as the user above, where LampBoard's service (lampd) is installed. It adds two lines to ~/.ssh/authorized_keys, marked as this device's, and leaves the others as they are: the read key can only read the lights, the action key opens terminals. `lampd devices list` shows them; `lampd devices revoke <id>` takes them away.")
        }
    }

    private var keysSection: some View {
        Section {
            keyRow("Read key", detail: "Reads the lights. In the Keychain, never behind Face ID.", value: readKey,
                   id: "machineDetail.readKey")
            keyRow("Action key", detail: ActionKeyStore.shared.isHardwareBacked
                   ? "Opens terminals. In the Secure Enclave: it never leaves it, and signs only after Face ID."
                   : "Opens terminals. A software key: the simulator has no Secure Enclave.",
                   value: actionKey, id: "machineDetail.actionKey")
        } header: {
            Text("This phone's keys")
        } footer: {
            Text("One pair for every machine. Without lampd, the action key is what lets the phone in: add its line to ~/.ssh/authorized_keys. \(AddressWords.tailscaleSSHNote)")
        }
    }

    private func keyRow(_ title: String, detail: String, value: String?, id: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).foregroundStyle(Theme.ink)
            Text(detail).font(.footnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let value {
                Text(value)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(id)
                copyButton("Copy \(title)", value: value, id: id + ".copy")
            }
        }
        .padding(.vertical, 2)
    }

    private func copyButton(_ title: String, value: String, id: String) -> some View {
        Button {
            UIPasteboard.general.string = value
            copied = id
        } label: {
            Label(copied == id ? "Copied" : title, systemImage: copied == id ? "checkmark" : "doc.on.doc")
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier(id)
    }

    private func loadKeys() {
        do {
            readKey = try ReadKeyStore.shared.publicKey()
            actionKey = try ActionKeyStore.shared.publicKey()
        } catch {
            keyProblem = error.localizedDescription
        }
    }

    /// A machine that is not answering, or not taking the key, can be asked again by hand.
    static func canRetry(_ condition: MachineCondition?) -> Bool {
        switch condition {
        case .unreachable?, .keyRefused?, .limited(.readKeyRefused)?, .limited(.noService)?: return true
        default: return false
        }
    }

    static func words(_ condition: MachineCondition?) -> (String, String?, String) {
        switch condition {
        case .live?:
            return ("Connected · live", "It serves LampBoard's protocol to this phone's read key: every change is heard as it happens, with no Face ID.", "checkmark.circle")
        case .readingFiles?:
            return ("Connected · reading files",
                    "LampBoard's service is stopped there: lampd reads Claude Code's files itself for this phone's read key, with no Face ID. A wait for you, working, paused and idle show; an answer to read and a failure do not.",
                    "doc.text.magnifyingglass")
        case .limited(let why)?:
            return ("Connected · lights from session files", MachineNotice.limitedDetail(why), "eye.slash")
        case .connecting?, nil:
            return ("Connecting…", nil, "ellipsis.circle")
        case .unreachable(let why)?:
            return ("Unreachable", why.prefix(1).uppercased() + why.dropFirst() + ".", "wifi.exclamationmark")
        case .keyRefused?:
            return ("This phone's key was refused", "Run the command below on the machine, or add the action key to its authorized_keys.", "key.slash")
        case .hostKeyChanged(let presented)?:
            let fingerprint = (try? NodeHostKey(openSSH: presented))?.fingerprint ?? presented
            return ("Another host key", "It now presents \(fingerprint). Nothing was sent. If the machine was reinstalled, remove it and add it again.",
                    "exclamationmark.shield")
        }
    }
}

/// The words about addresses, said in more than one place.
enum AddressWords {
    static let tailnetFooter = "Over Tailscale, OpenSSH's port is 2222: port 22 on the tailnet is Tailscale SSH, which lets devices in without looking at this phone's keys, so the limits on the read key do not hold there."
    static let tailscaleSSHWarning = "An address here is port 22 on the tailnet: that is Tailscale SSH, which runs no LampBoard service for the read key. Use port 2222 there."
    static let tailscaleSSHNote = "Port 22 over the tailnet is Tailscale SSH: it lets your tailnet's devices in without looking at these keys. The keys count where OpenSSH answers: 22 at home, 2222 on the tailnet."
}

/// A machine's two addresses, at home and on the tailnet. The host key stays the
/// one confirmed: an address that presents another is said, never trusted.
struct EditAddressesView: View {
    let machine: Machine
    let save: (Machine) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var host: String
    @State private var port: String
    @State private var tailnetHost: String
    @State private var tailnetPort: String

    init(machine: Machine, save: @escaping (Machine) -> Void) {
        self.machine = machine
        self.save = save
        _host = State(initialValue: machine.host)
        _port = State(initialValue: String(machine.port))
        _tailnetHost = State(initialValue: machine.tailnetHost ?? "")
        _tailnetPort = State(initialValue: String(machine.tailnetPort ?? MachineAddressing.tailnetPort))
    }

    private var problems: [String] {
        Machine.addressProblems(host: host, port: port) + Machine.tailnetProblems(host: tailnetHost, port: tailnetPort)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("At home") {
                    TextField("Host", text: $host)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        .accessibilityIdentifier("addresses.host")
                    TextField("Port", text: $port).keyboardType(.numberPad)
                        .accessibilityIdentifier("addresses.port")
                }
                Section {
                    TextField("Tailnet host (optional)", text: $tailnetHost)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        .accessibilityIdentifier("addresses.tailnetHost")
                    TextField("Tailnet port", text: $tailnetPort).keyboardType(.numberPad)
                        .accessibilityIdentifier("addresses.tailnetPort")
                } header: {
                    Text("Away from home")
                } footer: {
                    if let first = problems.first {
                        Text(first).foregroundStyle(Theme.warning)
                    } else {
                        Text(AddressWords.tailnetFooter)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.window)
            .navigationTitle("Addresses")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let changed = machine.withAddresses(host: host, port: port, tailnetHost: tailnetHost,
                                                               tailnetPort: tailnetPort) {
                            save(changed)
                            dismiss()
                        }
                    }
                    .disabled(!problems.isEmpty)
                    .accessibilityIdentifier("addresses.save")
                }
            }
        }
    }
}

/// The question before a machine is forgotten, the same from its page and from a swipe.
enum ForgetMachineWords {
    static func title(_ name: String?) -> String { "Forget \(name ?? "this machine")?" }
    static let message = "Its rows leave the column. Nothing on the machine changes."
    static let confirm = "Forget"
}
