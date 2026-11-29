import LampBoardCore
import SwiftUI

/// Settings › Notifications (§2.9): on or off, a finished turn or not, silence
/// for a while, projects never to alert for, the Lock Screen's traffic light,
/// and how each machine and the relay stand. Every choice reaches every machine
/// with this phone's registration, because the machine decides what to send.
struct NotificationsSettingsView: View {
    @Environment(LightsStore.self) private var store
    private var push: PushRegistrar { PushRegistrar.shared }

    var body: some View {
        Form {
            Section {
                Toggle("Notifications", isOn: Binding(get: { push.settings.enabled }, set: { push.setEnabled($0) }))
                    .accessibilityIdentifier("notifications.enabled")
                LabeledContent("Status", value: push.stage.sentence)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("notifications.status")
                if push.settings.enabled {
                    // The extension writes its log in another process: read again
                    // every few seconds while the page is open.
                    TimelineView(.periodic(from: .now, by: 3)) { _ in
                        LabeledContent("Last alert", value: Self.lastAlert(PushLog.read()))
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("notifications.lastAlert")
                    }
                }
            } footer: {
                Text("A session waiting for you, or an Inbox item that needs you, rings this phone, four seconds after it starts waiting, once. The relay that carries the alert cannot read it: what it says is sealed between your machine and this phone.")
            }

            if push.settings.enabled {
                Section {
                    Toggle("When a turn finishes", isOn: Binding(get: { push.settings.finished }, set: { push.setFinished($0) }))
                        .accessibilityIdentifier("notifications.finished")
                    Toggle("Traffic light on the Lock Screen", isOn: Binding(get: { push.settings.liveActivity }, set: { push.setLiveActivity($0) }))
                        .accessibilityIdentifier("notifications.liveActivity")
                    silenceRow
                } footer: {
                    Text("A stopped turn always rings. With an iPad too, the one you used last rings; the other gets a quiet copy two minutes later if nobody opened it. While the app is in front, nothing rings: the column already shows it.")
                }

                if !projects.isEmpty {
                    Section {
                        ForEach(projects, id: \.self) { project in
                            Toggle((project as NSString).lastPathComponent, isOn: Binding(get: { !push.settings.mutedProjects.contains(project) },
                                                          set: { push.setProject(project, muted: !$0) }))
                                .accessibilityIdentifier("notifications.project.\((project as NSString).lastPathComponent)")
                        }
                    } header: {
                        Text("Projects")
                    } footer: {
                        Text("A project turned off here never alerts this phone. One session alone: «Don't alert me» in its row's menu.")
                    }
                }

                Section("Machines") {
                    ForEach(store.machines) { machine in
                        let id = MachineSource.sourceId(for: machine)
                        LabeledContent(machine.name, value: machineLine(id))
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("notifications.machine.\(machine.name)")
                    }
                    Button("Register again") { push.registerEverywhere(force: true) }
                        .accessibilityIdentifier("notifications.registerAgain")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.window)
        .navigationTitle("Notifications")
    }

    /// What the extension made of the last alert: verified with its real text,
    /// or why it showed the placeholder. Never the text itself.
    static func lastAlert(_ entries: [PushLog.Entry]) -> String {
        guard PushVault.isShared else { return "the extension cannot read this phone's keys (no App Group)" }
        guard let last = entries.last else { return "none yet" }
        let time = last.at.formatted(date: .omitted, time: .shortened)
        return last.verdict == "fresh" ? "verified, \(time)" : "not verified (\(last.verdict)), \(time)"
    }

    private var silenceRow: some View {
        let until = push.settings.mutedUntil.flatMap { $0 > Date() ? $0 : nil }
        return Menu {
            Button("For an hour") { push.silence(for: 3600) }
            Button("For 8 hours") { push.silence(for: 8 * 3600) }
            if until != nil { Button("Resume alerts") { push.silence(for: nil) } }
        } label: {
            LabeledContent("Mute alerts", value: until.map { "until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Off")
        }
        .accessibilityIdentifier("notifications.silence")
    }

    /// The projects of every machine's rows, by their folder.
    private var projects: [String] {
        Array(Set(store.allSessions.map(\.project))).sorted()
    }

    private func machineLine(_ sourceId: String) -> String {
        guard let machine = store.source(id: sourceId) as? MachineSource else { return "not connected" }
        if !machine.servesPush { return "reads over ssh: no alerts" }
        if let relay = machine.relayHealth, relay.outcome != "ok" {
            if let until = relay.holdUntil, until > Date() { return "paused by the relay until \(until.formatted(date: .omitted, time: .shortened))" }
            return "relay: \(relay.outcome)"
        }
        return push.machines[sourceId] ?? "registering…"
    }
}
