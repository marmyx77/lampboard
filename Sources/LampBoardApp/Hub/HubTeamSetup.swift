import LampBoardCore
import SwiftUI

/// A project's setup and services on its team's page (E-K7, D411): what the project declares in
/// `.lampboard/workspace.json`, whether the person let it, what its runs did, and what is red. Letting
/// it and turning it off are the person's (`lampd workspace allow|off`), sent as the person's act.
struct HubTeamSetup: View {
    @ObservedObject var crew: HubCrew
    let project: String
    let host: String
    /// When the machine last said the team: the setup is read again with it, after any act.
    var stamp: Date?
    @State private var setup: CrewSetup?
    @State private var pending = false

    var body: some View {
        // Never empty: a view with nothing in it never appears, and its read would never be asked.
        VStack(spacing: 0) {
            if let setup, setup.declared || setup.state != "off" || !setup.ops.isEmpty { box(setup) } else { Color.clear.frame(height: 0) }
        }
        .task(id: "\(host)/\(project)/\(stamp?.timeIntervalSince1970 ?? 0)") { await load() }
    }

    private func load() async {
        if let read = await crew.ask(.init(.setup, project: project), host: host)?.setup { setup = read }
    }

    private func box(_ s: CrewSetup) -> some View {
        CrewBox {
            CrewBoxHead(title: "Setup and services", hint: CrewSetup.file) {
                CrewTag(text: s.state == "on" ? "On" : s.state == "changed" ? "Changed" : "Off", look: s.state == "on" ? "good" : s.state == "changed" ? "bad" : "")
                    .accessibilityIdentifier("hub.setup.state")
                if s.state == "on" {
                    Button("Turn off") { set(false) }.crew(.ghost, .small).disabled(pending || !crew.isConnected(host)).accessibilityIdentifier("hub.setup.off")
                } else if s.declared, s.problem == nil {
                    Button(s.state == "changed" ? "Let it as it is now" : "Let it run") { set(true) }
                        .crew(.primary, .small).disabled(pending || !crew.isConnected(host)).accessibilityIdentifier("hub.setup.let")
                }
            }
            Text(s.words).crewWords(12).foregroundStyle(s.state == "changed" ? CrewInk.redInk : HubPalette.muted)
                .padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
            if let problem = s.problem { line("✗", problem, red: true) }
            ForEach(Array(s.provision.enumerated()), id: \.offset) { line("provision", $0.element) }
            ForEach(s.services, id: \.name) { line($0.name, "\($0.command) · port \($0.port) · \($0.health)") }
            ForEach(Array(s.teardown.enumerated()), id: \.offset) { line("teardown", $0.element) }
            ForEach(s.ports, id: \.port) { line("holds", "port \($0.port) for \($0.service), \($0.run)") }
            if !s.faults.isEmpty {
                CrewRule()
                Text("What went wrong").css(12, .semibold).foregroundStyle(CrewInk.redInk).padding(.horizontal, 12).padding(.top, 8)
                ForEach(Array(s.faults.prefix(5).enumerated()), id: \.offset) { _, op in
                    line(CrewWords.Clock().hm(op.at), "\(op.name): \(op.detail ?? "")", red: true)
                }
                .accessibilityIdentifier("hub.setup.faults")
            }
            Color.clear.frame(height: 6)
        }
        .padding(.bottom, 8)
    }

    private func line(_ label: String, _ text: String, red: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).css(11.5, .semibold).foregroundStyle(red ? CrewInk.redInk : HubPalette.muted).frame(width: 74, alignment: .leading)
            Text(text).crewWords(12).foregroundStyle(red ? CrewInk.redInk : HubPalette.ink).lineLimit(2).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).padding(.vertical, 3)
    }

    private func set(_ on: Bool) {
        pending = true
        Task {
            let answer = await crew.act(.init(.setupLet, project: project, on: on), host: host, said: on ? "\(project)'s setup runs around its roles' runs" : "\(project)'s setup is off")
            if let read = answer?.setup { setup = read } else { await load() }
            pending = false
        }
    }
}
