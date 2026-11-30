import LampBoardCore
import SwiftUI

/// Settings, the first version's few: the demo, the machines, how rows are grouped, the version.
struct SettingsView: View {
    @Environment(LightsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// One sheet modifier: adding a machine by address, or pairing a Mac.
    @State private var sheet: Sheet?
    @State private var pairStart: PairMacView.Start = .scan
    @State private var forgetting: Machine?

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
                        // It asks, as the machine's page does: not the list's own delete, which would not.
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Forget…") { forgetting = machine }.tint(.red)
                                .accessibilityIdentifier("settings.forget.\(machine.name)")
                        }
                    }
                    Button("Pair a Mac…") { pairStart = .scan; sheet = .pairMac }
                        .accessibilityIdentifier("settings.pairMac")
                    Button("Add a machine by address…") { sheet = .add }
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

                AgentLanguageSection()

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
            .confirmationDialog(ForgetMachineWords.title(forgetting?.name),
                                isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
                                titleVisibility: .visible, presenting: forgetting) { machine in
                Button(ForgetMachineWords.confirm, role: .destructive) { store.removeMachine(machine.id) }
                    .accessibilityIdentifier("settings.forget.confirm")
            } message: { _ in
                Text(ForgetMachineWords.message)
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

/// «Language agents write to you in» (docs/10, The language): the Mac's own, or one
/// the person reads. Every machine hears it, and the Mac's setting follows.
struct AgentLanguageSection: View {
    @Environment(LightsStore.self) private var store

    var body: some View {
        Section {
            Picker(Self.title, selection: Binding(get: { store.agentLanguage }, set: { store.setAgentLanguage($0) })) {
                ForEach(Self.choices(chosen: store.agentLanguage), id: \.value) { Text($0.label).tag($0.value) }
            }
            .accessibilityIdentifier("settings.agentLanguage")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(SettingsCatalog.item(.agentLanguage).help)
                if !store.languageRefusers.isEmpty {
                    Text("\(store.languageRefusers.joined(separator: ", ")): its lampd does not take this from here yet.")
                        .accessibilityIdentifier("settings.agentLanguage.older")
                }
            }
        }
    }

    static let title = SettingsCatalog.item(.agentLanguage).label

    /// The Core's choices; the first is the Mac's own language, which this phone does not know.
    static func choices(chosen: String, preferred: [String] = Locale.preferredLanguages) -> [AgentLanguage.Choice] {
        AgentLanguage.choices(preferred: preferred, chosen: chosen).map { choice in
            choice.value == ItemLanguage.system ? AgentLanguage.Choice(value: choice.value, label: "Same as your Mac") : choice
        }
    }
}
