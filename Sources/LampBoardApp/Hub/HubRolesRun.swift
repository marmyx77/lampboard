import LampBoardCore
import SwiftUI

/// Whether a team's roles start by themselves (D404): the person's word, on the team's page.
/// On, lampd runs the team: each role is woken by its clock, the work given to it, a comment
/// on it, an answer; off, its director alone starts by itself, as in 3.0.
struct HubRolesRun: View {
    @ObservedObject var crew: HubCrew
    let project: String
    let host: String
    let on: Bool
    let engineOn: Bool
    @State private var pending: Bool?

    var body: some View {
        let shown = pending ?? (on && engineOn)
        CrewBox {
            CrewRow(title: "Roles start by themselves", small: Self.words(on: on, engineOn: engineOn)) {
                CrewSwitch(label: "Roles start by themselves", on: shown) { flip(to: !shown) }
                    .disabled(!crew.isConnected(host) || pending != nil)
                    .accessibilityIdentifier("hub.crew.rolesRun")
            }
        }
        .padding(.bottom, 8)
    }

    static func words(on: Bool, engineOn: Bool) -> String {
        if on && engineOn { return "Each role wakes on its clock, the work given to it, a comment or an answer, within its caps." }
        if !engineOn { return "lampd does not run this team yet: on, it runs it, and every role starts by itself." }
        return "Only the director starts by itself; the other roles' wakes wait."
    }

    private func flip(to value: Bool) {
        pending = value
        Task {
            await crew.act(.init(.roles, project: project, on: value), host: host, said: value ? "Roles start by themselves" : "Only the director starts by itself")
            await crew.reload(team: project, host: host)
            pending = nil
        }
    }
}
