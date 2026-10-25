import SwiftUI

/// Settings, the first version's few: the demo, the machines, how rows are grouped, the version.
struct SettingsView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// One sheet modifier: adding a machine by address, or pairing a Mac.
    @State private var sheet: Sheet?
    @State private var pairStart: PairMacView.Start = .scan

    enum Sheet: String, Identifiable {
        case add, pairMac
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Show the demo", isOn: Binding(get: { store.demoEnabled }, set: { store.setDemoEnabled($0) }))
                        .accessibilityIdentifier("settings.demo")
                } footer: {
                    Text("Invented sessions on invented machines, played on this device with no network. It turns off when you add a machine, or when your machines show a session.")
                }

                Section {
                    ForEach(store.machines) { machine in
                        NavigationLink {
                            MachineDetailView(machineId: machine.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Label(machine.name, systemImage: machine.isMac ? "laptopcomputer" : "server.rack")
                                    .foregroundStyle(Theme.ink)
                                Text(Self.line(machine, store.condition(of: machine)))
                                    .font(.footnote).foregroundStyle(Theme.muted)
                            }
                        }
                        .accessibilityIdentifier("settings.machine.\(machine.name)")
                    }
                    .onDelete { store.removeMachines(at: $0) }
                    Button("Pair a Mac…") { pairStart = .scan; sheet = .pairMac }
                        .accessibilityIdentifier("settings.pairMac")
                    Button("Add a Machine by Address…") { sheet = .add }
                        .accessibilityIdentifier("settings.addMachine")
                } header: {
                    Text("Machines")
                } footer: {
                    Text("A Mac pairs from the QR code in its LampBoard › Settings › iPhone & iPad. Other machines are reached over ssh with this phone's two keys: one that only reads the lights, never behind Face ID, and one that opens terminals, behind Face ID. Each machine's host key is confirmed once and kept.")
                }

                FoundMacsSection { pairStart = .found($0); sheet = .pairMac }

                Section {
                    NavigationLink {
                        NotificationsSettingsView()
                    } label: {
                        LabeledContent("Notifications", value: PushRegistrar.shared.stage.sentence)
                    }
                    .accessibilityIdentifier("settings.notifications")
                } footer: {
                    Text("Alerts from your machines' sessions, sealed so that only this phone reads them.")
                }

                Section {
                    Toggle("Group rows by machine",
                           isOn: Binding(get: { store.prefs.groupByMachine }, set: { store.setGroupByMachine($0) }))
                        .accessibilityIdentifier("settings.groupByMachine")
                } footer: {
                    Text("Off, the column keeps one order of your own, as on the Mac; each row names its machine, as in «@build».")
                }

                Section {
                    NavigationLink {
                        TerminalLookView()
                    } label: {
                        LabeledContent("Terminal", value: TerminalLook.themes.first { $0.id == store.terminalLook.themeId }?.name ?? "Night")
                    }
                    .accessibilityIdentifier("settings.terminal")
                } footer: {
                    Text("How the terminal looks: the Mac's looks, or your own colours, and the text's size and spacing.")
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
            .sheet(item: $sheet) { sheet in
                Group {
                    switch sheet {
                    case .add: AddMachineView { store.addMachine($0) }
                    case .pairMac: PairMacView(start: pairStart)
                    }
                }
                .preferredColorScheme(.dark)
            }
        }
    }

    /// `dev@build · connected`.
    static func line(_ machine: Machine, _ condition: MachineCondition?) -> String {
        let state: String
        switch condition {
        case .live?: state = "connected"
        case .readingFiles?: state = "connected · reading files"
        case .limited?: state = "connected · session files"
        case .connecting?, nil: state = "connecting…"
        case .unreachable?: state = "unreachable"
        case .keyRefused?: state = "key refused"
        case .hostKeyChanged?: state = "host key changed"
        }
        return machine.address + " · " + state
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}

