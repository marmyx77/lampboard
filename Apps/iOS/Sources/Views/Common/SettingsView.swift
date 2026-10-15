import SwiftUI

/// Settings, the first version's few: the demo, the machines, how rows are grouped, the version.
struct SettingsView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Show the demo", isOn: Binding(get: { store.demoEnabled }, set: { store.setDemoEnabled($0) }))
                        .accessibilityIdentifier("settings.demo")
                } footer: {
                    Text("Invented sessions on invented machines, played on this device with no network.")
                }

                Section {
                    ForEach(store.machines) { machine in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(machine.name).foregroundStyle(Theme.ink)
                            Text(machine.address).font(.footnote.monospaced()).foregroundStyle(Theme.muted)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    .onDelete { store.removeMachines(at: $0) }
                    Button("Add a machine…") { adding = true }
                        .accessibilityIdentifier("settings.addMachine")
                } header: {
                    Text("Machines")
                } footer: {
                    Text("Saved on this device. This version does not connect to them yet: their rows arrive with the next version.")
                }

                Section {
                    Toggle("Group rows by machine",
                           isOn: Binding(get: { store.prefs.groupByMachine }, set: { store.setGroupByMachine($0) }))
                        .accessibilityIdentifier("settings.groupByMachine")
                } footer: {
                    Text("Off, the column keeps one order of your own, as on the Mac; each row names its machine, as in «@build».")
                }

                Section("About") {
                    LabeledContent("Version", value: Self.version)
                        .accessibilityIdentifier("settings.version")
                    LabeledContent("Palette", value: "Dark, always")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.window)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $adding) {
                AddMachineView { store.addMachine($0) }
                    .preferredColorScheme(.dark)
            }
        }
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}

/// A machine: a name to show, where to reach it, as whom.
struct AddMachineView: View {
    let add: (Machine) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var host = ""
    @State private var port = "22"
    @State private var user = ""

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
                    Button("Save") {
                        if let machine = Machine.make(name: name, host: host, port: port, user: user) {
                            add(machine)
                            dismiss()
                        }
                    }
                    .disabled(!problems.isEmpty)
                    .accessibilityIdentifier("machine.save")
                }
            }
        }
    }
}
